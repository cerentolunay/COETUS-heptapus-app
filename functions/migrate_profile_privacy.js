'use strict';

// Operator tool, never exported as a callable. Default is a read-only dry run.
const {initializeApp, applicationDefault} = require('firebase-admin/app');
const {getFirestore, FieldPath} = require('firebase-admin/firestore');
const {migrateProfile} = require('./profile_privacy');

async function main() {
  const args = process.argv.slice(2);
  const value = name => args[args.indexOf(name) + 1];
  const projectId = args.includes('--project') ? value('--project') : '';
  const apply = args.includes('--apply');
  if (!/^[a-z][a-z0-9-]{4,61}[a-z0-9]$/.test(projectId) ||
      (apply && (!args.includes('--confirm-project') || value('--confirm-project') !== projectId))) {
    throw new Error('Usage: node migrate_profile_privacy.js --project <id> [--apply --confirm-project <same-id>]');
  }
  initializeApp({credential: applicationDefault(), projectId});
  const db = getFirestore();
  const summary = {dryRun: !apply, scanned: 0, changed: 0, conflicts: 0, deleting: 0};
  let cursor;
  do {
    let q = db.collection('users').orderBy(FieldPath.documentId()).limit(100);
    if (cursor) q = q.startAfter(cursor);
    const page = await q.get();
    for (const item of page.docs) {
      const result = await migrateProfile(db, item.ref, apply);
      summary.scanned++;
      if (result.changed) summary.changed++;
      if (result.conflict) summary.conflicts++;
      if (result.deleting) summary.deleting++;
    }
    cursor = page.size === 100 ? page.docs.at(-1) : undefined;
  } while (cursor);
  // No UID, email, birth date, coordinates or document contents go to logs.
  console.log(JSON.stringify(summary));
  if (summary.conflicts) process.exitCode = 2;
}

if (require.main === module) main().catch(() => {
  console.error('Private profile migration failed. Check project, ADC access and conflicts locally.');
  process.exitCode = 1;
});
