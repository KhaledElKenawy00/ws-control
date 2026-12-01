import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers.dart';
import '../../../core/auth_state.dart';
import '../../../shared/models/slot_model.dart';
import '../../../shared/models/license_model.dart';
import '../../../shared/models/customer_model.dart';
import '../../whatsapp_browser/presentation/whatsapp_browser_view.dart';

class CustomerDashboard extends ConsumerStatefulWidget {
  const CustomerDashboard({super.key});
  @override
  ConsumerState<CustomerDashboard> createState() => _CustomerDashboardState();
}

class _CustomerDashboardState extends ConsumerState<CustomerDashboard> {
  CustomerModel? _customer;
  LicenseModel? _license;
  List<SlotModel> _slots = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final api = ref.read(apiClientProvider).dio;
      final c = await api.get('/customer/profile');
      final l = await api.get('/customer/license');
      final s = await api.get('/customer/whatsapp-slots');
      setState(() {
        _customer = CustomerModel.fromJson(c.data as Map<String, dynamic>);
        _license = LicenseModel.fromJson(l.data as Map<String, dynamic>);
        _slots = (s.data as List).map((e) => SlotModel.fromJson(e as Map<String, dynamic>)).toList();
        _loading = false;
      });
    } catch (e) {
      setState(() { _error = e.toString(); _loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (_error != null) return Scaffold(body: Center(child: Text(_error!)));
    return Scaffold(
      appBar: AppBar(title: Text('Welcome ${_customer?.fullName ?? ''}'), actions: [IconButton(icon: const Icon(Icons.refresh), onPressed: _load), IconButton(icon: const Icon(Icons.logout), onPressed: () async { await ref.read(secureStorageProvider).clearToken(); ref.read(authControllerProvider.notifier).clear(); })]),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('License: ${_license?.status}  Expires: ${_license?.expiresAt}'),
            const SizedBox(height: 12),
            Expanded(
              child: GridView.builder(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, childAspectRatio: 2.5),
                itemCount: _slots.length,
                itemBuilder: (ctx, i) {
                  final slot = _slots[i];
                  return Card(
                    child: ListTile(
                      title: Text(slot.displayName),
                      subtitle: Text(slot.isEnabled ? 'Enabled' : 'Disabled'),
                      trailing: FilledButton(
                        onPressed: slot.isEnabled
                            ? () => Navigator.push(context, MaterialPageRoute(
                                  builder: (_) => SlotBrowserScreen(slot: slot)))
                            : null,
                        child: const Text('Open'),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class SlotBrowserScreen extends StatelessWidget {
  const SlotBrowserScreen({super.key, required this.slot});
  final SlotModel slot;
  @override
  Widget build(BuildContext context) {
    final profileDir = 'WhatsAppManager/profiles/${slot.browserProfileId}';
    return Scaffold(
      appBar: AppBar(title: Text(slot.displayName)),
      body: WhatsAppBrowserView(profileDir: profileDir),
    );
  }
}
