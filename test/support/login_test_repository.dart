import 'package:coetus/features/auth/domain/models/app_user.dart';
import 'package:coetus/features/auth/domain/repositories/auth_repository.dart';

/// Exercises the real login page without authenticating or changing an account.
class LoginTestRepository implements AuthRepository {
  LoginTestRepository(this.attempt);

  final Future<AppUser> Function() attempt;
  int emailAttempts = 0;
  int googleAttempts = 0;

  @override
  Future<AppUser> signIn({required String email, required String password}) {
    emailAttempts++;
    return attempt();
  }

  @override
  Future<AppUser> signInWithGoogle() {
    googleAttempts++;
    return attempt();
  }

  @override
  Stream<AppUser?> authStateChanges() => const Stream.empty();

  @override
  Future<AppUser?> getCurrentUser() async => null;

  @override
  Future<AppUser> signUp({
    required String fullName,
    required String email,
    required String password,
  }) => throw UnsupportedError('This test does not create accounts.');

  @override
  Future<void> signOut() =>
      throw UnsupportedError('This test does not change the current session.');
}
