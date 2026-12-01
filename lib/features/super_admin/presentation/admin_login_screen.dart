import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers.dart';
import '../../../core/auth_state.dart';
import '../data/admin_auth_repository.dart';

class AdminLoginScreen extends ConsumerStatefulWidget {
  const AdminLoginScreen({super.key});
  @override
  ConsumerState<AdminLoginScreen> createState() => _AdminLoginScreenState();
}

class _AdminLoginScreenState extends ConsumerState<AdminLoginScreen> {
  final _ctrl = TextEditingController();
  bool _loading = false;
  String? _error;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Super Admin Access', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 24),
                  TextField(
                    controller: _ctrl,
                    obscureText: true,
                    decoration: const InputDecoration(labelText: 'Master Admin Key', border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 12),
                  if (_error != null) Text(_error!, style: const TextStyle(color: Colors.red)),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: _loading
                        ? null
                        : () async {
                            setState(() { _loading = true; _error = null; });
                            try {
                              final repo = AdminAuthRepository(ref.read(apiClientProvider), ref.read(secureStorageProvider));
                              await repo.login(_ctrl.text.trim());
                              final storage = ref.read(secureStorageProvider);
                              final t = await storage.readToken();
                              final r = await storage.readRole();
                              ref.read(authControllerProvider.notifier).set(t!, r!);
                            } catch (e) {
                              setState(() { _error = e.toString(); });
                            } finally {
                              setState(() { _loading = false; });
                            }
                          },
                    child: _loading ? const CircularProgressIndicator() : const Text('Enter'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
