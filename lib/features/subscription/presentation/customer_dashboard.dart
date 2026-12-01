import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers.dart';
import '../../../core/auth_state.dart';
import '../../../shared/models/slot_model.dart';
import '../../../shared/models/license_model.dart';
import '../../../shared/models/customer_model.dart';
import '../../whatsapp_browser/presentation/whatsapp_browser_view.dart';
import '../../whatsapp_browser/presentation/qr_connect_screen.dart';
import '../../../core/utils/window_tiler.dart';

/// What the customer sees for each WhatsApp number he is licensed for.
class SlotView {
  SlotView({required this.number, required this.name, required this.enabled, required this.profileId});
  final int number;
  final String name;
  final bool enabled;
  final String profileId;
}

class CustomerDashboard extends ConsumerStatefulWidget {
  const CustomerDashboard({super.key});
  @override
  ConsumerState<CustomerDashboard> createState() => _CustomerDashboardState();
}

class _CustomerDashboardState extends ConsumerState<CustomerDashboard> {
  CustomerModel? _customer;
  LicenseModel? _license;
  List<SlotModel> _serverSlots = [];
  bool _loading = true;
  String? _error;

  static const _blocked = {'suspended', 'expired', 'revoked', 'cancelled', 'canceled', 'inactive'};

  @override
  void initState() {
    super.initState();
    _load();
  }

  List<dynamic> _asList(dynamic d) {
    if (d is List) return d;
    if (d is Map && d['data'] is List) return d['data'] as List;
    return const [];
  }

