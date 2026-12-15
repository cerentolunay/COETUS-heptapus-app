'use strict';
const {test, before, beforeEach, after} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs'), path = require('node:path');
const {initializeTestEnvironment, assertFails, assertSucceeds} = require('@firebase/rules-unit-testing');
const {doc, getDoc, getDocs, setDoc, updateDoc, deleteDoc, collection, query, where, orderBy, limit, writeBatch, serverTimestamp, deleteField} = require('firebase/firestore');
const {ref, uploadBytes, getBytes, deleteObject} = require('firebase/storage');
const {queries, probeUid} = require('./release_queries');
const {PRIVATE_PROFILE_FIELDS, migrateProfile} = require('./profile_privacy');
// Existing workflow cases use admitted actors; age_gate_emulator tests pending actors explicitly.
const eligibleContext = (uid, claims = {}) => env.authenticatedContext(uid, {coetusAgePolicy:1, ...claims});
const enabled = !!process.env.FIRESTORE_EMULATOR_HOST;
let env, db, bucket;
before(async () => {
  if (!enabled) return;
  process.env.GCLOUD_PROJECT = 'demo-coetus';
  env = await initializeTestEnvironment({projectId: 'demo-coetus',
    firestore: {rules: fs.readFileSync(path.join(__dirname, '../firestore.rules'), 'utf8')},
    storage: {rules: fs.readFileSync(path.join(__dirname, '../storage.rules'), 'utf8')},
  });
  const {initializeApp} = require('firebase-admin/app');
  initializeApp({projectId: 'demo-coetus', storageBucket: 'demo-coetus.appspot.com'});
  db = require('firebase-admin/firestore').getFirestore();
  bucket = require('firebase-admin/storage').getStorage().bucket();
});
beforeEach(async () => { if (enabled) { await env.clearFirestore(); await bucket.deleteFiles(); } });
after(async () => {
  if (enabled) {
    await env.cleanup();
    await require('firebase-admin/app').deleteApp(require('firebase-admin/app').getApp());
  }
});
const check = (name, fn) => test(name, {skip: !enabled}, fn);
const client = (uid = 'owner', claims = {}) => eligibleContext(uid, {email: uid + '@example.test', ...claims}).firestore();
const storage = uid => (uid ? eligibleContext(uid) : env.unauthenticatedContext()).storage('gs://demo-coetus.appspot.com');
const privateData = () => ({email: 'owner@example.test', updatedAt: serverTimestamp()});

check('private contact fields cannot be published; only the owner can read the private account', async () => {
  const own = client(), other = client('other'), anonymous = env.unauthenticatedContext().firestore();
  for (const field of PRIVATE_PROFILE_FIELDS) {
    await assertFails(setDoc(doc(own, 'users/owner'), {id: 'owner', [field]: 'private'}));
  }
  const batch = writeBatch(own);
  batch.set(doc(own, 'users/owner'), {id: 'owner', agePolicyVersion:1, displayName: 'Deniz', credits: 0, signupRewardVersion: 2});
  batch.set(doc(own, 'users/owner/private/account'), privateData());
  await assertSucceeds(batch.commit());
  assert.equal((await getDoc(doc(other, 'users/owner'))).data().email, undefined);
  await assertSucceeds(getDoc(doc(own, 'users/owner/private/account')));
  for (const c of [other, anonymous]) {
    await assertFails(getDoc(doc(c, 'users/owner/private/account')));
    await assertFails(getDocs(collection(c, 'users/owner/private')));
  }
  await assertFails(getDocs(collection(own, 'users/owner/private')));
  await assertFails(setDoc(doc(other, 'users/owner/private/account'), {email: 'other@example.test', updatedAt: serverTimestamp()}));
  await assertFails(updateDoc(doc(own, 'users/owner/private/account'), {email: 'victim@example.test', updatedAt: serverTimestamp()}));
  await assertFails(updateDoc(doc(own, 'users/owner/private/account'), {dateOfBirth: '2000-01-01'}));
  await assertFails(deleteDoc(doc(own, 'users/owner/private/account')));
  await assertFails(getDoc(doc(anonymous, 'users/owner')));
});

