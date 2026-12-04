import 'package:coetus/core/text/skill_normalization.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_functions/cloud_functions.dart';

import 'package:coetus/features/auth/domain/models/app_user.dart';

import '../../domain/models/profile_data.dart';
import '../../domain/models/skill_model.dart';
import '../../domain/repositories/profile_repository.dart';

class FirebaseProfileRepository implements ProfileRepository {
  FirebaseProfileRepository({
    FirebaseAuth? firebaseAuth,
    FirebaseFirestore? firestore,
  }) : _firebaseAuth = firebaseAuth ?? FirebaseAuth.instance,
       _firestore = firestore ?? FirebaseFirestore.instance;

  final FirebaseAuth _firebaseAuth;
  final FirebaseFirestore _firestore;

  @override
  Future<ProfileData> loadProfile({GetOptions? options}) async {
    final firebaseUser = _firebaseAuth.currentUser;
    if (firebaseUser == null) {
      return const ProfileData(
        user: AppUser(id: '', name: '', email: '', bio: ''),
        teachSkills: [],
        learnSkills: [],
      );
    }

    final userDoc = _firestore.collection('users').doc(firebaseUser.uid);
    final snapshot = await userDoc.get(options);
    final data = snapshot.data() ?? <String, dynamic>{};

    final teachSkills = await _readSkills(
      userDoc.collection('teachSkills'),
      options,
    );
    final learnSkills = await _readSkills(
      userDoc.collection('learnSkills'),
      options,
    );

    final user = AppUser.fromMap({
      'id': firebaseUser.uid,
      'email': firebaseUser.email ?? '',
      'displayName':
          data['displayName'] ?? data['name'] ?? firebaseUser.displayName ?? '',
      'name': data['name'] ?? firebaseUser.displayName ?? '',
      'bio': data['bio'] ?? '',
      'location': data['location'] ?? '',
      'photoUrl': data['photoUrl'] ?? '',
      'username': data['username'] ?? '',
      'trustScore': data['trustScore'] ?? 0,
      'credits': data['credits'] ?? 0,
      'verified': data['verified'] ?? false,
      'profileCompleted': data['profileCompleted'],
    });

    return ProfileData(
      user: user,
      teachSkills: teachSkills,
      learnSkills: learnSkills,
      availabilitySlots: _readAvailabilitySlots(data),
    );
  }

  @override
  Future<List<ProfileData>> loadDiscoverableProfiles({int limit = 50}) async {
    final currentUserId = _firebaseAuth.currentUser?.uid;
    if (currentUserId == null) {
      return [];
    }

    final profiles = <ProfileData>[];
    String? cursor;
    var pages = 0;
    do {
      final result = await FirebaseFunctions.instanceFor(region: 'europe-west1')
          .httpsCallable('discoverProfiles')
          .call({'limit': limit.clamp(1, 50), 'cursor': ?cursor});
      final response = Map<String, dynamic>.from(result.data as Map);
      for (final item in response['profiles'] as List) {
        final data = Map<String, dynamic>.from(item as Map);
        profiles.add(
          ProfileData(
            user: AppUser.fromMap(data),
            teachSkills: (data['teachSkills'] as List)
                .map(
                  (s) =>
                      SkillModel.fromMap(Map<String, dynamic>.from(s as Map)),
                )
                .toList(),
            learnSkills: (data['learnSkills'] as List)
                .map(
                  (s) =>
                      SkillModel.fromMap(Map<String, dynamic>.from(s as Map)),
                )
                .toList(),
            availabilitySlots: _readAvailabilitySlots(data),
          ),
        );
      }
      cursor = response['nextCursor'] as String?;
    } while (cursor != null && profiles.length < limit && ++pages < 3);

    return profiles.take(limit).toList();
  }

