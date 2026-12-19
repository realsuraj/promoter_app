import 'package:flutter_bloc/flutter_bloc.dart';

import '../../domain/repositories/auth_repository.dart';
import '../../domain/usecases/auth_use_cases.dart';

enum AuthStatus { initial, loading, authenticated, unauthenticated, failure }

class AuthState {
  const AuthState({
    this.status = AuthStatus.initial,
    this.error,
    this.requiresPasswordChange = false,
  });
  final AuthStatus status;
  final Object? error;
  final bool requiresPasswordChange;
  bool get isLoading => status == AuthStatus.loading;
  bool get isAuthenticated => status == AuthStatus.authenticated;
}

class AuthCubit extends Cubit<AuthState> {
  AuthCubit(AuthRepository repository)
    : _repository = repository,
      _restore = RestoreSession(repository),
      _signIn = SignIn(repository),
      _fileSignIn = SignInWithAccessFile(repository),
      _changePassword = ChangePassword(repository),
      _signOut = SignOut(repository),
      super(const AuthState());

  final AuthRepository _repository;
  final RestoreSession _restore;
  final SignIn _signIn;
  final SignInWithAccessFile _fileSignIn;
  final ChangePassword _changePassword;
  final SignOut _signOut;

  Future<void> restoreSession() async {
    emit(const AuthState(status: AuthStatus.loading));
    try {
      final authenticated = await _restore();
      emit(
        AuthState(
          status:
              authenticated
                  ? AuthStatus.authenticated
                  : AuthStatus.unauthenticated,
          requiresPasswordChange: _repository.requiresPasswordChange,
        ),
      );
    } catch (error) {
      emit(AuthState(status: AuthStatus.failure, error: error));
    }
  }

  Future<void> login(String login, String password, {String? role}) async {
    emit(const AuthState(status: AuthStatus.loading));
    try {
      await _signIn(login, password, role: role);
      emit(
        AuthState(
          status: AuthStatus.authenticated,
          requiresPasswordChange: _repository.requiresPasswordChange,
        ),
      );
    } catch (error) {
      emit(AuthState(status: AuthStatus.failure, error: error));
    }
  }

  Future<void> loginWithAccessFile(List<int> bytes, String password) async {
    emit(const AuthState(status: AuthStatus.loading));
    try {
      await _fileSignIn(bytes, password);
      emit(const AuthState(status: AuthStatus.authenticated));
    } catch (error) {
      emit(AuthState(status: AuthStatus.failure, error: error));
    }
  }

  Future<void> changePassword(
    String currentPassword,
    String newPassword,
  ) async {
    await _changePassword(currentPassword, newPassword);
    emit(const AuthState(status: AuthStatus.authenticated));
  }

  Future<void> logout() async {
    await _signOut();
    emit(const AuthState(status: AuthStatus.unauthenticated));
  }
}
