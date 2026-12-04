'use strict';

// Read-only operator tool. No deploy, IAM, plan change, index creation, API
// enabling, App Check enforcement or user-data mutation exists in this script.
const fs = require('node:fs');
const path = require('node:path');
const {queries, structuredQuery, indexKey} = require('./release_queries');
const root = path.join(__dirname, '..');

async function audit(projectId, request) {
  const report = {checkedAt: new Date().toISOString(), rules: {}, indexes: [], fields: [], queries: [], appCheck: {}};
  const rulesOrigin = 'https://firebaserules.googleapis.com/v1/';
  const firestore = `https://firestore.googleapis.com/v1/projects/${projectId}/databases/(default)`;
  const all = async (url, key, pageSize = 100) => {
    const values = [];
    let pageToken;
    do {
      const page = await request(url + (url.includes('?') ? '&' : '?') + 'pageSize=' + pageSize + (pageToken ? '&pageToken=' + encodeURIComponent(pageToken) : ''));
      values.push(...(page[key] || []));
      pageToken = page.nextPageToken;
    } while (pageToken);
    return values;
  };
  const safe = async fn => {
    try { return await fn(); }
    catch (error) { return {error: error.code || 'UNAVAILABLE'}; }
  };
  const releases = await safe(() => all(rulesOrigin + `projects/${projectId}/releases`, 'releases'));
  for (const [service, filename] of [['cloud.firestore', 'firestore.rules'], ['firebase.storage', 'storage.rules']]) {
    report.rules[filename] = await safe(async () => {
      if (!Array.isArray(releases)) return releases;
      const prefix = `projects/${projectId}/releases/${service}`;
      const matches = releases.filter(r => r.name === prefix || r.name.startsWith(prefix + '/'));
      if (!matches.length) return {released: false, matchesLocal: false};
      const local = fs.readFileSync(path.join(root, filename), 'utf8').replace(/\r\n/g, '\n').trim();
      const results = [];
      for (const release of matches) {
        const ruleset = await request(rulesOrigin + release.rulesetName);
        results.push(ruleset.source?.files?.some(f => f.content.replace(/\r\n/g, '\n').trim() === local) === true);
      }
      // Do not expose bucket names, deployed sources or ruleset IDs.
      return {released: true, releasesChecked: results.length, matchesLocal: results.every(Boolean)};
    });
  }
  // The wildcard index endpoint currently accepts pageSize=0 only.
  const deployed = await safe(() => all(firestore + '/collectionGroups/-/indexes', 'indexes', 0));
  const declared = JSON.parse(fs.readFileSync(path.join(root, 'firestore.indexes.json'), 'utf8'));
  for (const spec of declared.indexes) {
    const match = Array.isArray(deployed) && deployed.find(i => indexKey(i) === indexKey(spec));
    report.indexes.push({collection: spec.collectionGroup, fields: spec.fields.map(f => f.fieldPath), state: match?.state || deployed.error || 'MISSING'});
  }
  for (const spec of declared.fieldOverrides) {
    report.fields.push(await safe(async () => {
      const field = await request(firestore + `/collectionGroups/${spec.collectionGroup}/fields/${spec.fieldPath}`);
      const indexes = field.indexConfig?.indexes || [];
      return {collection: spec.collectionGroup, field: spec.fieldPath, ready: spec.indexes.every(expected =>
        indexes.some(i => i.queryScope === expected.queryScope && i.state === 'READY' &&
          i.fields?.some(f => f.fieldPath === spec.fieldPath && f.order === expected.order)))};
    }));
  }
  for (const spec of queries) {
    const result = await safe(async () => {
      await request(firestore + '/documents:runQuery', {structuredQuery: structuredQuery(spec)});
      return {ok: true};
    });
    report.queries.push({id: spec.id, ...result});
  }
  report.appCheck = await safe(async () => {
    const services = await all(`https://firebaseappcheck.googleapis.com/v1/projects/${projectId}/services`, 'services');
    return {services: services.map(s => ({service: s.name.split('/').at(-1), enforcementMode: s.enforcementMode}))};
  });
  report.ready = Object.values(report.rules).every(r => r.matchesLocal) &&
    report.indexes.every(i => i.state === 'READY') && report.fields.every(f => f.ready) && report.queries.every(q => q.ok);
  return report;
}

async function main() {
  const args = process.argv.slice(2);
  const value = name => args[args.indexOf(name) + 1];
  const projectId = args.includes('--project') ? value('--project') : '';
  if (!/^[a-z][a-z0-9-]{4,61}[a-z0-9]$/.test(projectId)) throw new Error('Provide --project <id>.');
  if (process.env.FIRESTORE_EMULATOR_HOST) throw new Error('Live audit cannot use emulator settings.');
  const auth = require('firebase-tools/lib/auth');
  const account = args.includes('--account') ? auth.getAllAccounts().find(a => a.user.email === value('--account')) : auth.getGlobalDefaultAccount();
  if (!account) throw new Error('Firebase CLI login required.');
  auth.setActiveAccount({}, account);
  const token = await auth.getAccessToken(account.tokens.refresh_token, ['https://www.googleapis.com/auth/cloud-platform']);
  const request = async (url, body) => {
    const response = await fetch(url, {
      method: body ? 'POST' : 'GET',
      headers: {Authorization: `Bearer ${token.access_token}`, 'Content-Type': 'application/json'},
      ...(body ? {body: JSON.stringify(body)} : {}), signal: AbortSignal.timeout(30000),
    });
    const json = await response.json();
    const failure = json.error || (Array.isArray(json) && json.find(item => item.error)?.error);
    if (!response.ok || failure) {
      // Google error messages can contain resource IDs and console URLs.
      const error = new Error('Read-only readiness request failed.');
      error.code = failure?.status || response.status;
      throw error;
    }
    return json;
  };
  const report = await audit(projectId, request);
  const destination = path.join(root, '.dart_tool', 'release-readiness.local.json');
  fs.mkdirSync(path.dirname(destination), {recursive: true});
  fs.writeFileSync(destination, JSON.stringify(report, null, 2));
  console.log(JSON.stringify({ready: report.ready,
    rulesMatch: Object.values(report.rules).every(r => r.matchesLocal),
    readyIndexes: report.indexes.filter(i => i.state === 'READY').length,
    declaredIndexes: report.indexes.length, queriesPassed: report.queries.filter(q => q.ok).length,
    queriesChecked: report.queries.length, report: '.dart_tool/release-readiness.local.json', readOnly: true}));
  if (!report.ready) process.exitCode = 2;
}

module.exports = {audit};
if (require.main === module) main().catch(error => {
  console.error(error.code || 'Read-only readiness audit failed. Check Firebase CLI login and IAM locally.');
  process.exitCode = 1;
});
