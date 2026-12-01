import 'package:dio/dio.dart';
import '../storage/secure_storage.dart';
import '../constants/app_constants.dart';

class ApiClient {
  ApiClient(this._storage) {
    dio = Dio(BaseOptions(baseUrl: AppConstants.apiBaseUrl, connectTimeout: const Duration(seconds: 15), receiveTimeout: const Duration(seconds: 30)));
    dio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) async {
        options.headers['apikey'] = AppConstants.supabaseAnonKey;
        final token = await _storage.readToken();
        if (token != null) {
          options.headers['Authorization'] = 'Bearer $token';
        }
        handler.next(options);
      },
    ));
  }
  final SecureStorage _storage;
  late final Dio dio;
}