  @override
  Future<ProfileData> updateProfile(AppUser user) async {
    final firebaseUser = _firebaseAuth.currentUser;
    if (firebaseUser == null) {
      return loadProfile();
    }

    final profileCompleted = user.name.trim().length >= 2;
    final updatedUser = user.copyWith(
      id: firebaseUser.uid,
      email: firebaseUser.email ?? user.email,
      profileCompleted: profileCompleted,
    );

    await _firestore.collection('users').doc(firebaseUser.uid).set({
      'displayName': updatedUser.name,
      'name': updatedUser.name,
      'bio': updatedUser.bio,
      'location': updatedUser.location,
      'photoUrl': updatedUser.photoUrl,
      'profileCompleted': profileCompleted,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    await firebaseUser.updateDisplayName(updatedUser.name);
    await firebaseUser.reload();

    return loadProfile();
  }

  @override
  Future<ProfileData> saveTeachSkill(SkillModel skill) async {
    final userId = _firebaseAuth.currentUser?.uid;
    if (userId == null) {
      return loadProfile();
    }

    final userDoc = _firestore.collection('users').doc(userId);
    final teachSkill = skill.copyWith(teachable: true);

    await userDoc
        .collection('teachSkills')
        .doc(teachSkill.id)
        .set(teachSkill.toMap(), SetOptions(merge: true));

    await _syncSkillSummary(userDoc);
    return loadProfile();
  }

  @override
  Future<ProfileData> deleteTeachSkill(String skillId) async {
    final userId = _firebaseAuth.currentUser?.uid;
    if (userId == null) {
      return loadProfile();
    }

    final userDoc = _firestore.collection('users').doc(userId);
    await userDoc.collection('teachSkills').doc(skillId).delete();
    await _syncSkillSummary(userDoc);
    return loadProfile();
  }

  @override
  Future<ProfileData> saveLearnSkill(SkillModel skill) async {
    final userId = _firebaseAuth.currentUser?.uid;
    if (userId == null) {
      return loadProfile();
    }

    final userDoc = _firestore.collection('users').doc(userId);
    final learnSkill = skill.copyWith(
      learnable: true,
      level: skill.level.clamp(1, 7),
    );

    await userDoc
        .collection('learnSkills')
        .doc(learnSkill.id)
        .set(learnSkill.toMap(), SetOptions(merge: true));

    await _syncSkillSummary(userDoc);
    return loadProfile();
  }

  @override
  Future<ProfileData> deleteLearnSkill(String skillId) async {
    final userId = _firebaseAuth.currentUser?.uid;
    if (userId == null) {
      return loadProfile();
    }

    final userDoc = _firestore.collection('users').doc(userId);
    await userDoc.collection('learnSkills').doc(skillId).delete();
    await _syncSkillSummary(userDoc);
    return loadProfile();
  }

  Future<List<SkillModel>> _readSkills(
    CollectionReference<Map<String, dynamic>> collection, [
    GetOptions? options,
  ]) async {
    final snapshot = await collection.get(options);
    return snapshot.docs.map((doc) {
      return SkillModel.fromMap({'id': doc.id, ...doc.data()});
    }).toList();
  }

  List<String> _readAvailabilitySlots(Map<String, dynamic> data) {
    final rawSlots = data['availabilitySlots'];
    if (rawSlots is! List) return [];

    return rawSlots.whereType<String>().toList();
  }

  Future<void> _syncSkillSummary(
    DocumentReference<Map<String, dynamic>> userDoc,
  ) async {
    final teachSkills = await _readSkills(userDoc.collection('teachSkills'));
    final learnSkills = await _readSkills(userDoc.collection('learnSkills'));

    await userDoc.set({
      'skills': teachSkills.map((skill) => skill.toMap()).toList(),
      'teachSkillNames': teachSkills
          .map((skill) => skillKey(skill.name))
          .where((name) => name.isNotEmpty)
          .toList(),
      'learnSkillNames': learnSkills
          .map((skill) => skillKey(skill.name))
          .where((name) => name.isNotEmpty)
          .toList(),
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }
}
