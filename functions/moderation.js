'use strict';
const {createHash,randomUUID} = require('node:crypto');
const {getFirestore, FieldValue, Timestamp, FieldPath} = require('firebase-admin/firestore');
const {getStorage} = require('firebase-admin/storage');
const {onCall, HttpsError} = require('firebase-functions/v2/https');
const {onDocumentCreated} = require('firebase-functions/v2/firestore');
const {requireActiveAccount} = require('./account_guard');
const {safety, requireInteraction,quarantinePath} = require('./safety_guard');
const {portfolioContribution} = require('./verification_policy');
const db = getFirestore();
const options = {region:'europe-west1', minInstances:0, maxInstances:3, invoker:'public'};
const key = (...v) => createHash('sha256').update(JSON.stringify(v)).digest('hex');
function id(v) {
  if (typeof v !== 'string' || !v || v.length > 200 || v.includes('/')) throw new HttpsError('invalid-argument','Geçersiz kayıt.');
  return v;
}
function text(v, min = 10, max = 500) {
  if (typeof v !== 'string' || v.trim().length < min || v.trim().length > max) throw new HttpsError('invalid-argument',`Açıklama ${min}–${max} karakter olmalı.`);
  return v.trim();
}
async function actor(r) { return requireActiveAccount(r); }
async function moderator(r) {
  const uid = await actor(r);
  if (r.auth.token.contentModerator !== true) throw new HttpsError('permission-denied','Bu işlem için moderasyon yetkisi gerekli.');
  if((await db.doc(`moderationAccess/${uid}`).get()).data()?.enabled !== true)throw new HttpsError('permission-denied','Moderasyon erişimi etkin değil.');
  return uid;
}
function targetOf(data) {
  const type = data.targetType || (data.entryId ? 'portfolio' : '');
  const targetId = id(data.targetId || data.entryId);
  switch (type) {
    case 'profile': return {type, path:`users/${targetId}`};
    case 'post': return {type, path:`communityPosts/${targetId}`};
    case 'portfolio': return {type, path:`skillVerifications/${targetId}`};
    case 'comment': return {type, path:`communityPosts/${id(data.parentId)}/comments/${targetId}`};
    case 'message': return {type, path:`chats/${id(data.parentId)}/messages/${targetId}`};
    default: throw new HttpsError('invalid-argument','Şikâyet hedefi geçersiz.');
  }
}
const ownerOf = (type, d, path) => type === 'profile' ? path.split('/')[1] :
  type === 'message' ? d.senderId : type === 'portfolio' ? d.ownerId : d.authorId;