check('legacy contact reads fail closed and login cleanup cannot change credits or trust', async () => {
  await db.doc('users/owner').set({id: 'owner', email: 'owner@example.test', credits: 37, lockedCredits: 60, trustScore: 8});
  const own = client(), user = doc(own, 'users/owner');
  await assertSucceeds(getDoc(user));
  await assertFails(getDoc(doc(client('other'), 'users/owner')));
  await assertFails(updateDoc(user, {email: deleteField(), updatedAt: serverTimestamp()}));
  for (const extra of [{credits: 999}, {trustScore: 999}, {signupRewardVersion: 2}, {phoneNumber: 'private'}]) {
    const batch = writeBatch(own);
    batch.set(doc(own, 'users/owner/private/account'), privateData());
    batch.update(user, {email: deleteField(), updatedAt: serverTimestamp(), ...extra});
    await assertFails(batch.commit());
  }
  const batch = writeBatch(own);
  batch.set(doc(own, 'users/owner/private/account'), privateData());
  batch.update(user, {email: deleteField(), updatedAt: serverTimestamp(), displayName: 'Deniz',
    bio: 'Birlikte öğrenelim.', profileCompleted: true, interests: ['Müzik'], onboardingVersion: 2});
  await assertSucceeds(batch.commit());
  const publicData = (await getDoc(doc(client('other'), 'users/owner'))).data();
  assert.deepEqual([publicData.credits, publicData.lockedCredits, publicData.trustScore], [37, 60, 8]);
  assert.equal(publicData.profileCompleted, true);
  for (const field of PRIVATE_PROFILE_FIELDS) await assertFails(updateDoc(user, {[field]: 'private'}));
});

check('profile migration defaults to dry run, is atomic/idempotent and preserves balances and private conflicts', async () => {
  const user = db.doc('users/owner');
  await user.set({id: 'owner', email: 'owner@example.test', phoneNumber: '+000000', credits: 147, lockedCredits: 70, signupRewardVersion: 0});
  await user.collection('rewards').doc('welcome').set({amount: 50});
  assert.equal((await migrateProfile(db, user)).changed, true);
  assert.equal((await user.get()).data().email, 'owner@example.test');
  assert.equal((await user.collection('private').doc('account').get()).exists, false);
  assert.equal((await migrateProfile(db, user, true)).changed, true);
  assert.equal((await migrateProfile(db, user, true)).changed, false);
  const data = (await user.get()).data();
  assert.deepEqual([data.credits, data.lockedCredits, data.signupRewardVersion], [147, 70, 0]);
  assert.equal(data.email, undefined);
  assert.equal((await user.collection('private').doc('account').get()).data().phoneNumber, '+000000');
  assert.equal((await user.collection('rewards').doc('welcome').get()).data().amount, 50);
  await user.update({email: 'conflict@example.test'});
  assert.equal((await migrateProfile(db, user, true)).conflict, true);
  assert.equal((await user.get()).data().email, 'conflict@example.test');
  await db.doc('accountDeletions/owner').set({status: 'pending'});
  assert.equal((await migrateProfile(db, user, true)).deleting, true);
  await assertFails(getDoc(doc(client(), 'users/owner/private/account')));
  await db.recursiveDelete(user);
  assert.equal((await user.collection('private').doc('account').get()).exists, false);
  assert.equal((await migrateProfile(db, user, true)).changed, false);
});

check('private fields cannot leak through username changes or forged financial writes', async () => {
  const c = client();
  await db.doc('users/owner').set({id: 'owner', credits: 200, lockedCredits: 0});
  const batch = writeBatch(c);
  batch.set(doc(c, 'usernames/new_alias'), {userId: 'owner', active: true, updatedAt: serverTimestamp()});
  batch.update(doc(c, 'users/owner'), {username: 'new_alias', usernameChangedAt: serverTimestamp(), phone: 'private'});
  await assertFails(batch.commit());
  await assertFails(updateDoc(doc(c, 'users/owner'), {credits: 999, lastExchangeSessionId: 'fake', email: 'private'}));
});

check('notification recipients may mark read but cannot rewrite owner, sender or trusted message fields', async () => {
  await db.doc('notifications/notice').set({userId: 'owner', senderId: 'other', type: 'session_started', message: 'Özgün metin', read: false});
  const own = doc(client(), 'notifications/notice'), foreign = doc(client('other'), 'notifications/notice');
  await assertSucceeds(updateDoc(own, {read: true}));
  for (const patch of [{userId: 'other'}, {senderId: 'owner'}, {type: 'reward'}, {message: 'Sahte ödül'}, {read: false}, {credits: 999}]) {
    await assertFails(updateDoc(own, patch));
  }
  await assertFails(getDoc(foreign));
  await assertFails(updateDoc(foreign, {read: true}));
  await assertFails(deleteDoc(foreign));
});

check('message receipts only add the caller and cannot impersonate another participant', async () => {
  await db.doc('chats/chat').set({participants: ['owner', 'other']});
  await db.doc('chats/chat/messages/message').set({senderId: 'other', text: 'Merhaba', readBy: ['other']});
  const message = doc(client(), 'chats/chat/messages/message');
  for (const readBy of [[], ['owner'], ['other', 'outsider'], ['owner', 'other', 'outsider'], 'owner']) {
    await assertFails(updateDoc(message, {readBy}));
  }
  await assertSucceeds(updateDoc(message, {readBy: ['other', 'owner']}));
  await assertFails(updateDoc(message, {text: 'Başka metin'}));
  await assertFails(updateDoc(doc(client('outsider'), 'chats/chat/messages/message'), {readBy: ['other', 'owner', 'outsider']}));
  await assertFails(setDoc(doc(client(), 'chats/chat/messages/forged'), {senderId: 'owner', text: 'Merhaba', readBy: ['owner', 'other']}));
});