  Future<void> _load() async {
    if (mounted) setState(() { _loading = true; _error = null; });
    try {
      final api = ref.read(apiClientProvider).dio;
      final c = await api.get('/customer/profile');
      final l = await api.get('/customer/license');
      final s = await api.get('/customer/whatsapp-slots');
      if (!mounted) return;
      setState(() {
        _customer = CustomerModel.fromJson(c.data as Map<String, dynamic>);
        _license = LicenseModel.fromJson(l.data as Map<String, dynamic>);
        _serverSlots = _asList(s.data).map((e) => SlotModel.fromJson(e as Map<String, dynamic>)).toList();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      if (e.toString().contains('401')) {
        await ref.read(authControllerProvider.notifier).clear();
        return;
      }
      setState(() { _error = e.toString(); _loading = false; });
    }
  }

  bool get _licenseUsable {
    final l = _license;
    if (l == null) return false;
    if (_blocked.contains(l.status.toLowerCase())) return false;
    return l.expiresAt.isAfter(DateTime.now());
  }

  /// Exactly `max_whatsapp_slots` entries: the number the admin set is the
  /// number the customer gets, even if the slot rows were never created.
  List<SlotView> get _slots {
    final max = (_license?.maxWhatsappSlots ?? 0).clamp(0, 50).toInt();
    final out = <SlotView>[];
    for (var i = 1; i <= max; i++) {
      SlotModel? s;
      for (final x in _serverSlots) {
        if (x.slotNumber == i) { s = x; break; }
      }
      out.add(SlotView(
        number: i,
        name: (s?.displayName.trim().isNotEmpty ?? false) ? s!.displayName : 'WhatsApp $i',
        enabled: s?.isEnabled ?? true,
        profileId: s?.browserProfileId ?? 'lic_${_license!.id}_slot_$i',
      ));
    }
    return out;
  }

  void _open(List<SlotView> slots, int index) {
    Navigator.push(context, MaterialPageRoute(
      builder: (_) => SlotsWorkspace(slots: slots, initialIndex: index),
    ));
  }

  void _connectAll(List<SlotView> slots) {
    Navigator.push(context, MaterialPageRoute(
      builder: (_) => QrConnectScreen(slots: slots),
    ));
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (_error != null) {
      return Scaffold(
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(_error!), const SizedBox(height: 12),
            FilledButton(onPressed: _load, child: const Text('Retry')),
          ]),
        ),
      );
    }
    final slots = _slots;
    final usable = _licenseUsable;
    return Scaffold(
      appBar: AppBar(
        title: Text('Welcome ${_customer?.fullName ?? ''}'),
        actions: [
          IconButton(icon: const Icon(Icons.refresh), onPressed: _load),
          IconButton(icon: const Icon(Icons.logout), onPressed: () => ref.read(authControllerProvider.notifier).clear()),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('License: ${_license?.status}   Expires: ${_license?.expiresAt.toLocal().toString().split(' ').first}   '
                'WhatsApp numbers: ${slots.length}'),
            if (!usable)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('License is not active or has expired.', style: TextStyle(color: Colors.red)),
              ),
            const SizedBox(height: 16),
            if (usable && slots.any((s) => s.enabled))
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: FilledButton.icon(
                  onPressed: () => _connectAll(slots),
                  icon: const Icon(Icons.qr_code_2),
                  label: const Text('Connect all numbers (one QR grid)'),
                ),
              ),
            Expanded(
              child: SingleChildScrollView(
                child: Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    for (var i = 0; i < slots.length; i++)
                      SizedBox(
                        width: 300,
                        child: Card(
                          child: ListTile(
                            leading: CircleAvatar(child: Text('${slots[i].number}')),
                            title: Text(slots[i].name),
                            subtitle: Text(!usable ? 'License inactive' : (slots[i].enabled ? 'Enabled' : 'Disabled by admin')),
                            trailing: FilledButton(
                              onPressed: (usable && slots[i].enabled) ? () => _open(slots, i) : null,
                              child: const Text('Open'),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// All numbers in one window. A slot's WebView is created the first time it is
/// selected and then kept alive, so every number stays connected while the
/// customer switches between them.
class SlotsWorkspace extends StatefulWidget {
  const SlotsWorkspace({super.key, required this.slots, this.initialIndex = 0});
  final List<SlotView> slots;
  final int initialIndex;
  @override
  State<SlotsWorkspace> createState() => _SlotsWorkspaceState();
}

class _SlotsWorkspaceState extends State<SlotsWorkspace> {
  late int _index = widget.initialIndex;
  late final Set<int> _opened = {widget.initialIndex};
  late final List<GlobalKey<WhatsAppBrowserViewState>> _keys =
      List.generate(widget.slots.length, (_) => GlobalKey<WhatsAppBrowserViewState>());

  Future<void> _reset() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Reset this WhatsApp session?'),
        content: const Text('The number will be logged out of this app and a new QR code will be shown.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Reset')),
        ],
      ),
    );
    if (ok == true) await _keys[_index].currentState?.resetSession();
  }

  bool _tiling = false;

  /// Opens every enabled number's browser window (if not already open) and
  /// arranges them side by side on screen - each stays its own OS process
  /// and profile, just positioned together instead of scattered.
  Future<void> _openAllTiled() async {
    final enabledIdx = [for (var i = 0; i < widget.slots.length; i++) if (widget.slots[i].enabled) i];
    if (enabledIdx.isEmpty || _tiling) return;
    setState(() { _tiling = true; _opened.addAll(enabledIdx); });

    // Let the newly-added slots actually build/mount before polling them.
    await Future<void>.delayed(const Duration(milliseconds: 100));

    final pids = <int>[];
    final pending = enabledIdx.toSet();
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    while (pending.isNotEmpty && DateTime.now().isBefore(deadline)) {
      for (final i in pending.toList()) {
        final p = _keys[i].currentState?.pid;
        if (p != null) {
          pids.add(p);
          pending.remove(i);
        }
      }
      if (pending.isNotEmpty) await Future<void>.delayed(const Duration(milliseconds: 300));
    }

    await tileWindowsByPid(pids);
    if (mounted) setState(() => _tiling = false);
  }

  @override
  Widget build(BuildContext context) {
    final slots = widget.slots;
    final enabledIdx = [for (var i = 0; i < slots.length; i++) if (slots[i].enabled) i];
    final body = IndexedStack(
      index: _index,
      children: [
        for (var i = 0; i < slots.length; i++)
          (_opened.contains(i) && slots[i].enabled)
              ? WhatsAppBrowserView(
                  key: _keys[i],
                  profileDir: 'WhatsAppManager/profiles/${slots[i].profileId}',
                )
              : const SizedBox.shrink(),
      ],
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(slots[_index].name),
        actions: [
          if (enabledIdx.length > 1)
            IconButton(
              tooltip: 'Open all numbers, tiled on screen',
              icon: _tiling ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.grid_view),
              onPressed: _tiling ? null : _openAllTiled,
            ),
          IconButton(tooltip: 'Reload', icon: const Icon(Icons.refresh), onPressed: () => _keys[_index].currentState?.reload()),
          IconButton(tooltip: 'Reset session (new QR)', icon: const Icon(Icons.qr_code_2), onPressed: _reset),
        ],
      ),
      body: Row(
        children: [
          if (enabledIdx.length > 1)
            NavigationRail(
              extended: true,
              minExtendedWidth: 170,
              selectedIndex: enabledIdx.contains(_index) ? enabledIdx.indexOf(_index) : 0,
              onDestinationSelected: (p) => setState(() {
                _index = enabledIdx[p];
                _opened.add(_index);
              }),
              destinations: [
                for (final i in enabledIdx)
                  NavigationRailDestination(
                    icon: const Icon(Icons.chat_outlined),
                    selectedIcon: const Icon(Icons.chat),
                    label: Text(slots[i].name),
                  ),
              ],
            ),
          Expanded(child: body),
        ],
      ),
    );
  }
}
