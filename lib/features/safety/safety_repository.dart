import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:coetus/preview/preview_mode.dart';

class SafetyState {
  const SafetyState({
    this.blocked = const {},
    this.unavailable = const {},
    this.restricted = false,
  });
  final Set<String> blocked, unavailable;
  final bool restricted;
  bool canInteract(String other) => !restricted && !unavailable.contains(other);
  factory SafetyState.fromMap(Map<String, dynamic> data) => SafetyState(
    blocked: Set<String>.from(data['blockedUserIds'] as List? ?? []),
    unavailable: Set<String>.from(data['unavailableUserIds'] as List? ?? []),
    restricted: data['restricted'] == true,
  );
}

class ReportPage {
  const ReportPage(this.items, this.nextCursor);
  final List<Map<String, dynamic>> items;
  final Object? nextCursor;
}

class SafetyRepository {
  static final instance = SafetyRepository();
  static SafetyState previewState = const SafetyState();
  static final _changes = StreamController<SafetyState>.broadcast();
  static final previewReports = <Map<String, dynamic>>[];
  static final changed = StreamController<void>.broadcast();
  String get userId => PreviewMode.enabled
      ? PreviewMode.userId
      : Firebase.apps.isEmpty
      ? ''
      : FirebaseAuth.instance.currentUser?.uid ?? '';
  final _listeners = <MultiStreamController<SafetyState>>{};
  StreamSubscription<SafetyState>? _subscription;
  SafetyState? _latest;
  String? _listeningUser;
  int _epoch = 0;
  Future<Map<String, dynamic>> _call(
    String name,
    Map<String, dynamic> args,
  ) async {
    final result = await FirebaseFunctions.instanceFor(
      region: 'europe-west1',
    ).httpsCallable(name).call(args);
    return Map<String, dynamic>.from(result.data as Map);
  }

  Stream<SafetyState> watchState() => Stream.multi((listener) {
    if (_listeningUser != userId) {
      _subscription?.cancel();
      _subscription = null;
      _latest = null;
      _epoch++;
      for (final old in _listeners.toList()) {
        old.close();
      }
      _listeners.clear();
      _listeningUser = userId;
    }
    _listeners.add(listener);
    if (_latest != null) listener.add(_latest!);
    final epoch = _epoch;
    _subscription ??= _source().listen(
      (state) {
        if (epoch != _epoch) return;
        _latest = state;
        for (final c in _listeners.toList()) {
          c.add(state);
        }
      },
      onError: (Object error, StackTrace stack) {
        if (epoch != _epoch) return;
        for (final c in _listeners.toList()) {
          c.addError(error, stack);
        }
      },
    );
    listener.onCancel = () {
      _listeners.remove(listener);
      if (_listeners.isEmpty) {
        _subscription?.cancel();
        _subscription = null;
        _latest = null;
        _epoch++;
      }
    };
  }, isBroadcast: true);
  Stream<SafetyState> _source() async* {
    if (PreviewMode.enabled) {
      yield previewState;
      yield* _changes.stream;
      return;
    }
    final uid = userId;
    if (uid.isEmpty) throw StateError('Önce giriş yapmalısın.');
    yield* FirebaseFirestore.instance
        .doc('userSafety/$uid')
        .snapshots()
        .asyncMap(
          (_) async => SafetyState.fromMap(await _call('getSafetyState', {})),
        );
  }

  Future<void> setBlocked(String target, bool blocked) async {
    if (PreviewMode.enabled) {
      final ids = {...previewState.blocked};
      blocked ? ids.add(target) : ids.remove(target);
      previewState = SafetyState(
        blocked: ids,
        unavailable: ids,
        restricted: previewState.restricted,
      );
      _changes.add(previewState);
    } else {
      await _call('setUserBlock', {'userId': target, 'blocked': blocked});
    }
    changed.add(null);
  }

  Future<List<Map<String, dynamic>>> blockedUsers() async {
    if (PreviewMode.enabled) {
      return [
        for (final id in previewState.blocked) {'id': id, 'name': 'Ece'},
      ];
    }
    return ((await _call('listBlockedUsers', {}))['users'] as List)
        .map((d) => Map<String, dynamic>.from(d as Map))
        .toList();
  }