check('legacy evidence approval cannot be reused for another owner or append new files after approval', async () => {
  await db.doc('skillVerifications/approved').set({ownerId: 'owner', status: 'approved'});
  await assertFails(uploadBytes(ref(storage('attacker'), 'verificationEvidence/attacker/approved/file.png'), Buffer.from('image'), {contentType: 'image/png'}));
  await assertFails(uploadBytes(ref(storage('owner'), 'verificationEvidence/owner/approved/extra.png'), Buffer.from('image'), {contentType: 'image/png'}));
  await bucket.file('verificationEvidence/attacker/approved/legacy.png').save(Buffer.from('image'), {metadata: {contentType: 'image/png'}});
  await assertFails(getBytes(ref(storage('other'), 'verificationEvidence/attacker/approved/legacy.png')));
  await bucket.file('verificationEvidence/owner/approved/legacy.png').save(Buffer.from('image'), {metadata: {contentType: 'image/png'}});
  await assertSucceeds(getBytes(ref(storage('other'), 'verificationEvidence/owner/approved/legacy.png')));
  await assertFails(getBytes(ref(storage(), 'verificationEvidence/owner/approved/legacy.png')));
});

check('media rules reject foreign deletion, oversized files, videos and pending-deletion accounts', async () => {
  const own = storage('owner'), other = storage('other');
  for (const folder of ['portfolioMedia/owner/work', 'communityMedia/owner/post']) {
    await assertFails(uploadBytes(ref(other, folder + '/file.png'), Buffer.from('image'), {contentType: 'image/png'}));
    await assertFails(uploadBytes(ref(own, folder + '/file.mp4'), Buffer.from('video'), {contentType: 'video/mp4'}));
    await assertFails(uploadBytes(ref(own, folder + '/oversize.png'), Buffer.alloc(10 * 1024 * 1024 + 1), {contentType: 'image/png'}));
    await assertSucceeds(uploadBytes(ref(own, folder + '/file.png'), Buffer.from('image'), {contentType: 'image/png'}));
    await assertFails(deleteObject(ref(other, folder + '/file.png')));
  }
  await db.doc('accountDeletions/owner').set({status: 'pending'});
  await assertFails(uploadBytes(ref(own, 'profilePhotos/owner/new.png'), Buffer.from('image'), {contentType: 'image/png'}));
  await assertFails(getBytes(ref(own, 'portfolioMedia/owner/work/file.png')));
});

check('documented query shapes respect participant/owner/moderator visibility; broad queries fail closed', async () => {
  const c = client(probeUid), mod = client('mod', {contentModerator: true});
  await db.doc('moderationAccess/mod').set({enabled: true});
  await db.doc('chats/member').set({participants: [probeUid, 'other']});
  await db.doc('chats/foreign').set({participants: ['other', 'outsider']});
  await db.doc('contentReports/report').set({reporterId: probeUid, status: 'open', createdAt: new Date()});
  await db.doc('sessions/member').set({schemaVersion: 2, participants: [probeUid, 'other']});
  await db.doc('sessions/foreign').set({schemaVersion: 2, participants: ['other', 'outsider']});
  await db.doc('transactions/outgoing').set({fromUserId: probeUid, toUserId: 'other', amount: 10});
  await db.doc('transactions/incoming').set({fromUserId: 'other', toUserId: probeUid, amount: 10});
  await db.doc('transactions/foreign').set({fromUserId: 'other', toUserId: 'outsider', amount: 10});
  for (const spec of queries.filter(q => !q.serverOnly)) {
    const context = spec.moderator ? mod : c;
    const constraints = spec.filters.map(([field, op, value]) => where(field,
      {EQUAL: '==', IN: 'in', ARRAY_CONTAINS: 'array-contains'}[op],
      value.stringValue ?? value.booleanValue ?? value.arrayValue?.values.map(v => v.stringValue)));
    if (spec.order) constraints.push(orderBy(spec.order[0], spec.order[1] === 'DESCENDING' ? 'desc' : 'asc'));
    const result = await assertSucceeds(getDocs(query(collection(context, spec.collection), ...constraints, limit(1))));
    if (['sessions-participant', 'own-ledger-incoming', 'own-ledger-outgoing'].includes(spec.id)) assert.equal(result.size, 1);
  }
  for (const name of ['chats', 'matches', 'sessions', 'notifications', 'transactions', 'escrows', 'contentReports']) {
    await assertFails(getDocs(collection(c, name)));
  }
  await assertFails(getDoc(doc(c, 'chats/foreign')));
  await assertFails(getDoc(doc(c, 'sessions/foreign')));
  await assertFails(getDoc(doc(c, 'transactions/foreign')));
  await assertFails(getDocs(query(collection(c, 'contentReports'), where('status', '==', 'open'), orderBy('createdAt', 'desc'), limit(1))));
});
