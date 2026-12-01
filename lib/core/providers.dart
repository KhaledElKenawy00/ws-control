import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'storage/secure_storage.dart';
import 'network/api_client.dart';

final secureStorageProvider = Provider<SecureStorage>((ref) => SecureStorage());
final apiClientProvider = Provider<ApiClient>((ref) => ApiClient(ref.read(secureStorageProvider)));
