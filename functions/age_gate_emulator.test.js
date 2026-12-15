'use strict';
const {test,before,beforeEach,after} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs'), path = require('node:path');
const {initializeTestEnvironment,assertFails,assertSucceeds} = require('@firebase/rules-unit-testing');
const {doc,getDoc,getDocs,collection,setDoc,updateDoc,writeBatch,serverTimestamp} = require('firebase/firestore');
const {ref,uploadBytes} = require('firebase/storage');
const enabled = !!process.env.FIRESTORE_EMULATOR_HOST;
let env, db, auth, api, bucket;
before(async () => {
  if (!enabled) return;
  process.env.GCLOUD_PROJECT = 'demo-coetus';
  process.env.FIREBASE_CONFIG = JSON.stringify({projectId:'demo-coetus',storageBucket:'demo-coetus.appspot.com'});
  env = await initializeTestEnvironment({projectId:'demo-coetus',
    firestore:{rules:fs.readFileSync(path.join(__dirname,'../firestore.rules'),'utf8')},
    storage:{rules:fs.readFileSync(path.join(__dirname,'../storage.rules'),'utf8')}});
  api = require('./index');
  db = require('firebase-admin/firestore').getFirestore();
  auth = require('firebase-admin/auth').getAuth();
  bucket = require('firebase-admin/storage').getStorage().bucket();
});
beforeEach(async () => {
  if (!enabled) return;
  await env.clearFirestore(); await bucket.deleteFiles();
  await fetch('http://' + process.env.FIREBASE_AUTH_EMULATOR_HOST + '/emulator/v1/projects/demo-coetus/accounts',{method:'DELETE'});
  await auth.createUser({uid:'a'}); await auth.createUser({uid:'b'});
});
after(async () => {
  if (!enabled) return;
  await env.cleanup();
  await require('firebase-admin/app').deleteApp(require('firebase-admin/app').getApp());
});
const check = (name,fn) => test(name,{skip:!enabled},fn);
const date = {year:2000,month:1,day:1};
const request = (data = date,uid = 'a') => ({auth:{uid,token:{}},data});
const confirm = (data = date,uid = 'a') => api.confirmAgeEligibility.run(request(data,uid));
const context = (uid = 'a',claims = {}) => env.authenticatedContext(uid,claims);
const profile = uid => ({id:uid,agePolicyVersion:1,credits:0,signupRewardVersion:2});

check('pending accounts cannot bypass age through direct Firestore, Storage, gifts or callables', async () => {
  const actor = context(), client = actor.firestore();
  await assertFails(setDoc(doc(client,'users/a'),profile('a')));
  await assertFails(setDoc(doc(client,'users/a/teachSkills/python'),{name:'Python',level:1}));
  await assertFails(setDoc(doc(client,'users/a/rewards/welcome'),{amount:200,createdAt:serverTimestamp()}));
  await assertFails(getDoc(doc(client,'users/b')));
  await assertFails(getDocs(collection(client,'users/a/rewards')));
  await assertFails(uploadBytes(ref(actor.storage('gs://demo-coetus.appspot.com'),'profilePhotos/a/avatar.png'),new Uint8Array([1]),{contentType:'image/png'}));
  for (const name of ['discoverProfiles','listBlockedUsers','submitSkillEvidence','setCommunityLike']) {
    await assert.rejects(api[name].run(request({})), e => e.code === 'failed-precondition' && e.details.reason === 'age-check-required');
  }
  await assertFails(setDoc(doc(context('a',{coetusAgePolicy:0}).firestore(),'users/a'),profile('a')));
});

check('invalid, future, underage, forged and unauthenticated requests leave no age or reward writes', async () => {
  const now = new Date();
  const young = {year:now.getUTCFullYear()-15,month:now.getUTCMonth()+1,day:now.getUTCDate()};
  for (const data of [null,{}, {...date,year:'2000'}, {year:2000,month:2,day:30},
    {year:now.getUTCFullYear()+1,month:1,day:1}, {...date,uid:'b'}, {...date,minimumAge:1}, young]) {
    await assert.rejects(confirm(data), e => ['invalid-argument','failed-precondition'].includes(e.code));
  }
  await assert.rejects(api.confirmAgeEligibility.run({data:date}),e => e.code === 'unauthenticated');
  assert.equal((await db.doc('users/a').get()).exists,false);
  assert.equal((await db.doc('users/a/private/age').get()).exists,false);
  assert.equal((await db.doc('users/a/rewards/welcome').get()).exists,false);
  assert.equal((await auth.getUser('a')).customClaims?.coetusAgePolicy,undefined);
});

