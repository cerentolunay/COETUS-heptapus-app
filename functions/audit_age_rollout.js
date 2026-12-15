'use strict';

// Read-only, aggregate-only preflight. Never query or print birth dates.
async function auditAgeRollout(db, auth) {
  const locked = new Set();
  let cursor, profiles = 0, pendingProfiles = 0;
  while (true) {
    let query = db.collection('users').orderBy('__name__').select('agePolicyVersion','lockedCredits').limit(250);
    if (cursor) query = query.startAfter(cursor);
    const page = await query.get();
    for (const doc of page.docs) {
      profiles++;
      if (doc.data().agePolicyVersion !== 1) pendingProfiles++;
      if (Number(doc.data().lockedCredits || 0) > 0) locked.add(doc.id);
    }
    if (page.size < 250) break;
    cursor = page.docs.at(-1).id;
  }
  // Include orphan escrows even when their profile counter is missing.
  let escrowCursor;
  while (true) {
    let query = db.collection('escrows').where('status','==','locked').orderBy('__name__').limit(250);
    if (escrowCursor) query = query.startAfter(escrowCursor);
    const page = await query.get();
    for (const doc of page.docs) for (const uid of doc.data().participants || []) locked.add(uid);
    if (page.size < 250) break;
    escrowCursor = page.docs.at(-1).id;
  }
  let pendingLockedAccounts = 0;
  for (const uid of locked) {
    try {
      const user = await auth.getUser(uid);
      if (user.disabled || user.customClaims?.coetusAgePolicy !== 1) pendingLockedAccounts++;
    } catch (error) {
      if (error.code !== 'auth/user-not-found') throw error;
      pendingLockedAccounts++;
    }
  }
  return {readOnly:true, profiles, pendingProfiles, lockedAccounts:locked.size,
    pendingLockedAccounts, readyForEnforcement:pendingLockedAccounts === 0};
}
module.exports = {auditAgeRollout};
if (require.main === module) {
  const project = process.argv[process.argv.indexOf('--project') + 1];
  if (!process.argv.includes('--project') || !project || project.startsWith('-')) {
    console.error('Usage: node functions/audit_age_rollout.js --project PROJECT_ID');
    process.exit(1);
  }
  require('firebase-admin/app').initializeApp({projectId:project});
  auditAgeRollout(require('firebase-admin/firestore').getFirestore(),require('firebase-admin/auth').getAuth())
    .then(report => { console.log(JSON.stringify(report,null,2)); if (!report.readyForEnforcement) process.exitCode = 1; })
    .catch(() => { console.error('Read-only age rollout audit failed. No records were changed.'); process.exitCode = 1; });
}
