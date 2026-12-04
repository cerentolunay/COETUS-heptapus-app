'use strict';
// Run manually with trusted ADC credentials. No credentials belong in this repo.
const {initializeApp,applicationDefault}=require('firebase-admin/app');
const {getAuth}=require('firebase-admin/auth');
const {getFirestore,FieldValue}=require('firebase-admin/firestore');
const uid=process.argv[2],enabled=process.argv[3];
if(!uid || !['grant','revoke'].includes(enabled)){
  console.error('Usage: node set_content_moderator.js <firebase-user-uid> <grant|revoke>');process.exit(1);
}
initializeApp({credential:applicationDefault(),projectId:'coetus-bc9c6'});
(async()=>{
  const user=await getAuth().getUser(uid),claims={...user.customClaims};
  await getFirestore().doc(`moderationAccess/${uid}`).set({enabled:enabled==='grant',updatedAt:FieldValue.serverTimestamp()});
  if(enabled==='grant')claims.contentModerator=true;else delete claims.contentModerator;
  await getAuth().setCustomUserClaims(uid,claims);
  if(enabled==='revoke')await getAuth().revokeRefreshTokens(uid);
  console.log('Content moderation claim updated. Refresh the sign-in session.');
})().catch(e=>{console.error(e.message);process.exitCode=1;});