function evidence(type, d) {
  const fields = type === 'profile' ? ['name','displayName','username','bio','photoUrl'] :
    ['text','caption','description','authorName','ownerName','status','type','media','files','scheduleVersion','scheduledFor'];
  return Object.fromEntries(fields.filter(k => d[k] !== undefined).map(k => [k,d[k]]));
}
function wire(v) {
  if (v instanceof Timestamp) return v.toDate().toISOString();
  if (Array.isArray(v)) return v.map(wire);
  if (v && typeof v === 'object') return Object.fromEntries(Object.entries(v).map(([k,value]) => [k,wire(value)]));
  return v;
}
exports.setUserBlock = onCall(options, async r => {
  const uid = await actor(r), other = id(r.data?.userId), blocked = r.data?.blocked;
  if (other === uid || typeof blocked !== 'boolean') throw new HttpsError('invalid-argument','Engellenecek başka bir kullanıcı seç.');
  return db.runTransaction(async tx => {
    const ref = db.doc(`userSafety/${uid}`), otherRef = db.doc(`userSafety/${other}`);
    const [own, target, otherSafety,deleting,targetDeleting] = await Promise.all([tx.get(ref),tx.get(db.doc(`users/${other}`)),tx.get(otherRef),tx.get(db.doc(`accountDeletions/${uid}`)),tx.get(db.doc(`accountDeletions/${other}`))]);
    if(deleting.exists)throw new HttpsError('failed-precondition','Hesabın silinme sürecinde.');
    const data = own.data() || {}, ids = new Set(data.blockedUserIds || []);
    if (ids.has(other) === blocked) return {blocked};
    if (blocked && (!target.exists || targetDeleting.exists)) throw new HttpsError('not-found','Kullanıcı bulunamadı.');
    if (blocked && ids.size >= 200) throw new HttpsError('resource-exhausted','Engel listesi sınırına ulaşıldı.');
    if (blocked) ids.add(other); else ids.delete(other);
    tx.set(ref,{blockedUserIds:[...ids],visibilityVersion:(data.visibilityVersion || 0)+1,updatedAt:FieldValue.serverTimestamp()},{merge:true});
    if (target.exists && !targetDeleting.exists) tx.set(otherRef,{visibilityVersion:(otherSafety.data()?.visibilityVersion || 0)+1,updatedAt:FieldValue.serverTimestamp()},{merge:true});
    return {blocked};
  });
});
exports.getSafetyState = onCall(options, async r => {
  const uid = await actor(r);
  const [own, incoming] = await Promise.all([db.doc(`userSafety/${uid}`).get(),
    db.collection('userSafety').where('blockedUserIds','array-contains',uid).limit(1001).get()]);
  if (incoming.size > 1000) throw new HttpsError('resource-exhausted','Güvenlik durumu şu anda yüklenemiyor.');
  const blocked = own.data()?.blockedUserIds || [];
  return {blockedUserIds:blocked,unavailableUserIds:[...new Set([...blocked,...incoming.docs.map(d=>d.id)])],restricted:own.data()?.restricted === true};
});
exports.listBlockedUsers = onCall(options, async r => {
  const uid = await actor(r), ids = (await db.doc(`userSafety/${uid}`).get()).data()?.blockedUserIds || [];
  if (!ids.length) return {users:[]};
  const docs = await db.getAll(...ids.map(uid=>db.doc(`users/${uid}`)));
  return {users:docs.map(d=>({id:d.id,name:d.data()?.displayName || d.data()?.name || 'Silinmiş hesap'}))};
});
exports.discoverProfiles = onCall(options, async r => {
  const uid = await actor(r), limit = Math.min(50,Math.max(1,Number.isInteger(r.data?.limit) ? r.data.limit : 50));
  let q = db.collection('users').orderBy(FieldPath.documentId()).limit(limit);
  if (r.data?.cursor) q = q.startAfter(id(r.data.cursor));
  return db.runTransaction(async tx => {
    const ownSnapshot=await tx.get(db.doc(`userSafety/${uid}`));
    const own=ownSnapshot.data() || {},cache=new Map([[`userSafety/${uid}`,Promise.resolve(ownSnapshot)]]);
    if (own.restricted) return {profiles:[],nextCursor:null};
    const users = await tx.get(q), profiles = [];
    for (const user of users.docs) {
      if (user.id === uid || user.data().accountDeletionPending || user.data().agePolicyVersion !== 1) continue;
      try { await requireInteraction(tx,uid,user.id,cache); } catch (e) { if (['permission-denied','failed-precondition'].includes(e.code)) continue; throw e; }
      const [teach,learn,deleting] = await Promise.all([tx.get(user.ref.collection('teachSkills').limit(100)),tx.get(user.ref.collection('learnSkills').limit(100)),tx.get(db.doc(`accountDeletions/${user.id}`))]);
      if (deleting.exists) continue;
      const fields = ['name','displayName','username','bio','location','photoUrl','trustScore','verified','profileCompleted','availabilitySlots'];
      profiles.push({id:user.id,...Object.fromEntries(fields.filter(k=>user.data()[k]!==undefined).map(k=>[k,user.data()[k]])),
        teachSkills:teach.docs.map(d=>({id:d.id,...d.data()})),learnSkills:learn.docs.map(d=>({id:d.id,...d.data()}))});
    }
    return wire({profiles,nextCursor:users.size === limit ? users.docs.at(-1).id : null});
  });
});
async function reportContent(r) {
  const uid = await actor(r), target = targetOf(r.data || {}), reason = text(r.data.reason);
  const reasonCode = r.data.reasonCode || 'other';
  if (!['harassment','spam','hate','sexual','violence','fraud','stolen','other'].includes(reasonCode)) throw new HttpsError('invalid-argument','Şikâyet nedeni geçersiz.');
  const reportId = key(uid,target.path), ref = db.doc(`contentReports/${reportId}`);
  return db.runTransaction(async tx => {
    const legacyId=target.type==='portfolio'?Buffer.from(JSON.stringify([uid,r.data.targetId || r.data.entryId])).toString('base64url'):null;
    const [old,content,rate,deleting,legacy] = await Promise.all([tx.get(ref),tx.get(db.doc(target.path)),tx.get(db.doc(`reportLimits/${uid}`)),tx.get(db.doc(`accountDeletions/${uid}`)),legacyId?tx.get(db.doc(`contentReports/${legacyId}`)):null]);
    if(deleting.exists)throw new HttpsError('failed-precondition','Hesabın silinme sürecinde.');
    if (old.exists) return {reportId,alreadyReported:true};
    if(legacy?.exists)return {reportId:legacy.id,alreadyReported:true};
    if (!content.exists) throw new HttpsError('not-found','Şikâyet edilecek kayıt bulunamadı.');
    const d = content.data(), ownerId = id(ownerOf(target.type,d,target.path));
    if((await tx.get(db.doc(`accountDeletions/${ownerId}`))).exists)throw new HttpsError('not-found','İçerik sahibi silinme sürecinde.');
    if (ownerId === uid) throw new HttpsError('invalid-argument','Kendi içeriğini şikâyet edemezsin.');
    if (target.type === 'message') {
      const chat = await tx.get(db.doc(`chats/${id(r.data.parentId)}`));
      if (!chat.data()?.participants?.includes(uid)) throw new HttpsError('permission-denied','Bu mesaja erişimin yok.');
    } else if (target.type === 'comment') {
      const post = await tx.get(db.doc(`communityPosts/${id(r.data.parentId)}`));
      if (post.data()?.status !== 'published' || ['hidden','removed'].includes(d.moderationState)) throw new HttpsError('not-found','Yorum yayında değil.');
    } else if (['post','portfolio'].includes(target.type) && d.status !== 'published') throw new HttpsError('not-found','İçerik yayında değil.');
    const now = Date.now(), previous = rate.data() || {}, sameWindow = now-(previous.windowStartedAt?.toMillis() || 0) < 86400000;
    if (sameWindow && previous.count >= 20) throw new HttpsError('resource-exhausted','Günlük şikâyet sınırına ulaştın.');
    tx.set(rate.ref,{count:sameWindow ? previous.count+1 : 1,windowStartedAt:sameWindow ? previous.windowStartedAt : Timestamp.fromMillis(now)});
    tx.create(ref,{reporterId:uid,ownerId,targetType:target.type,targetId:r.data.targetId || r.data.entryId,
      ...(r.data.parentId ? {parentId:r.data.parentId} : {}),targetPath:target.path,reasonCode,reason,
      evidence:evidence(target.type,d),status:'open',revision:0,createdAt:FieldValue.serverTimestamp(),updatedAt:FieldValue.serverTimestamp()});
    return {reportId,alreadyReported:false};
  });
}
exports.reportContent = onCall(options,reportContent);
exports.reportPortfolioEntry = onCall(options,r=>reportContent({...r,data:{...r.data,targetType:'portfolio',targetId:r.data?.entryId}}));

