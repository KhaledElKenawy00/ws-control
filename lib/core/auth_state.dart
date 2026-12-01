import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'storage/secure_storage.dart';
import 'providers.dart';

class AuthState {
  AuthState({this.token, this.role});
  final String? token;
  final String? role;
  bool get isAuthenticated => token != null;
  bool get isAdmin => role == 'super_admin';
  bool get isCustomer => role == 'customer';
}

class AuthController extends Notifier<AuthState> {
  @override
  AuthState build() {
    _load();
    return AuthState();
  }
  SecureStorage get _storage => ref.read(secureStorageProvider);
  Future<void> _load() async {
    final t = await _storage.readToken();
    final r = await _storage.readRole();
    state = AuthState(token: t, role: r);
  }
  void set(String token, String role) => state = AuthState(token: token, role: role);
  Future<void> clear() async {
    await _storage.clearToken();
    state = AuthState();
  }
}

final authControllerProvider = NotifierProvider<AuthController, AuthState>(AuthController.new);
