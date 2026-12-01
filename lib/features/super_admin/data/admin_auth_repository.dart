import '../../../core/network/api_client.dart';
import '../../../core/storage/secure_storage.dart';

class AdminAuthRepository {
  AdminAuthRepository(this._api, this._storage);
  final ApiClient _api;
  final SecureStorage _storage;

  Future<void> login(String masterKey) async {
    final res = await _api.dio.post('/admin/auth/login', data: {'master_key': masterKey});
    final data = res.data as Map<String, dynamic>;
    await _storage.saveToken(data['access_token'] as String);
    await _storage.saveRole('super_admin');
  }

  Future<void> logout() async => _storage.clearToken();
}
