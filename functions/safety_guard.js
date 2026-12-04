'use strict';
const {getFirestore} = require('firebase-admin/firestore');
const {HttpsError} = require('firebase-functions/v2/https');
const {createHash}=require('node:crypto');
const quarantinePath=(uid,path)=>`moderationQuarantine/${uid}/${createHash('sha256').update(JSON.stringify([path])).digest('hex')}/file`;
async function safety(tx, uid) {
  return (await tx.get(getFirestore().doc(`userSafety/${uid}`))).data() || {};
}
async function requireInteraction(tx, actor, other = actor, cache = new Map()) {
  const get=path=>{if(!cache.has(path))cache.set(path,tx.get(getFirestore().doc(path)));return cache.get(path);};
  const [own,theirs,deleting,otherDeleting]=await Promise.all([get(`userSafety/${actor}`),get(`userSafety/${other}`),
    get(`accountDeletions/${actor}`),get(`accountDeletions/${other}`)]);
  const a=own.data() || {},b=theirs.data() || {};
  if(deleting.exists || otherDeleting.exists)throw new HttpsError('failed-precondition','Bu hesap silinme sürecinde.');
  if (a.restricted || b.restricted || (a.blockedUserIds || []).includes(other) ||
      (b.blockedUserIds || []).includes(actor)) {
    throw new HttpsError('permission-denied', 'Bu kullanıcıyla yeni etkileşim başlatılamıyor.');
  }
}
module.exports = {safety, requireInteraction,quarantinePath};