exports.getModerationReport = onCall(options,async r=>{
  await moderator(r);
  const report=await db.doc(`contentReports/${id(r.data?.reportId)}`).get();
  if(!report.exists)throw new HttpsError('not-found','Şikâyet bulunamadı.');
  const data=report.data(),target=targetOf(data),content=await db.doc(target.path).get();
  const captured=data.evidence || (content.exists?evidence(target.type,content.data()):{});
  const files=target.type==='post'?[captured.media?.path].filter(Boolean):target.type==='portfolio'?(captured.files || []).map(f=>f.path):[];
  const reviewMediaPaths=[];
  for(const path of files){
    const bucket=getStorage().bucket();
    if((await bucket.file(path).exists())[0])reviewMediaPaths.push(path);
    else if((await bucket.file(quarantinePath(data.ownerId,path)).exists())[0])reviewMediaPaths.push(quarantinePath(data.ownerId,path));
  }
  return wire({report:{id:report.id,...data,targetType:target.type,
    evidence:captured,reviewMediaPaths}});
});

exports.moderateReport = onCall(options, async r => {
  const uid = await moderator(r), reportId = id(r.data?.reportId), requestId = id(r.data?.requestId);
  const action = r.data.action, reason = text(r.data.reason), revision = r.data.expectedRevision;
  if (!['review','dismiss','hide','remove','restore','restrict','unrestrict'].includes(action) || !Number.isInteger(revision)) throw new HttpsError('invalid-argument','Moderasyon işlemi geçersiz.');
  const reportRef = db.doc(`contentReports/${reportId}`), logRef = reportRef.collection('actions').doc(key(uid,requestId));
  const result = await db.runTransaction(async tx => {
    const [report,receipt,access] = await Promise.all([tx.get(reportRef),tx.get(logRef),tx.get(db.doc(`moderationAccess/${uid}`))]);
    if(access.data()?.enabled!==true)throw new HttpsError('permission-denied','Moderasyon erişimi kaldırıldı.');
    if (receipt.exists) {
      if (receipt.data().action !== action || receipt.data().reason !== reason) throw new HttpsError('already-exists','İşlem anahtarı başka işlem için kullanılmış.');
      return {revision:receipt.data().revision,jobId:receipt.data().jobId || null};
    }
    if (!report.exists) throw new HttpsError('not-found','Şikâyet bulunamadı.');
    const data = report.data(), target = targetOf(data), targetRef = db.doc(target.path);
    if ((data.revision || 0) !== revision) throw new HttpsError('failed-precondition','Şikâyet başka bir yönetici tarafından güncellendi. Yenile.');
    const originalRef = db.doc(`moderationOriginals/${key(target.path)}`);
    const [content,original,guard,owner] = await Promise.all([tx.get(targetRef),tx.get(originalRef),tx.get(db.doc(`userSafety/${data.ownerId}`)),tx.get(db.doc(`users/${data.ownerId}`))]);
    const now = FieldValue.serverTimestamp(), version = revision+1;
    let paths = [], jobId = null;
    if (['restrict','unrestrict'].includes(action)) {
      tx.set(guard.ref,{restricted:action === 'restrict',restrictionReason:reason,updatedBy:uid,updatedAt:now,visibilityVersion:(guard.data()?.visibilityVersion || 0)+1},{merge:true});
    } else if (['hide','remove','restore'].includes(action)) {
      if (target.type === 'profile') throw new HttpsError('invalid-argument','Profil için kullanıcı kısıtlamasını kullan.');
      if (!content.exists) throw new HttpsError('not-found','İçerik bulunamadı.');
      const d = content.data();
      if(target.type==='portfolio' && d.files?.length && owner.exists){
        const counts={...(owner.data().portfolioSkillCounts || {})},countKey=Buffer.from(JSON.stringify([d.skillId])).toString('base64url');
        const before=portfolioContribution(counts);
        if(action==='restore' && d.moderationState==='hidden')counts[countKey]=(counts[countKey] || 0)+1;
        else if(['hide','remove'].includes(action) && d.status==='published')counts[countKey]=Math.max(0,(counts[countKey] || 0)-1);
        tx.update(owner.ref,{portfolioSkillCounts:counts,portfolioTrust:portfolioContribution(counts),trustScore:Math.max(0,Math.min(100,(owner.data().trustScore || 0)+portfolioContribution(counts)-before))});
      }
      if (action === 'restore') {
        if (d.moderationState !== 'hidden' || d.status === 'deleted' || !original.exists) throw new HttpsError('failed-precondition','Bu içerik geri yüklenemez.');
        tx.update(targetRef,{...original.data().fields,moderationState:'restored',moderatedAt:now});
        tx.update(originalRef,{downloadToken:randomUUID()});
      } else {
        if (d.status === 'deleted' || d.moderationState === 'removed') throw new HttpsError('failed-precondition','İçerik zaten kaldırılmış.');
        if (!original.exists) tx.create(originalRef,{ownerId:data.ownerId,fields:evidence(target.type,d),quarantineToken:randomUUID(),createdAt:now});
        const state = action === 'hide' ? 'hidden' : 'removed';
        const patch = {moderationState:state,moderatedAt:now};
        if (target.type === 'message' || target.type === 'comment') {
          patch.text = action === 'hide' ? 'Bu içerik moderasyon nedeniyle gizlendi.' : 'Bu içerik kaldırıldı.';
          if (target.type === 'message') Object.assign(patch,{type:'system',scheduleVersion:FieldValue.delete(),scheduledFor:FieldValue.delete()});
        } else patch.status = state;
        tx.update(targetRef,patch);
      }
      paths = target.type === 'post' ? [d.media?.path].filter(Boolean) : target.type === 'portfolio' ? (d.files || []).map(f=>f.path) : [];
      if (paths.length) {
        jobId = key(reportId,logRef.id);
        tx.create(db.doc(`moderationMediaJobs/${jobId}`),{paths,targetPath:target.path,ownerId:data.ownerId,status:'pending',createdAt:now});
      }
    }
    tx.create(logRef,{actorId:uid,ownerId:data.ownerId,action,reason,revision:version,jobId,createdAt:now});
    tx.update(reportRef,{status:action === 'review' ? 'reviewing' : 'resolved',revision:version,decision:action,decisionReason:reason,reviewedBy:uid,updatedAt:now});
    return {revision:version,jobId};
  });
  if (result.jobId) await revokeMediaTokens(result.jobId);
  return {revision:result.revision};
});
async function revokeMediaTokens(jobId) {
  const ref = db.doc(`moderationMediaJobs/${jobId}`), job = await ref.get();
  if (!job.exists || job.data().status === 'done') return;
  // Delayed or duplicate jobs follow current visibility, so an older hide job
  // cannot leave a subsequently restored image inaccessible.
  let stable=false;
  for(let attempt=0;attempt<3;attempt++){
    const current=await db.doc(job.data().targetPath).get();
    const tokens=await db.doc(`moderationOriginals/${key(job.data().targetPath)}`).get();
    const deletion=await db.doc(`accountDeletions/${job.data().ownerId}`).get();
    const visible=!deletion.exists && current.exists && current.data().status==='published' && current.data().moderationState==='restored';
    for (const path of job.data().paths) {
      const bucket=getStorage().bucket(),live=bucket.file(path);
      const quarantine=bucket.file(quarantinePath(job.data().ownerId,path));
      try {
        if(deletion.exists || !current.exists || current.data().status==='deleted'){await live.delete({ignoreNotFound:true});await quarantine.delete({ignoreNotFound:true});}
        else if(visible){
          if((await quarantine.exists())[0])await quarantine.copy(live,{metadata:{firebaseStorageDownloadTokens:tokens.data().downloadToken},cacheControl:'private, max-age=0, no-store'});
        }else if((await live.exists())[0]){
          // A private copy preserves reversibility. Removing the public object
          // also invalidates old download URLs, independently of token caches.
          await live.copy(quarantine,{metadata:{firebaseStorageDownloadTokens:tokens.data().quarantineToken},cacheControl:'private, max-age=0, no-store'});
          await live.delete({ignoreNotFound:true});
        }
      }
      catch (e) { if (Number(e.code) !== 404) throw e; }
    }
    const latest=await db.doc(job.data().targetPath).get();
    const latestTokens=await db.doc(`moderationOriginals/${key(job.data().targetPath)}`).get();
    const deletedAfter=await db.doc(`accountDeletions/${job.data().ownerId}`).get();
    if(deletedAfter.exists || !latest.exists || latest.data().status==='deleted'){
      for(const path of job.data().paths){await getStorage().bucket().file(path).delete({ignoreNotFound:true});await getStorage().bucket().file(quarantinePath(job.data().ownerId,path)).delete({ignoreNotFound:true});}
      stable=true;break;
    }
    const stillVisible=latest.exists && latest.data().status==='published' && latest.data().moderationState==='restored';
    if(visible===stillVisible && tokens.data()?.downloadToken===latestTokens.data()?.downloadToken &&
      tokens.data()?.quarantineToken===latestTokens.data()?.quarantineToken){stable=true;break;}
  }
  if(!stable)throw new Error('Media visibility changed repeatedly; retry required.');
  await ref.update({status:'done',completedAt:FieldValue.serverTimestamp()});
}
exports.revokeModeratedMedia = onDocumentCreated({document:'moderationMediaJobs/{jobId}',region:'europe-west1',minInstances:0,maxInstances:2,retry:true},
  event=>revokeMediaTokens(event.params.jobId));
