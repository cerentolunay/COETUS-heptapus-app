'use strict';
const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs'), path = require('node:path');
const {audit} = require('./audit_release_readiness');
const {queries, structuredQuery} = require('./release_queries');
const declared = JSON.parse(fs.readFileSync(path.join(__dirname, '../firestore.indexes.json'), 'utf8'));

function fakeRequest(fail = false) {
  const calls = [];
  const request = async (url, body) => {
    calls.push({url, body});
    if (url.includes('/documents:runQuery')) {
      assert.deepEqual(body.structuredQuery.select, {fields: [{fieldPath: '__name__'}]});
      assert.equal(body.structuredQuery.limit, 1);
      if (fail && body.structuredQuery.from[0].collectionId === 'contentReports') {
        const error = new Error('Sensitive Google error with private resource details');
        error.code = 'FAILED_PRECONDITION';
        throw error;
      }
      return [{document: {name: 'private-document-id-must-not-be-logged'}}];
    }
    assert.equal(body, undefined, 'Only the read-only runQuery API may use POST.');
    if (url.includes('/releases?')) return {releases: ['cloud.firestore', 'firebase.storage'].map((service, i) => ({
      name: 'projects/demo-coetus/releases/' + service, rulesetName: 'projects/demo-coetus/rulesets/' + i,
    }))};
    if (url.includes('/rulesets/')) {
      const filename = url.endsWith('/0') ? 'firestore.rules' : 'storage.rules';
      return {source: {files: [{content: fail ? 'old rules' : fs.readFileSync(path.join(__dirname, '..', filename), 'utf8')}]}};
    }
    if (url.includes('/indexes?')) {
      assert.equal(new URL(url).searchParams.get('pageSize'), '0');
      // Exercise pagination and the implicit __name__ suffix from the API.
      const source = fail ? declared.indexes.slice(1) : declared.indexes;
      const indexes = source.map((spec, i) => ({...spec,
        name: `projects/demo-coetus/databases/(default)/collectionGroups/${spec.collectionGroup}/indexes/${i}`,
        fields: [...spec.fields, {fieldPath: '__name__', order: 'DESCENDING'}], state: 'READY',
      }));
      return url.includes('pageToken=next') ? {indexes: indexes.slice(1)} : {indexes: indexes.slice(0, 1), nextPageToken: 'next'};
    }
    if (url.includes('/fields/')) {
      const spec = declared.fieldOverrides.find(s => url.endsWith(`/collectionGroups/${s.collectionGroup}/fields/${s.fieldPath}`));
      return {indexConfig: {indexes: spec.indexes.map(i => ({queryScope: i.queryScope, state: 'READY', fields: [{fieldPath: spec.fieldPath, order: i.order}]}))}};
    }
    if (url.includes('/services?')) return {services: [{name: 'projects/demo-coetus/services/firestore.googleapis.com', enforcementMode: 'UNENFORCED'}]};
    throw new Error('Unexpected endpoint: ' + url);
  };
  return {calls, request};
}

test('read-only release audit checks all rules, paginated indexes, field scopes and bounded query shapes without logging document data', async () => {
  const mock = fakeRequest();
  const report = await audit('demo-coetus', mock.request);
  assert.equal(report.ready, true);
  assert.equal(report.queries.length, queries.length);
  assert.equal(report.indexes.length, declared.indexes.length);
  assert.equal(report.fields.length, declared.fieldOverrides.length);
  assert.equal(JSON.stringify(report).includes('private-document-id'), false);
  assert.equal(mock.calls.some(c => /deploy|:setIamPolicy|:enable|billing/.test(c.url)), false);
});

test('release audit distinguishes an emulator pass from missing live indexes/rules and failed live query plans', async () => {
  const report = await audit('demo-coetus', fakeRequest(true).request);
  assert.equal(report.ready, false);
  assert.equal(report.indexes.some(i => i.state === 'MISSING'), true);
  assert.equal(report.rules['storage.rules'].matchesLocal, false);
  assert.equal(report.queries.some(q => q.error === 'FAILED_PRECONDITION'), true);
  assert.equal(JSON.stringify(report).includes('Sensitive Google error'), false);
  for (const spec of queries) assert.equal(structuredQuery(spec).limit, 1);
});