  Future<bool> isModerator() async {
    if (PreviewMode.enabled) return true;
    if (Firebase.apps.isEmpty) return false;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null ||
        (await user.getIdTokenResult()).claims?['contentModerator'] != true) {
      return false;
    }
    return (await FirebaseFirestore.instance
                .doc('moderationAccess/${user.uid}')
                .get())
            .data()?['enabled'] ==
        true;
  }

  Future<String> report({
    required String type,
    required String targetId,
    String? parentId,
    required String reasonCode,
    required String reason,
  }) async {
    if (reason.trim().length < 10 || reason.trim().length > 500) {
      throw StateError('Şikâyetini 10–500 karakterle açıkla.');
    }
    if (PreviewMode.enabled) {
      final id = 'preview-$type-$targetId';
      if (!previewReports.any((r) => r['id'] == id)) {
        previewReports.add({
          'id': id,
          'targetType': type,
          'targetId': targetId,
          'reasonCode': reasonCode,
          'reason': reason,
          'status': 'open',
          'revision': 0,
          'ownerId': 'preview-partner',
          'evidence': {'text': 'Örnek içerik'},
        });
      }
      return id;
    }
    return (await _call('reportContent', {
          'targetType': type,
          'targetId': targetId,
          'parentId': ?parentId,
          'reasonCode': reasonCode,
          'reason': reason,
        }))['reportId']
        as String;
  }

  Future<ReportPage> reports(String status, {Object? cursor}) async {
    if (PreviewMode.enabled) {
      return ReportPage(
        previewReports
            .where((r) => r['status'] == status)
            .map(Map<String, dynamic>.of)
            .toList(),
        null,
      );
    }
    var query = FirebaseFirestore.instance
        .collection('contentReports')
        .where('status', isEqualTo: status)
        .orderBy('createdAt', descending: true)
        .limit(30);
    if (cursor != null) {
      query = query.startAfterDocument(
        cursor as DocumentSnapshot<Map<String, dynamic>>,
      );
    }
    final result = await query.get();
    return ReportPage(
      result.docs.map((d) => {'id': d.id, ...d.data()}).toList(),
      result.docs.length == 30 ? result.docs.last : null,
    );
  }

  Future<Map<String, dynamic>> reportDetails(
    Map<String, dynamic> report,
  ) async {
    if (PreviewMode.enabled) return report;
    return Map<String, dynamic>.from(
      (await _call('getModerationReport', {'reportId': report['id']}))['report']
          as Map,
    );
  }

  Future<void> moderate(
    Map<String, dynamic> report,
    String action,
    String reason,
    String requestId,
  ) async {
    if (PreviewMode.enabled) {
      final actual = previewReports.firstWhere((r) => r['id'] == report['id']);
      if (actual['revision'] != report['revision']) {
        throw StateError('Şikâyet güncellendi. Yenile.');
      }
      actual['revision'] = (actual['revision'] as int) + 1;
      actual['status'] = action == 'review' ? 'reviewing' : 'resolved';
      return;
    }
    await _call('moderateReport', {
      'reportId': report['id'],
      'expectedRevision': report['revision'] ?? 0,
      'action': action,
      'reason': reason,
      'requestId': requestId,
    });
  }

  Future<List<Map<String, dynamic>>> history(String reportId) async {
    if (PreviewMode.enabled) return [];
    final snapshot = await FirebaseFirestore.instance
        .collection('contentReports')
        .doc(reportId)
        .collection('actions')
        .orderBy('createdAt', descending: true)
        .limit(100)
        .get();
    return snapshot.docs.map((d) => d.data()).toList();
  }
}

String safetyError(Object error) {
  if (error is FirebaseException) {
    if (error.code == 'permission-denied') {
      return 'Bu işlem için erişimin yok veya kullanıcıyla yeni etkileşim başlatılamıyor.';
    }
    if (error.code == 'unauthenticated') return 'Önce giriş yapmalısın.';
    if ([
      'internal',
      'unavailable',
      'deadline-exceeded',
      'aborted',
    ].contains(error.code)) {
      return 'İşlem tamamlanamadı. Biraz sonra tekrar dene.';
    }
  }
  return error is FirebaseFunctionsException
      ? error.message ?? 'İşlem tamamlanamadı.'
      : error is StateError
      ? error.message
      : 'İşlem tamamlanamadı. Bağlantını kontrol edip tekrar dene.';
}
