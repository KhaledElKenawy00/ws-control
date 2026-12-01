import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'activation_controller.dart';
import '../../../core/auth_state.dart';
import '../../../core/providers.dart';
import '../../super_admin/data/admin_auth_repository.dart';

class ActivationScreen extends ConsumerStatefulWidget {
  const ActivationScreen({super.key});
  @override
  ConsumerState<ActivationScreen> createState() => _ActivationScreenState();
}

class _ActivationScreenState extends ConsumerState<ActivationScreen> {
  final _ctrl = TextEditingController();
  bool _loading = false;
  String? _error;

  Future<void> _submit() async {
    final value = _ctrl.text.trim();
    if (value.isEmpty) return;
    setState(() { _loading = true; _error = null; });
    final storage = ref.read(secureStorageProvider);
    final api = ref.read(apiClientProvider);
    // Try super admin first
    try {
      final adminRepo = AdminAuthRepository(api, storage);
      await adminRepo.login(value);
      final t = await storage.readToken();
      final r = await storage.readRole();
      ref.read(authControllerProvider.notifier).set(t!, r!);
      setState(() { _loading = false; });
      return;
    } catch (_) {
      // fall through to customer activation
    }
    try {
      final actRepo = ref.read(activationRepositoryProvider);
      await actRepo.activate(value);
      final t = await storage.readToken();
      final r = await storage.readRole();
      ref.read(authControllerProvider.notifier).set(t!, r!);
      setState(() { _loading = false; });
    } catch (e) {
      setState(() { _loading = false; _error = e.toString(); });
    }
  }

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
                  const Text('WhatsApp Manager', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  const Text('Enter activation code or admin key'),
                  const SizedBox(height: 24),
                  TextField(
                    controller: _ctrl,
                    decoration: const InputDecoration(labelText: 'Code / Admin Key', border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 12),
                  if (_error != null)
                    Text(_error!, style: const TextStyle(color: Colors.red)),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: _loading ? null : _submit,
                    child: _loading ? const CircularProgressIndicator() : const Text('Continue'),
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