check('exact birthday is admitted by server time and the receipt stays owner-only and immutable', async () => {
  const now = new Date();
  const birthday = {year:now.getUTCFullYear()-16,month:now.getUTCMonth()+1,day:now.getUTCDate()};
  assert.deepEqual(await confirm(birthday),{eligible:true,policyVersion:1});
  const age = (await db.doc('users/a/private/age').get()).data();
  assert.equal(age.dateOfBirth.toDate().toISOString().slice(0,10),
    `${birthday.year}-${String(birthday.month).padStart(2,'0')}-${String(birthday.day).padStart(2,'0')}`);
  assert.equal(age.source,'self-declaration');
  assert.equal((await auth.getUser('a')).customClaims.coetusAgePolicy,1);
  const own = context().firestore(), other = context('b',{coetusAgePolicy:1}).firestore();
  await assertSucceeds(getDoc(doc(own,'users/a/private/age')));
  await assertFails(getDoc(doc(other,'users/a/private/age')));
  await assertFails(getDoc(doc(env.unauthenticatedContext().firestore(),'users/a/private/age')));
  await assertFails(getDocs(collection(own,'users/a/private')));
  for (const claims of [{},{coetusAgePolicy:1}]) {
    const client = context('a',claims).firestore();
    await assertFails(setDoc(doc(client,'users/a/private/age'),{dateOfBirth:new Date(2000,0,1),policyVersion:1}));
    await assertFails(updateDoc(doc(client,'users/a/private/age'),{policyVersion:999}));
  }
  await assert.rejects(confirm(date),e => e.code === 'failed-precondition');
});

check('legacy balances, locked deposits, gift receipts and moderator claims survive once-only enrollment', async () => {
  const original = {id:'a',credits:37,lockedCredits:70,signupRewardVersion:0,trustScore:12};
  await db.doc('users/a').set(original);
  await db.doc('users/a/rewards/welcome').set({amount:50});
  await db.doc('users/a/rewards/first_match').set({amount:20});
  await auth.setCustomUserClaims('a',{interestModerator:true,contentModerator:true});
  const {auditAgeRollout} = require('./audit_age_rollout');
  assert.equal((await auditAgeRollout(db,auth)).readyForEnforcement,false);
  await Promise.all([confirm(),confirm(),confirm()]);
  assert.equal((await auditAgeRollout(db,auth)).readyForEnforcement,true);
  assert.deepEqual((await db.doc('users/a').get()).data(),{...original,agePolicyVersion:1});
  assert.deepEqual((await auth.getUser('a')).customClaims,{interestModerator:true,contentModerator:true,coetusAgePolicy:1});
  assert.equal((await db.doc('users/a/rewards/welcome').get()).data().amount,50);
  assert.equal((await db.doc('users/a/rewards/first_match').get()).data().amount,20);
  const checkedAt = (await db.doc('users/a/private/age').get()).data().checkedAt.toMillis();
  await confirm();
  assert.equal((await db.doc('users/a/private/age').get()).data().checkedAt.toMillis(),checkedAt);
  // A partial outage after the receipt is recoverable without changing its date.
  await auth.setCustomUserClaims('a',{interestModerator:true}); await confirm();
  assert.equal((await auth.getUser('a')).customClaims.coetusAgePolicy,1);
  assert.equal((await db.doc('users/b/private/age').get()).exists,false);
});

check('an enrolled new account receives exactly one 200-token welcome grant and no identity badge', async () => {
  await confirm();
  const claims = (await auth.getUser('a')).customClaims, actor = context('a',claims), client = actor.firestore();
  await assertSucceeds(setDoc(doc(client,'users/a'),profile('a')));
  const batch = writeBatch(client);
  batch.set(doc(client,'users/a/rewards/welcome'),{amount:200,createdAt:serverTimestamp()});
  batch.update(doc(client,'users/a'),{credits:200}); await assertSucceeds(batch.commit());
  const again = writeBatch(client);
  again.set(doc(client,'users/a/rewards/welcome'),{amount:200,createdAt:serverTimestamp()});
  again.update(doc(client,'users/a'),{credits:400}); await assertFails(again.commit());
  await assertFails(updateDoc(doc(client,'users/a'),{verified:true}));
  await assertFails(updateDoc(doc(client,'users/a'),{agePolicyVersion:0}));
  assert.equal((await db.doc('users/a').get()).data().dateOfBirth,undefined);
  assert.equal((await db.doc('users/a').get()).data().credits,200);
  await assertSucceeds(uploadBytes(ref(actor.storage('gs://demo-coetus.appspot.com'),'profilePhotos/a/avatar.png'),new Uint8Array([1]),{contentType:'image/png'}));
});

check('disabled or deleting accounts cannot acquire eligibility; pending accounts can still delete', async () => {
  await auth.updateUser('a',{disabled:true});
  await assert.rejects(confirm(),e => e.code === 'permission-denied');
  await auth.updateUser('a',{disabled:false});
  await db.doc('accountDeletions/a').set({status:'queued'});
  await assert.rejects(confirm(),e => e.code === 'failed-precondition');
  assert.equal((await db.doc('users/a/private/age').get()).exists,false);
  const result = await api.deleteAccount.run({auth:{uid:'b',token:{auth_time:Math.floor(Date.now()/1000)}},data:{confirm:true}});
  assert.equal(result.deleted,true);
  await assert.rejects(auth.getUser('b'),e => e.code === 'auth/user-not-found');
});

check('account deletion also removes the private birth date and stale tokens cannot restore it', async () => {
  await confirm(); await db.doc('users/a').set(profile('a'));
  const oldClaims = (await auth.getUser('a')).customClaims;
  const result = await api.deleteAccount.run({auth:{uid:'a',token:{...oldClaims,auth_time:Math.floor(Date.now()/1000)}},data:{confirm:true}});
  assert.equal(result.deleted,true);
  assert.equal((await db.doc('users/a/private/age').get()).exists,false);
  await assertFails(setDoc(doc(context('a',oldClaims).firestore(),'users/a'),profile('a')));
  await assert.rejects(confirm());
});
