'use strict';
const {test,before,beforeEach,after}=require('node:test');
const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const {initializeTestEnvironment,assertFails,assertSucceeds}=require('@firebase/rules-unit-testing');
const {doc,setDoc,updateDoc,getDoc,getDocs,collection,query,where,serverTimestamp,writeBatch}=require('firebase/firestore');
// Existing workflow cases use admitted actors; age_gate_emulator tests pending actors explicitly.
const eligibleContext = (uid, claims = {}) => env.authenticatedContext(uid, {coetusAgePolicy:1, ...claims});
const enabled=!!process.env.FIRESTORE_EMULATOR_HOST;
let env,db,api,bucket;
before(async()=>{
  if(!enabled)return;
  process.env.GCLOUD_PROJECT='demo-coetus';process.env.FIREBASE_CONFIG=JSON.stringify({projectId:'demo-coetus',storageBucket:'demo-coetus.appspot.com'});
  env=await initializeTestEnvironment({projectId:'demo-coetus',firestore:{rules:fs.readFileSync(path.join(__dirname,'../firestore.rules'),'utf8')},
    storage:{rules:fs.readFileSync(path.join(__dirname,'../storage.rules'),'utf8')}});
  api=require('./index');db=require('firebase-admin/firestore').getFirestore();bucket=require('firebase-admin/storage').getStorage().bucket();
});
beforeEach(async()=>{if(enabled){await env.clearFirestore();await bucket.deleteFiles();}});
after(async()=>{if(enabled){await env.cleanup();await require('firebase-admin/app').deleteApp(require('firebase-admin/app').getApp());}});
const check=(name,fn)=>test(name,{skip:!enabled},fn);
const request=(uid,data,mod=false)=>({auth:{uid,token:{coetusAgePolicy:1,contentModerator:mod}},data});
const client=(uid,mod=false)=>eligibleContext(uid,{contentModerator:mod}).firestore();
async function seed(){
  for(const uid of ['a','b','other','mod']){
    await db.doc(`users/${uid}`).set({id:uid,agePolicyVersion:1,displayName:uid,credits:200,lockedCredits:0,trustScore:0,portfolioSkillCounts:{}});
    await db.doc(`users/${uid}/teachSkills/skill`).set({id:'skill',name:'Python',normalizedName:'python',level:3});
    await db.doc(`users/${uid}/learnSkills/skill`).set({id:'skill',name:'Python',normalizedName:'python',level:1});
  }
  await db.doc('moderationAccess/mod').set({enabled:true});
  await db.doc('chats/chat').set({participants:['a','b'],status:'active'});
  await db.doc('chats/chat/messages/message').set({senderId:'b',text:'Şikâyete konu örnek mesaj',type:'text'});
  await db.doc('communityPosts/post').set({authorId:'b',authorName:'B',skillId:'skill',caption:'Şikâyete konu paylaşım',status:'published',likeCount:0,commentCount:1,supportTotal:0});
  await db.doc('communityPosts/post/comments/comment').set({authorId:'b',text:'Şikâyete konu yorum'});
  await db.doc('skillVerifications/work').set({ownerId:'b',type:'portfolio',description:'Şikâyete konu çalışma',skillId:'skill',files:[],status:'published'});
}
const block=(uid,other,blocked=true)=>api.setUserBlock.run(request(uid,{userId:other,blocked}));
async function report(type='post',targetId='post',parentId){
  return api.reportContent.run(request('a',{targetType:type,targetId,...(parentId?{parentId}:{}),reasonCode:'harassment',reason:'Bu içerikte açık bir tehdit bulunuyor.'}));
}
const act=(reportId,action,version=0,key=`${action}-${version}`)=>api.moderateReport.run(request('mod',{reportId,action,expectedRevision:version,requestId:key,reason:'İçerik incelendi, gerekçeli karar kaydediliyor.'},true));
const denied=p=>assert.rejects(p,e=>['permission-denied','failed-precondition'].includes(e.code));
check('only server-owned blocking can change safety state and both directions gate interactions',async()=>{
  await seed();
  await assertFails(setDoc(doc(client('a'),'chats/chat/messages/fake_system'),{senderId:'a',type:'system',text:'Sahte sistem mesajı'}));
  await assertFails(setDoc(doc(client('a'),'userSafety/a'),{blockedUserIds:['b']}));
  await assert.rejects(block('a','a'),e=>e.code==='invalid-argument');
  await block('a','b');await block('b','a');await block('a','b',false);
  const s=await api.getSafetyState.run(request('a',{}));assert.deepEqual(s.blockedUserIds,[]);assert.ok(s.unavailableUserIds.includes('b'));
  for(const [uid,other] of [['a','b'],['b','a']]){
    await assertFails(setDoc(doc(client(uid),'chats/chat/messages/new-'+uid),{senderId:uid,type:'text',text:'Engelden kaçma'}));
    await assertFails(setDoc(doc(client(uid),'chats/new-'+uid),{participants:[uid,other],status:'active'}));
    await assertFails(setDoc(doc(client(uid),'notifications/new-'+uid),{senderId:uid,userId:other,type:'new_message',text:'Sahte bildirim'}));
    await assertFails(updateDoc(doc(client(uid),'chats/chat'),{participantNames:{a:'Hakaret',b:'Başka metin'},skillName:'Yeni metin'}));
    await assertFails(updateDoc(doc(client(uid),'chats/chat'),{status:'completed',updatedAt:serverTimestamp()}));
  }
  await db.doc('profileConnections/face_saved').set({participants:['a','b'],status:'confirmed'});
  await assertFails(setDoc(doc(client('a'),'chats/face_saved'),{id:'face_saved',participants:['a','b'],participantNames:{a:'A',b:'B'},
    kind:'in_person',credits:0,status:'active',createdAt:serverTimestamp(),updatedAt:serverTimestamp()}));
  await block('b','a',false);
  await assertSucceeds(setDoc(doc(client('a'),'chats/chat/messages/new'),{senderId:'a',text:'Artık gönderilebilir',type:'text'}));
});
check('server discovery excludes blocked and restricted users and omits private wallet and email fields',async()=>{
  await seed();await block('b','a');
  await db.doc('userSafety/other').set({restricted:true});
  const result=await api.discoverProfiles.run(request('a',{limit:50}));
  assert.deepEqual(result.profiles.map(p=>p.id),['mod']);
  assert.equal(result.profiles[0].email,undefined);assert.equal(result.profiles[0].credits,undefined);
  await assertFails(getDocs(collection(client('a'),'users')));
  await assertSucceeds(getDoc(doc(client('a'),'users/b'))); // settlement wallet reads survive
});
check('username edits and new chat IDs cannot bypass blocks; QR connections and legacy offers are denied',async()=>{
  await seed();await block('a','b');await db.doc('users/b').update({username:'changed_alias'});
  const c=client('b');
  await assertFails(setDoc(doc(c,'matches/bypass'),{requesterId:'b',receiverId:'a',participants:['a','b'],status:'pending',skillName:'Python',credits:30}));
  await assertFails(setDoc(doc(c,'profileConnections/face_a_b'),{participants:['a','b'],confirmedBy:['b'],status:'pending',createdAt:serverTimestamp(),updatedAt:serverTimestamp()}));
  await db.doc('matches/legacy').set({requesterId:'a',receiverId:'b',participants:['a','b'],status:'pending',skillName:'Python',credits:30});
  await denied(api.acceptLearningOffer.run(request('b',{matchId:'legacy'})));
  assert.equal((await db.doc('users/a').get()).data().credits,200);
});
check('blocked or restricted accounts cannot comment, support, publish, like or add portfolio work',async()=>{
  await seed();await block('b','a');
  await denied(api.addCommunityComment.run(request('a',{postId:'post',commentId:'new',text:'Yeni bir yorum'})));
  await denied(api.setCommunityLike.run(request('a',{postId:'post',liked:true})));
  await denied(api.supportCommunityPost.run(request('a',{postId:'post',requestId:'tip',amount:3})));
  await db.doc('userSafety/a').set({restricted:true},{merge:true});
  await denied(api.publishCommunityPost.run(request('a',{postId:'new',skillId:'skill',caption:'Yeni bir paylaşım'})));
  await denied(api.submitSkillEvidence.run(request('a',{entryId:'new',skillId:'skill',description:'Yeni bir portföy çalışması',paths:[]})));
  assert.equal((await db.doc('users/a').get()).data().credits,200);
});
check('reports validate target ownership and message access, deduplicate and retain limited evidence privately',async()=>{
  await seed();const first=await report();await report();
  assert.equal((await db.collection('contentReports').get()).size,1);
  assert.equal((await db.doc('reportLimits/a').get()).data().count,1);
  await assertFails(getDoc(doc(client('b'),`contentReports/${first.reportId}`)));
  await assertSucceeds(getDoc(doc(client('a'),`contentReports/${first.reportId}`)));
  await assertFails(updateDoc(doc(client('a'),`contentReports/${first.reportId}`),{status:'resolved'}));
  await assert.rejects(api.reportContent.run(request('other',{targetType:'message',targetId:'message',parentId:'chat',reason:'Mesajı görmeden şikâyet ediyorum.'})),e=>e.code==='permission-denied');
  await assert.rejects(api.reportContent.run(request('b',{targetType:'post',targetId:'post',reason:'Kendi içeriğimi rapor ediyorum.'})),e=>e.code==='invalid-argument');
  const profile=await report('profile','b');
  const evidence=(await db.doc(`contentReports/${profile.reportId}`).get()).data().evidence;
  assert.equal(evidence.email,undefined);assert.equal(evidence.credits,undefined);
});
check('20 new reports per day are enforced transactionally; repeats and resolved reports do not reopen',async()=>{
  await seed();
  for(let i=0;i<21;i++)await db.doc(`users/target${i}`).set({displayName:'Test'});
  for(let i=0;i<19;i++)await report('profile',`target${i}`);
  const raced=await Promise.allSettled([report('profile','target19'),report('profile','target20')]);
  assert.equal(raced.filter(r=>r.status==='fulfilled').length,1);
  assert.ok(raced.find(r=>r.status==='rejected').reason.code==='resource-exhausted');
  const remaining=raced[0].status==='rejected'?'target19':'target20';
  const again=await report('profile','target0');await act(again.reportId,'dismiss');
  await report('profile','target0');assert.equal((await db.doc(`contentReports/${again.reportId}`).get()).data().status,'resolved');
  await db.doc('reportLimits/a').update({windowStartedAt:require('firebase-admin/firestore').Timestamp.fromMillis(Date.now()-86400001)});
  await report('profile',remaining);assert.equal((await db.doc('reportLimits/a').get()).data().count,1);
});
check('normal users and revoked moderators cannot manage reports or grant themselves privileges',async()=>{
  await seed();const r=await report();
  await db.doc('users/a').update({contentModerator:true});
  const payload={reportId:r.reportId,action:'hide',expectedRevision:0,requestId:'forged',reason:'Kendime yönetim yetkisi veriyorum.'};
  await denied(api.moderateReport.run(request('a',payload)));
  await assertFails(setDoc(doc(client('a'),'moderationAccess/a'),{enabled:true}));
  await assertFails(getDoc(doc(client('other',true),`contentReports/${r.reportId}`)));
  await db.doc('moderationAccess/mod').update({enabled:false});
  await denied(act(r.reportId,'hide'));
  await assertFails(getDoc(doc(client('mod',true),`contentReports/${r.reportId}`)));
});
check('posts really become unreadable and immutable audit actions are idempotent and revision-guarded',async()=>{
  await seed();const r=await report();
  await act(r.reportId,'hide');await act(r.reportId,'hide');
  await assertFails(getDoc(doc(client('a'),'communityPosts/post')));
  assert.equal((await db.collection(`contentReports/${r.reportId}/actions`).get()).size,1);
  await denied(act(r.reportId,'remove',0));
  await assertFails(setDoc(doc(client('mod',true),`contentReports/${r.reportId}/actions/forged`),{action:'remove'}));
  await act(r.reportId,'restore',1);await assertSucceeds(getDoc(doc(client('a'),'communityPosts/post')));
  await act(r.reportId,'remove',2);await denied(act(r.reportId,'restore',3));
});
check('message and comment originals are private; restoring a hidden message restores its original content',async()=>{
  await seed();
  for(const [type,id,parent,p] of [['message','message','chat','chats/chat/messages/message'],['comment','comment','post','communityPosts/post/comments/comment']]){
    const r=await report(type,id,parent);await act(r.reportId,'hide');
    const visible=(await getDoc(doc(client('a'),p))).data();assert.ok(!visible.text.includes('Şikâyete konu'));
    assert.ok(!JSON.stringify(visible).includes('Şikâyete konu'));
    await act(r.reportId,'restore',1);assert.ok((await db.doc(p).get()).data().text.includes('Şikâyete konu'));
  }
  await assertFails(getDocs(collection(client('a'),'moderationOriginals')));
});
check('legacy portfolio reports use the same queue and hidden work loses its portfolio contribution once',async()=>{
  await seed();
  const countKey=Buffer.from(JSON.stringify(['skill'])).toString('base64url');
  await db.doc('users/b').update({portfolioSkillCounts:{[countKey]:1},portfolioTrust:2,trustScore:2});
  await db.doc('skillVerifications/work').update({files:[{path:'portfolioMedia/b/work/image.png'}]});
  const legacyId=Buffer.from(JSON.stringify(['a','work'])).toString('base64url');
  await db.doc(`contentReports/${legacyId}`).set({reporterId:'a',ownerId:'b',entryId:'work',reason:'Eski uygulamadan gelen şikâyet.',status:'open',createdAt:require('firebase-admin/firestore').FieldValue.serverTimestamp()});
  const repeated=await api.reportPortfolioEntry.run(request('a',{entryId:'work',reason:'Eski kayıt yeniden şikâyet ediliyor.'}));
  assert.equal(repeated.reportId,legacyId);assert.equal((await db.collection('contentReports').get()).size,1);
  const detail=await api.getModerationReport.run(request('mod',{reportId:legacyId},true));
  assert.equal(detail.report.targetType,'portfolio');assert.ok(detail.report.evidence.description);
  await act(legacyId,'hide');assert.equal((await db.doc('users/b').get()).data().portfolioTrust,0);
  await act(legacyId,'restore',1);assert.equal((await db.doc('users/b').get()).data().portfolioTrust,2);
  await act(legacyId,'hide',2);await api.deletePortfolioEntry.run(request('b',{entryId:'work'}));
  assert.equal((await db.doc('users/b').get()).data().portfolioTrust,0);
});
check('media tokens are revoked on hide, renewed on restore and stale hide jobs follow current visibility',async()=>{
  await seed();const media='communityMedia/b/post/image.png';
  await bucket.file(media).save(Buffer.from('image'),{metadata:{contentType:'image/png',metadata:{firebaseStorageDownloadTokens:'old-token'}}});
  await db.doc('communityPosts/post').update({media:{path:media,contentType:'image/png'}});
  const oldUrl=`http://${process.env.FIREBASE_STORAGE_EMULATOR_HOST}/v0/b/demo-coetus.appspot.com/o/${encodeURIComponent(media)}?alt=media&token=old-token`;
  assert.equal((await fetch(oldUrl)).status,200);
  const r=await report();await act(r.reportId,'hide');
  assert.ok([403,404].includes((await fetch(oldUrl)).status));
  assert.equal((await bucket.file(media).exists())[0],false);
  assert.equal((await bucket.getFiles({prefix:'moderationQuarantine/b/'}))[0].length,1);
  const review=await api.getModerationReport.run(request('mod',{reportId:r.reportId},true));
  const privatePath=review.report.reviewMediaPaths[0];assert.ok(privatePath.startsWith('moderationQuarantine/'));
  const {ref,getBytes}=require('firebase/storage');
  await assertFails(getBytes(ref(eligibleContext('b').storage('gs://demo-coetus.appspot.com'),privatePath)));
  await assertSucceeds(getBytes(ref(eligibleContext('mod',{contentModerator:true}).storage('gs://demo-coetus.appspot.com'),privatePath)));
  await act(r.reportId,'restore',1);
  assert.ok((await bucket.file(media).getMetadata())[0].metadata.firebaseStorageDownloadTokens);
  assert.notEqual((await bucket.file(media).getMetadata())[0].metadata.firebaseStorageDownloadTokens,'old-token');
  assert.equal((await fetch(oldUrl)).status,403);
  const restoredToken=(await bucket.file(media).getMetadata())[0].metadata.firebaseStorageDownloadTokens;
  const job=(await db.collection('moderationMediaJobs').get()).docs[0];await job.ref.update({status:'pending'});
  await api.revokeModeratedMedia.run({params:{jobId:job.id}});
  assert.equal((await bucket.file(media).getMetadata())[0].metadata.firebaseStorageDownloadTokens,restoredToken);
});
check('deleting an account cannot recreate quarantined media through a delayed moderation job',async()=>{
  await seed();const media='communityMedia/b/post/deleting.png';
  await bucket.file(media).save(Buffer.from('image'),{metadata:{contentType:'image/png'}});
  await db.doc('communityPosts/post').update({media:{path:media,contentType:'image/png'}});
  const r=await report();await act(r.reportId,'hide');await act(r.reportId,'restore',1);
  await db.doc('accountDeletions/b').set({status:'processing'});
  const jobs=(await db.collection('moderationMediaJobs').get()).docs;
  for(const job of jobs){await job.ref.update({status:'pending'});await api.revokeModeratedMedia.run({params:{jobId:job.id}});}
  assert.equal((await bucket.file(media).exists())[0],false);
  assert.equal((await bucket.getFiles({prefix:'moderationQuarantine/b/'}))[0].length,0);
});
check('author deletion also removes the private quarantined copy and prevents moderator restoration',async()=>{
  await seed();const media='communityMedia/b/post/author.png';
  await bucket.file(media).save(Buffer.from('image'),{metadata:{contentType:'image/png'}});
  await db.doc('communityPosts/post').update({media:{path:media,contentType:'image/png'}});
  const r=await report();await act(r.reportId,'hide');
  await api.deleteCommunityPost.run(request('b',{postId:'post'}));
  assert.equal((await bucket.getFiles({prefix:'moderationQuarantine/b/'}))[0].length,0);
  await denied(act(r.reportId,'restore',1));
});
