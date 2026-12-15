'use strict';
const {test, before, beforeEach, after} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const {initializeTestEnvironment, assertFails, assertSucceeds} = require('@firebase/rules-unit-testing');
const {doc, getDoc, getDocFromServer, setDoc, updateDoc, deleteDoc, writeBatch, runTransaction, serverTimestamp, Timestamp} = require('firebase/firestore');
// Existing workflow cases use admitted actors; age_gate_emulator tests pending actors explicitly.
const eligibleContext = (uid, claims = {}) => env.authenticatedContext(uid, {coetusAgePolicy:1, ...claims});
const enabled = !!process.env.FIRESTORE_EMULATOR_HOST;
let env;
before(async () => {
  if (!enabled) return;
  env = await initializeTestEnvironment({projectId: 'demo-coetus', firestore: {
    rules: fs.readFileSync(path.join(__dirname, '../firestore.rules'), 'utf8'),
  }});
});
beforeEach(async () => { if (enabled) await env.clearFirestore(); });
after(async () => { if (enabled) await env.cleanup(); });
const check = (name, fn) => test(name, {skip: !enabled}, fn);
const client = uid => uid ? eligibleContext(uid).firestore() : env.unauthenticatedContext().firestore();
const date = days => Timestamp.fromMillis(Date.now() + days * 86400000);
const statePath = 'chats/mutual/schedule/current';

async function seed(sessionPatch = {}, chatPatch = {}) {
  await env.withSecurityRulesDisabled(async context => {
    const db = context.firestore(), batch = writeBatch(db);
    for (const uid of ['a', 'b']) batch.set(doc(db, `users/${uid}`), {credits: 140, lockedCredits: 60});
    batch.set(doc(db, 'sessions/mutual'), {schemaVersion: 2, funded: true, status: 'active',
      participants: ['a', 'b'], deposits: {a: 60, b: 60}, completionVotes: [], cancellationVotes: [], ...sessionPatch});
    batch.set(doc(db, 'chats/mutual'), {participants: ['a', 'b'], sessionId: 'mutual', status: 'active', ...chatPatch});
    await batch.commit();
  });
}
function state(uid, version, scheduledFor = date(2)) {
  return {version, proposedBy: uid, scheduledFor, confirmedBy: [uid], status: 'pending',
    messageId: `proposal-${version}-${uid}`, proposedAt: serverTimestamp(), updatedAt: serverTimestamp()};
}
function proposalBatch(uid, data, {message = true, schedule = true} = {}) {
  const db = client(uid), batch = writeBatch(db);
  if (schedule) batch.set(doc(db, statePath), data);
  if (message) batch.set(doc(db, `chats/mutual/messages/${data.messageId}`), {
    id: data.messageId, senderId: uid, text: 'Yeni takas zamanı önerildi.', type: 'schedule',
    scheduleVersion: data.version, scheduledFor: data.scheduledFor, readBy: [uid], createdAt: serverTimestamp(),
  });
  return batch;
}
async function propose(uid, expected, scheduledFor = date(2)) {
  const db = client(uid), ref = doc(db, statePath);
  return runTransaction(db, async tx => {
    const snap = await tx.get(ref);
    if ((snap.data()?.version ?? 0) !== expected) throw Error('stale');
    const data = state(uid, expected + 1, scheduledFor);
    tx.set(ref, data);
    tx.set(doc(db, `chats/mutual/messages/${data.messageId}`), {
      id: data.messageId, senderId: uid, text: 'Yeni takas zamanı önerildi.', type: 'schedule',
      scheduleVersion: data.version, scheduledFor, readBy: [uid], createdAt: serverTimestamp(),
    });
    tx.update(doc(db, 'chats/mutual'), {lastMessage: 'Yeni takas zamanı önerildi.', lastSenderId: uid,
      lastMessageAt: serverTimestamp(), updatedAt: serverTimestamp()});
  });
}
async function confirm(uid, version) {
  const db = client(uid), ref = doc(db, statePath);
  try {
    await runTransaction(db, async tx => {
    const data = (await tx.get(ref)).data();
    if (data.version !== version) throw Error('stale');
    if (data.status === 'confirmed') return;
    tx.update(ref, {status: 'confirmed', confirmedBy: [...data.confirmedBy, uid], updatedAt: serverTimestamp()});
    });
  } catch (error) {
    if (!['permission-denied', 'aborted'].includes(error.code)) throw error;
    const data = (await getDocFromServer(ref)).data();
    if (data?.version === version && data.status === 'confirmed' && data.confirmedBy.includes(uid)) return;
    throw error;
  }
}
async function finances() {
  return env.withSecurityRulesDisabled(async context => {
    const db = context.firestore();
    return Promise.all(['users/a', 'users/b', 'sessions/mutual'].map(async p => (await getDoc(doc(db, p))).data()));
  });
}

