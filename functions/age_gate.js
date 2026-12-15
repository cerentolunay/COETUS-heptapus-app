'use strict';
const {getAuth} = require('firebase-admin/auth');
const {getFirestore, FieldValue, Timestamp} = require('firebase-admin/firestore');
const {onCall, HttpsError} = require('firebase-functions/v2/https');
const {POLICY_VERSION, birthDateFromParts, eligibleBirthDate} = require('./age_policy');

// Only the server issues the eligibility claim. The date is never public.
exports.confirmAgeEligibility = onCall({region:'europe-west1', maxInstances:3, invoker:'public'}, async request => {
  if (!request.auth) throw new HttpsError('unauthenticated', 'Önce giriş yapmalısın.');
  const parts = request.data;
  if (!parts || typeof parts !== 'object' || Array.isArray(parts) ||
      Object.keys(parts).some(key => !['year','month','day'].includes(key))) {
    throw new HttpsError('invalid-argument', 'Geçerli bir doğum tarihi seç.');
  }
  const now = new Date(), birth = birthDateFromParts(parts, now);
  if (!birth) throw new HttpsError('invalid-argument', 'Geçerli bir doğum tarihi seç.');
  if (!eligibleBirthDate(parts, now)) throw new HttpsError('failed-precondition',
    'Coetus’u kullanmak için en az 16 yaşında olmalısın.', {reason:'age-restricted'});
  const uid = request.auth.uid, auth = getAuth(), db = getFirestore();
  if ((await auth.getUser(uid)).disabled) throw new HttpsError('permission-denied', 'Bu hesap kullanılamıyor.');
  await db.runTransaction(async tx => {
    const profileRef = db.doc(`users/${uid}`), ageRef = profileRef.collection('private').doc('age');
    const [deleting, receipt, profile] = await Promise.all([
      tx.get(db.doc(`accountDeletions/${uid}`)), tx.get(ageRef), tx.get(profileRef),
    ]);
    if (deleting.exists || profile.data()?.accountDeletionPending) {
      throw new HttpsError('failed-precondition', 'Hesabın silinme sürecinde.');
    }
    if (receipt.exists) {
      const existing = receipt.data();
      if (existing.policyVersion !== POLICY_VERSION || !(existing.dateOfBirth instanceof Timestamp) ||
          existing.dateOfBirth.toMillis() !== birth.getTime()) {
        throw new HttpsError('failed-precondition', 'Doğum tarihi daha önce kaydedildi. Değişiklik için destek gerekir.');
      }
    } else {
      tx.create(ageRef, {dateOfBirth:Timestamp.fromDate(birth), policyVersion:POLICY_VERSION,
        checkedAt:FieldValue.serverTimestamp(), source:'self-declaration'});
    }
    if (profile.exists && profile.data().agePolicyVersion !== POLICY_VERSION) {
      tx.update(profileRef, {agePolicyVersion:POLICY_VERSION});
    }
  });
  // Preserve moderator roles. A retry also repairs a previously failed claim write.
  const latest = await auth.getUser(uid);
  if (latest.customClaims?.coetusAgePolicy !== POLICY_VERSION) {
    await auth.setCustomUserClaims(uid, {...latest.customClaims, coetusAgePolicy:POLICY_VERSION});
  }
  return {eligible:true, policyVersion:POLICY_VERSION};
});
