import '../../../core/network/api_client.dart';
import '../../../core/utils/device_fingerprint.dart';
import '../../../core/storage/secure_storage.dart';

class ActivationRepository {
  ActivationRepository(this._api, this._storage);
  final ApiClient _api;
  final SecureStorage _storage;

  Future<Map<String, dynamic>> activate(String code) async {
    final fp = await DeviceFingerprint.generate();
    final res = await _api.dio.post('/licenses/activate', data: {
      'activation_code': code,
      'device_fingerprint': fp,
      'device_name': 'This PC',
      'operating_system': 'Windows',
    });
    final data = res.data as Map<String, dynamic>;
    await _storage.saveToken(data['access_token'] as String);
    await _storage.saveRole('customer');
    await _storage.saveLicenseId((data['license'] as Map)['id'] as String);
    return data;
  }

  Future<void> logout() async {
    await _storage.clearToken();
  }
}