check('schedule proposal and distinct confirmation never change balances or settlement votes', async () => {
  await seed(); const before = await finances();
  await assertSucceeds(propose('a', 0));
  assert.deepEqual((await getDoc(doc(client('b'), statePath))).data().confirmedBy, ['a']);
  await assertFails(confirm('a', 1));
  await assertSucceeds(confirm('b', 1));
  await confirm('b', 1);
  const current = (await getDoc(doc(client('a'), statePath))).data();
  assert.equal(current.status, 'confirmed'); assert.deepEqual(current.confirmedBy, ['a', 'b']);
  assert.deepEqual(await finances(), before);
});
check('a changed date replaces both approvals; old versions cannot confirm or overwrite', async () => {
  await seed(); await propose('a', 0); await confirm('b', 1);
  await assertSucceeds(propose('b', 1, date(3)));
  let current = (await getDoc(doc(client('a'), statePath))).data();
  assert.deepEqual(current.confirmedBy, ['b']); assert.equal(current.status, 'pending');
  await assert.rejects(confirm('a', 1), /stale/);
  await assert.rejects(propose('a', 1), /stale/);
  await assertSucceeds(confirm('a', 2));
  current = (await getDoc(doc(client('b'), statePath))).data();
  assert.deepEqual(current.confirmedBy, ['b', 'a']);
});
check('outsiders, anonymous users and deleted accounts cannot read or write schedules', async () => {
  await seed(); await propose('a', 0);
  for (const uid of ['outsider', null]) {
    await assertFails(getDoc(doc(client(uid), statePath)));
    await assertFails(proposalBatch(uid, state(uid, 2, date(3))).commit());
    await assertFails(confirm(uid, 1));
  }
  await env.withSecurityRulesDisabled(async c => setDoc(doc(c.firestore(), 'accountDeletions/b'), {pending: true}));
  await assertFails(confirm('b', 1));
});
check('pending, closed, disputed, legacy and unfunded sessions reject proposals despite active chat status', async () => {
  for (const patch of [{status: 'requested'}, {status: 'completed'}, {status: 'cancelled'},
    {status: 'expired'}, {status: 'disputed'}, {status: 'dispute_closed'}, {schemaVersion: 1}, {funded: false}]) {
    await seed(patch); await assertFails(proposalBatch('a', state('a', 1)).commit());
  }
  await seed({}, {sessionId: '', kind: 'in_person'});
  await assertFails(proposalBatch('a', state('a', 1)).commit());
  await seed({participants: ['a', 'outsider']});
  await assertFails(proposalBatch('a', state('a', 1)).commit());
});
check('closed sessions keep schedule history readable but cannot confirm or revise it', async () => {
  await seed(); await propose('a', 0);
  await env.withSecurityRulesDisabled(async c => updateDoc(doc(c.firestore(), 'sessions/mutual'), {status: 'completed'}));
  await assertSucceeds(getDoc(doc(client('b'), statePath)));
  await assertFails(confirm('b', 1));
  await assertFails(propose('b', 1, date(3)));
});
check('dates must be future timestamps within a year and server timestamps cannot be forged', async () => {
  await seed();
  for (const scheduledFor of [date(-1), date(366), 'tomorrow', null]) {
    await assertFails(proposalBatch('a', state('a', 1, scheduledFor)).commit());
  }
  await assertFails(proposalBatch('a', {...state('a', 1), proposedAt: date(-1)}).commit());
  await assertFails(proposalBatch('a', {...state('a', 1), updatedAt: date(-1)}).commit());
  await assertSucceeds(proposalBatch('a', state('a', 1, date(364))).commit());
});
check('proposal and matching immutable schedule message must be created atomically', async () => {
  await seed();
  const data = state('a', 1);
  await assertFails(proposalBatch('a', data, {message: false}).commit());
  await assertFails(proposalBatch('a', data, {schedule: false}).commit());
  await assertSucceeds(proposalBatch('a', data).commit());
  await assertFails(updateDoc(doc(client('a'), `chats/mutual/messages/${data.messageId}`), {scheduledFor: date(4)}));
  await assertFails(deleteDoc(doc(client('a'), statePath)));
  await assertFails(setDoc(doc(client('a'), 'chats/mutual/schedule/other'), state('a', 1)));
  await assertSucceeds(updateDoc(doc(client('b'), `chats/mutual/messages/${data.messageId}`), {readBy: ['a', 'b']}));
});
check('malicious clients cannot approve for another person or reset approvals without a new date', async () => {
  await seed(); const data = state('a', 1); await proposalBatch('a', data).commit();
  const db = client('a'), ref = doc(db, statePath);
  await assertFails(updateDoc(ref, {status: 'confirmed', confirmedBy: ['a', 'b'], updatedAt: serverTimestamp()}));
  await assertFails(proposalBatch('a', {...state('a', 2), scheduledFor: data.scheduledFor}).commit());
  await assertFails(proposalBatch('b', {...state('b', 2), confirmedBy: ['a', 'b']}).commit());
  await assertFails(proposalBatch('b', {...state('b', 2), proposedBy: 'a'}).commit());
  await assertFails(proposalBatch('b', state('b', 5)).commit());
  await assertFails(updateDoc(doc(client('b'), statePath), {status: 'confirmed', confirmedBy: ['a', 'b'],
    scheduledFor: date(9), updatedAt: serverTimestamp()}));
});
check('simultaneous proposals, revision versus confirmation and repeat confirms preserve one current version', async () => {
  await seed(); const before = await finances();
  const results = await Promise.allSettled([propose('a', 0, date(2)), propose('b', 0, date(3))]);
  assert.equal(results.filter(r => r.status === 'fulfilled').length, 1);
  const current = (await getDoc(doc(client('a'), statePath))).data();
  const other = current.proposedBy === 'a' ? 'b' : 'a';
  await Promise.allSettled([propose(current.proposedBy, 1, date(4)), confirm(other, 1)]);
  const revised = (await getDoc(doc(client('a'), statePath))).data();
  assert.equal(revised.version, 2); assert.equal(revised.status, 'pending');
  await Promise.all([confirm(other, 2), confirm(other, 2)]);
  assert.deepEqual((await getDoc(doc(client('a'), statePath))).data().confirmedBy, [current.proposedBy, other]);
  assert.deepEqual(await finances(), before);
});
check('ordinary chat messages remain available without a session, but cannot carry schedule metadata', async () => {
  await seed({}, {sessionId: ''}); const db = client('a');
  await assertSucceeds(setDoc(doc(db, 'chats/mutual/messages/text'), {senderId: 'a', type: 'text', text: 'Merhaba'}));
  await assertFails(setDoc(doc(db, 'chats/mutual/messages/fake'), {senderId: 'a', type: 'text', text: 'Sahte', scheduleVersion: 1}));
});
