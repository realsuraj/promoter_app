import '../repositories/auth_repository.dart';

class RestoreSession {
  const RestoreSession(this.repository);
  final AuthRepository repository;
  Future<bool> call() => repository.restoreSession();
}

class SignIn {
  const SignIn(this.repository);
  final AuthRepository repository;
  Future<void> call(String login, String password) =>
      repository.signIn(login, password);
}

class SignInWithAccessFile {
  const SignInWithAccessFile(this.repository);
  final AuthRepository repository;
  Future<void> call(List<int> bytes, String password) =>
      repository.signInWithAccessFile(bytes, password);
}

class ChangePassword {
  const ChangePassword(this.repository);
  final AuthRepository repository;
  Future<void> call(String currentPassword, String newPassword) =>
      repository.changePassword(currentPassword, newPassword);
}

class SignOut {
  const SignOut(this.repository);
  final AuthRepository repository;
  Future<void> call() => repository.signOut();
}
