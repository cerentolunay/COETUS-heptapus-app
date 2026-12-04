'use strict';

// Must match publicProfile() in firestore.rules. Financial fields remain in the
// root for the existing atomic mutual-wallet protocol; no financial data moves.
const PRIVATE_PROFILE_FIELDS = Object.freeze([
  'email', 'phone', 'phoneNumber', 'dateOfBirth', 'birthDate',
  'latitude', 'longitude', 'exactLocation',
]);

async function migrateProfile(db, ref, apply = false) {
  const {FieldValue} = require('firebase-admin/firestore');
  return db.runTransaction(async tx => {
    const [snapshot, account, deletion] = await Promise.all([
      tx.get(ref), tx.get(ref.collection('private').doc('account')),
      tx.get(db.doc(`accountDeletions/${ref.id}`)),
    ]);
    if (!snapshot.exists || deletion.exists) return {changed: false, deleting: deletion.exists};
    const data = snapshot.data();
    const fields = PRIVATE_PROFILE_FIELDS.filter(field => Object.hasOwn(data, field));
    if (!fields.length) return {changed: false, deleting: false};
    // A conflict is never silently overwritten or deleted, even on reruns.
    const existing = account.data() || {};
    const {isDeepStrictEqual} = require('node:util');
    if (fields.some(field => Object.hasOwn(existing, field) && !isDeepStrictEqual(existing[field], data[field]))) {
      return {changed: false, conflict: true, deleting: false};
    }
    if (apply) {
      tx.set(account.ref, {
        ...Object.fromEntries(fields.map(field => [field, data[field]])),
        updatedAt: FieldValue.serverTimestamp(),
      }, {merge: true});
      tx.update(ref, Object.fromEntries(fields.map(field => [field, FieldValue.delete()])));
    }
    return {changed: true, deleting: false};
  });
}

module.exports = {PRIVATE_PROFILE_FIELDS, migrateProfile};
