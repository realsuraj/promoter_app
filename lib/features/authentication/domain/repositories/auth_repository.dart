abstract interface class AuthRepository {
  Future<bool> restoreSession();
  Future<void> signIn(String login, String password, {String? role});
  Future<void> signInWithAccessFile(List<int> bytes, String password);
  Future<void> changePassword(String currentPassword, String newPassword);
  Future<void> signOut();
  bool get requiresPasswordChange;
}
