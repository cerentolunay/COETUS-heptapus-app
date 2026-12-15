'use strict';

// Self-declared eligibility. This does not verify identity or documents.
const MINIMUM_AGE = 16;
const POLICY_VERSION = 1;
function birthDateFromParts(parts, now = new Date()) {
  const {year, month, day} = parts || {};
  if (![year, month, day].every(Number.isInteger) || year < 1900 || month < 1 || month > 12 || day < 1 || day > 31) return null;
  const birth = new Date(Date.UTC(year, month - 1, day));
  if (birth.getUTCFullYear() !== year || birth.getUTCMonth() !== month - 1 || birth.getUTCDate() !== day) return null;
  const today = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate()));
  return birth > today ? null : birth;
}
function eligibleBirthDate(parts, now = new Date()) {
  const birth = birthDateFromParts(parts, now);
  if (!birth) return false;
  let age = now.getUTCFullYear() - birth.getUTCFullYear();
  if (now.getUTCMonth() < birth.getUTCMonth() ||
      (now.getUTCMonth() === birth.getUTCMonth() && now.getUTCDate() < birth.getUTCDate())) age--;
  return age >= MINIMUM_AGE;
}
module.exports = {MINIMUM_AGE, POLICY_VERSION, birthDateFromParts, eligibleBirthDate};
