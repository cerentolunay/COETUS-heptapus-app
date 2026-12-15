import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../../domain/age_policy.dart';

class AgeGateService {
  AgeGateService({FirebaseAuth? auth, FirebaseFunctions? functions})
    : _auth = auth ?? FirebaseAuth.instance,
      _functions =
          functions ?? FirebaseFunctions.instanceFor(region: 'europe-west1');

  final FirebaseAuth _auth;
  final FirebaseFunctions _functions;

  Future<bool> isEligible() async {
    final user = _auth.currentUser;
    if (user == null) return false;
    final token = await user.getIdTokenResult().timeout(
      const Duration(seconds: 15),
    );
    return token.claims?['coetusAgePolicy'] == AgePolicy.version;
  }

  Future<void> confirm(DateTime birthDate) async {
    final error = AgePolicy.error(birthDate);
    if (error != null) throw StateError(error);
    final user = _auth.currentUser;
    if (user == null) throw StateError('Önce giriş yapmalısın.');
    if (await isEligible()) return;
    await _functions.httpsCallable('confirmAgeEligibility').call({
      'year': birthDate.year,
      'month': birthDate.month,
      'day': birthDate.day,
    });
    if (_auth.currentUser?.uid != user.uid) {
      throw StateError('Oturum değişti. Yeniden giriş yap.');
    }
    final token = await user
        .getIdTokenResult(true)
        .timeout(const Duration(seconds: 15));
    if (token.claims?['coetusAgePolicy'] != AgePolicy.version) {
      throw StateError('Yaş kontrolü tamamlanamadı. Yeniden dene.');
    }
  }
}

String ageGateError(Object error) {
  if (error is StateError) return error.message.toString();
  if (error is FirebaseFunctionsException) {
    return switch (error.code) {
      'unavailable' || 'deadline-exceeded' =>
        'Bağlantı kurulamadı. İnternetini kontrol edip yeniden dene.',
      'not-found' || 'unimplemented' =>
        'Yaş kontrolü hizmeti henüz kullanılamıyor. Lütfen daha sonra tekrar dene.',
      'invalid-argument' ||
      'failed-precondition' => error.message ?? 'Doğum tarihini kontrol et.',
      _ => 'Yaş kontrolü tamamlanamadı. Yeniden dene.',
    };
  }
  return 'Yaş kontrolü tamamlanamadı. Bağlantını kontrol edip yeniden dene.';
}
