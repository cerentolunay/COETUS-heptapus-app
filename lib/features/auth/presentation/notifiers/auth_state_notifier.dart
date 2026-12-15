import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import '../../domain/age_policy.dart';

/// Auth state changes'i dinleyen ve GoRouter'ı refresh etmesi için
/// ValueNotifier'a event gönderen notifier
class AuthStateNotifier extends ChangeNotifier {
  final FirebaseAuth _firebaseAuth;
  StreamSubscription<User?>? _subscription;
  bool _ageEligible = false;
  bool get isAgeEligible =>
      _checkedUid == _firebaseAuth.currentUser?.uid && _ageEligible;
  int _generation = 0;
  String? _checkedUid;

  AuthStateNotifier({FirebaseAuth? firebaseAuth})
    : _firebaseAuth = firebaseAuth ?? FirebaseAuth.instance {
    // Auth state changes'i dinle ve bu notifier'ı update et
    _subscription = _firebaseAuth.idTokenChanges().listen(
      _checkAge,
      onError: (_) {
        _ageEligible = false;
        notifyListeners();
      },
    );
  }

  Future<void> _checkAge(User? user) async {
    final generation = ++_generation;
    if (_checkedUid != user?.uid) {
      _checkedUid = user?.uid;
      _ageEligible = false;
      notifyListeners();
    }
    try {
      final token = await user?.getIdTokenResult().timeout(
        const Duration(seconds: 15),
      );
      if (generation != _generation) return;
      _ageEligible = token?.claims?['coetusAgePolicy'] == AgePolicy.version;
    } catch (_) {
      if (generation != _generation) return;
      _ageEligible = false;
    }
    notifyListeners();
  }

  /// Mevcut auth durumu
  bool get isSignedIn => _firebaseAuth.currentUser != null;

  /// Mevcut kullanıcı
  User? get currentUser => _firebaseAuth.currentUser;

  @override
  void dispose() {
    _generation++;
    _subscription?.cancel();
    super.dispose();
  }
}
