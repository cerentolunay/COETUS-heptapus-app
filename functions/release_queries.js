'use strict';

// The same bounded query shapes run in emulator authorization tests and in the
// optional read-only live audit. Probe identities are deliberately nonexistent.
const eq = (field, value) => [field, 'EQUAL', {stringValue: value}];
const own = '__coetus_readiness_probe__';
const queries = [
  {id: 'community-feed', collection: 'communityPosts', filters: [eq('status', 'published')], order: ['createdAt', 'DESCENDING']},
  {id: 'moderation-queue', collection: 'contentReports', filters: [eq('status', 'open')], order: ['createdAt', 'DESCENDING'], moderator: true},
  {id: 'own-portfolio', collection: 'skillVerifications', filters: [eq('ownerId', own)]},
  {id: 'public-portfolio', collection: 'skillVerifications', filters: [eq('ownerId', own), ['status', 'IN', {arrayValue: {values: ['approved', 'published'].map(stringValue => ({stringValue}))}}]]},
  ...['chats', 'matches', 'sessions', 'profileConnections', 'escrows'].map(collection => ({
    id: collection + '-participant', collection, filters: [['participants', 'ARRAY_CONTAINS', {stringValue: own}]],
  })),
  {id: 'notifications', collection: 'notifications', filters: [eq('userId', own)]},
  {id: 'unread-notifications', collection: 'notifications', filters: [eq('userId', own), ['read', 'EQUAL', {booleanValue: false}]]},
  {id: 'own-ledger-outgoing', collection: 'transactions', filters: [eq('fromUserId', own)]},
  {id: 'own-ledger-incoming', collection: 'transactions', filters: [eq('toUserId', own)]},
  {id: 'report-owner', collection: 'contentReports', filters: [eq('reporterId', own)]},
  {id: 'due-exchanges', collection: 'exchangeTimeoutJobs', filters: [['dueAt', 'LESS_THAN_OR_EQUAL', {timestampValue: '2000-01-01T00:00:00Z'}]], order: ['dueAt', 'ASCENDING'], serverOnly: true},
  ...[['comments', 'authorId'], ['likes', 'userId']].map(([collection, field]) => ({
    id: collection + '-account-deletion', collection, allDescendants: true, filters: [eq(field, own)], serverOnly: true,
  })),
];

function structuredQuery(spec) {
  const filters = spec.filters.map(([fieldPath, op, value]) => ({fieldFilter: {field: {fieldPath}, op, value}}));
  return {
    // Never return content, contact data, balances or moderation evidence.
    select: {fields: [{fieldPath: '__name__'}]},
    from: [{collectionId: spec.collection, ...(spec.allDescendants ? {allDescendants: true} : {})}],
    where: filters.length === 1 ? filters[0] : {compositeFilter: {op: 'AND', filters}},
    ...(spec.order ? {orderBy: [{field: {fieldPath: spec.order[0]}, direction: spec.order[1]}]} : {}),
    limit: 1,
  };
}

function indexKey(spec) {
  return JSON.stringify([spec.collectionGroup || spec.name?.split('/collectionGroups/')[1]?.split('/')[0],
    spec.queryScope, spec.fields.filter(f => f.fieldPath !== '__name__').map(f => [f.fieldPath, f.order || f.arrayConfig])]);
}

module.exports = {queries, structuredQuery, indexKey, probeUid: own};
