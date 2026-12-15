'use strict';
const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const {MINIMUM_AGE, POLICY_VERSION, birthDateFromParts, eligibleBirthDate} = require('./age_policy');

test('server uses the chosen policy and matches the Flutter policy version', () => {
  const dart = fs.readFileSync(path.join(__dirname, '../lib/features/auth/domain/age_policy.dart'), 'utf8');
  assert.equal(Number(dart.match(/minimumAge = (\d+)/)[1]), MINIMUM_AGE);
  assert.equal(Number(dart.match(/version = (\d+)/)[1]), POLICY_VERSION);
  assert.equal(MINIMUM_AGE, 16);
});
test('calendar validation rejects missing, forged, future and normalized-overflow dates', () => {
  const now = new Date('2026-12-15T12:00:00Z');
  for (const parts of [null, {}, {year:'2000',month:1,day:1}, {year:2010,month:2,day:30}, {year:2027,month:1,day:1}, {year:2000,month:13,day:1}]) {
    assert.equal(birthDateFromParts(parts, now), null);
    assert.equal(eligibleBirthDate(parts, now), false);
  }
});
test('the exact birthday is accepted and leap anniversaries use March first', () => {
  const birthday = {year:2010,month:12,day:15};
  assert.equal(eligibleBirthDate(birthday, new Date('2026-12-14T23:59:59Z')), false);
  assert.equal(eligibleBirthDate(birthday, new Date('2026-12-15T00:00:00Z')), true);
  const leap = {year:2084,month:2,day:29};
  assert.equal(eligibleBirthDate(leap, new Date('2100-02-28T23:59:59Z')), false);
  assert.equal(eligibleBirthDate(leap, new Date('2100-03-01T00:00:00Z')), true);
});
