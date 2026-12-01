import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers.dart';
import '../../../core/auth_state.dart';

class AdminDashboard extends ConsumerStatefulWidget {
  const AdminDashboard({super.key});
  @override
  ConsumerState<AdminDashboard> createState() => _AdminDashboardState();
}

class _AdminDashboardState extends ConsumerState<AdminDashboard> {
  int _tab = 0;
  final _tabs = const ['Overview', 'Customers', 'Licenses', 'Slots', 'Computers', 'Audit'];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Super Admin Dashboard'), actions: [
        IconButton(
          icon: const Icon(Icons.logout),
          onPressed: () async {
            final storage = ref.read(secureStorageProvider);
            await storage.clearToken();
            ref.read(authControllerProvider.notifier).clear();
          },
        ),
      ]),
      body: Row(
        children: [
          NavigationRail(
            selectedIndex: _tab,
            onDestinationSelected: (i) => setState(() => _tab = i),
            labelType: NavigationRailLabelType.all,
            destinations: _tabs.map((t) => NavigationRailDestination(icon: const Icon(Icons.circle), label: Text(t))).toList(),
          ),
          const VerticalDivider(width: 1),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: _buildTab(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTab() {
    switch (_tab) {
      case 0: return const _OverviewTab();
      case 1: return const _CustomersTab();
      case 2: return const _LicensesTab();
      case 3: return const _SlotsTab();
      case 4: return const _ComputersTab();
      case 5: return const _AuditTab();
    }
    return const SizedBox();
  }
}

class _OverviewTab extends ConsumerStatefulWidget {
  const _OverviewTab();
  @override
  ConsumerState<_OverviewTab> createState() => _OverviewTabState();
}
class _OverviewTabState extends ConsumerState<_OverviewTab> {
  Map<String, dynamic>? _stats;
  String? _err;
  @override
  void initState() { super.initState(); _load(); }
  Future<void> _load() async {
    try {
      final api = ref.read(apiClientProvider).dio;
      final r = await api.get('/admin/dashboard');
      if (mounted) setState(() => _stats = r.data as Map<String, dynamic>);
    } catch (e) { if (mounted) setState(() => _err = e.toString()); }
  }
  @override
  Widget build(BuildContext context) {
    if (_err != null) return Text(_err!);
    if (_stats == null) return const Center(child: CircularProgressIndicator());
    return Wrap(spacing: 12, children: _stats!.entries.map((e) => Chip(label: Text('${e.key}: ${e.value}'))).toList());
  }
}

class _CustomersTab extends ConsumerStatefulWidget {
  const _CustomersTab();
  @override
  ConsumerState<_CustomersTab> createState() => _CustomersTabState();
}
class _CustomersTabState extends ConsumerState<_CustomersTab> {
  List<dynamic> _items = [];
  List<dynamic> _licenses = [];
  String? _err;
  @override
  void initState() { super.initState(); _load(); }
  Future<void> _load() async {
    try {
      final api = ref.read(apiClientProvider).dio;
      final r = await api.get('/admin/customers');
      if (mounted) setState(() => _items = r.data as List<dynamic>);
    } catch (e) { if (mounted) setState(() => _err = e.toString()); }
  }
  Future<void> _add() async {
    final nameCtrl = TextEditingController();
    final companyCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Add Customer'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Full name')),
          TextField(controller: companyCtrl, decoration: const InputDecoration(labelText: 'Company (optional)')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Create')),
        ],
      ),
    );
    if (ok != true) return;
    final api = ref.read(apiClientProvider).dio;
    await api.post('/admin/customers', data: {'full_name': nameCtrl.text.trim(), 'company_name': companyCtrl.text.trim().isEmpty ? null : companyCtrl.text.trim(), 'status': 'active'});
    await _load();
  }
  @override
  Widget build(BuildContext context) {
    if (_err != null) return Text(_err!);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FilledButton(onPressed: _add, child: const Text('Add Customer')),
        const SizedBox(height: 12),
        Expanded(
          child: ListView.builder(
            itemCount: _items.length,
            itemBuilder: (ctx, i) {
              final c = _items[i] as Map<String, dynamic>;
              final lic = _licenses.where((x) => x['customer_id'] == c['id']).toList();
              final info = lic.isNotEmpty ? 'Devices ${lic.first['max_computers']}  Slots ${lic.first['max_whatsapp_slots']}  ${lic.first['status']}' : 'No license';
              return ListTile(title: Text(c['full_name'] as String), subtitle: Text('${c['status']}  ${c['company_name'] ?? ''}\n$info'));
            },
          ),
        ),
      ],
    );
  }
}

class _LicensesTab extends ConsumerStatefulWidget {
  const _LicensesTab();
  @override
  ConsumerState<_LicensesTab> createState() => _LicensesTabState();
}
class _LicensesTabState extends ConsumerState<_LicensesTab> {
  List<dynamic> _licenses = [];
  List<dynamic> _customers = [];
  String? _err;
  String? _lastCode;
  @override
  void initState() { super.initState(); _load(); }
  Future<void> _load() async {
    try {
      final api = ref.read(apiClientProvider).dio;
      final l = await api.get('/admin/licenses');
      final c = await api.get('/admin/customers');
      if (mounted) setState(() { _licenses = l.data as List<dynamic>; _customers = c.data as List<dynamic>; });
    } catch (e) { if (mounted) setState(() => _err = e.toString()); }
  }
  Future<void> _syncSlots(String licenseId, int max) async {
    final api = ref.read(apiClientProvider).dio;
    final r = await api.get('/admin/licenses/$licenseId/slots');
    final raw = r.data;
    final list = raw is List ? raw : (raw is Map && raw['data'] is List ? raw['data'] as List : <dynamic>[]);
    final byNumber = <int, Map<String, dynamic>>{};
    for (final e in list) { final m = e as Map<String, dynamic>; byNumber[m['slot_number'] as int] = m; }
    for (var i = 1; i <= max; i++) {
      if (!byNumber.containsKey(i)) {
        await api.post('/admin/licenses/$licenseId/slots', data: {'slot_number': i, 'display_name': 'WhatsApp $i', 'is_enabled': true});
      }
    }
    for (final m in byNumber.values) {
      if ((m['slot_number'] as int) > max && m['is_enabled'] == true) {
        await api.put('/admin/whatsapp-slots/${m['id']}', data: {'is_enabled': false});
      }
    }
  }
  Future<void> _create() async {
    String? custId;
    final maxComp = TextEditingController(text: '1');
    final maxSlots = TextEditingController(text: '5');
    final days = TextEditingController(text: '30');
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Create License'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<String>(
            items: _customers.map((c) => DropdownMenuItem(value: c['id'] as String, child: Text(c['full_name'] as String))).toList(),
            onChanged: (v) => custId = v,
            decoration: const InputDecoration(labelText: 'Customer'),
          ),
          TextField(controller: maxComp, decoration: const InputDecoration(labelText: 'Max computers')),
          TextField(controller: maxSlots, decoration: const InputDecoration(labelText: 'Max slots')),
          TextField(controller: days, decoration: const InputDecoration(labelText: 'Days valid')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Create')),
        ],
      ),
    );
    if (ok != true || custId == null) return;
    final api = ref.read(apiClientProvider).dio;
    final exp = DateTime.now().add(Duration(days: int.tryParse(days.text) ?? 30));
    final r = await api.post('/admin/licenses', data: {
      'customer_id': custId,
      'max_computers': int.tryParse(maxComp.text) ?? 1,
      'max_whatsapp_slots': (int.tryParse(maxSlots.text) ?? 5).clamp(1, 50).toInt(),
      'starts_at': DateTime.now().toIso8601String(),
      'expires_at': exp.toIso8601String(),
    });
    final data = r.data as Map<String, dynamic>;
    if (mounted) setState(() => _lastCode = data['activation_code'] as String?);
    final newId = (data['id'] ?? (data['license'] is Map ? data['license']['id'] : null)) as String?;
    if (newId != null) {
      try { await _syncSlots(newId, (int.tryParse(maxSlots.text) ?? 5).clamp(1, 50).toInt()); } catch (_) {}
    }
    await _load();
  }
  Future<void> _action(String id, String act) async {
    final api = ref.read(apiClientProvider).dio;
    if (act == 'renew') {
      final d = TextEditingController(text: '30');
      final ok = await showDialog<bool>(context: context, builder: (_) => AlertDialog(
        title: const Text('Renew (days)'),
        content: TextField(controller: d),
        actions: [TextButton(onPressed: ()=>Navigator.pop(context,false), child: const Text('Cancel')), FilledButton(onPressed: ()=>Navigator.pop(context,true), child: const Text('OK'))],
      ));
      if (ok != true) return;
      final exp = DateTime.now().add(Duration(days: int.tryParse(d.text) ?? 30));
      await api.post('/admin/licenses/$id/renew', data: {'new_expires_at': exp.toIso8601String()});
    } else {
      await api.post('/admin/licenses/$id/$act');
    }
    await _load();
  }
  Future<void> _editLimits(Map<String, dynamic> l) async {
    final comp = TextEditingController(text: '${l['max_computers']}');
    final slots = TextEditingController(text: '${l['max_whatsapp_slots']}');
    final ok = await showDialog<bool>(context: context, builder: (_) => AlertDialog(
      title: const Text('Edit limits'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: comp, decoration: const InputDecoration(labelText: 'Max computers')),
        TextField(controller: slots, decoration: const InputDecoration(labelText: 'Max slots')),
      ]),
      actions: [TextButton(onPressed: ()=>Navigator.pop(context,false), child: const Text('Cancel')), FilledButton(onPressed: ()=>Navigator.pop(context,true), child: const Text('Save'))],
    ));
    if (ok != true) return;
    final api = ref.read(apiClientProvider).dio;
    await api.put('/admin/licenses/${l['id']}', data: {
      'max_computers': int.tryParse(comp.text) ?? l['max_computers'],
      'max_whatsapp_slots': (int.tryParse(slots.text) ?? l['max_whatsapp_slots'] as int).clamp(1, 50).toInt(),
    });
    try { await _syncSlots(l['id'] as String, (int.tryParse(slots.text) ?? l['max_whatsapp_slots'] as int).clamp(1, 50).toInt()); } catch (_) {}
    await _load();
  }

  Future<void> _regenCode(Map<String, dynamic> l) async {
    final api = ref.read(apiClientProvider).dio;
    final r = await api.post('/admin/licenses/${l['id']}/regenerate-code');
    final code = (r.data as Map<String, dynamic>)['activation_code'] as String;
    if (!mounted) return;
    await showDialog(context: context, builder: (_) => AlertDialog(
      title: const Text('Activation code'),
      content: SelectableText(code),
      actions: [FilledButton(onPressed: ()=>Navigator.pop(context), child: const Text('OK'))],
    ));
  }

  @override
  Widget build(BuildContext context) {
    if (_err != null) return Text(_err!);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          FilledButton(onPressed: _create, child: const Text('Create License')),
          const SizedBox(width: 12),
          if (_lastCode != null) SelectableText('Last code: $_lastCode'),
        ]),
        const SizedBox(height: 12),
        Expanded(
          child: ListView.builder(
            itemCount: _licenses.length,
            itemBuilder: (ctx, i) {
              final l = _licenses[i] as Map<String, dynamic>;
              return ListTile(
                title: Text('${l['status']}  expires ${l['expires_at']}'),
                subtitle: Text('computers ${l['max_computers']}  slots ${l['max_whatsapp_slots']}'),
                trailing: Wrap(spacing: 4, children: [
                  TextButton(onPressed: () => _action(l['id'] as String, 'suspend'), child: const Text('Suspend')),
                  TextButton(onPressed: () => _action(l['id'] as String, 'reactivate'), child: const Text('Reactivate')),
                  TextButton(onPressed: () => _action(l['id'] as String, 'revoke'), child: const Text('Revoke')),
                  TextButton(onPressed: () => _action(l['id'] as String, 'renew'), child: const Text('Renew')),
                  TextButton(onPressed: () => _editLimits(l), child: const Text('Limits')),
                  TextButton(onPressed: () => _regenCode(l), child: const Text('Code')),
                ]),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _SlotsTab extends ConsumerStatefulWidget {
  const _SlotsTab();
  @override
  ConsumerState<_SlotsTab> createState() => _SlotsTabState();
}
class _SlotsTabState extends ConsumerState<_SlotsTab> {
  List<dynamic> _licenses = [];
  String? _licId;
  List<dynamic> _slots = [];
  String? _err;
  @override
  void initState() { super.initState(); _loadLicenses(); }
  Future<void> _loadLicenses() async {
    try {
      final api = ref.read(apiClientProvider).dio;
      final r = await api.get('/admin/licenses');
      if (mounted) setState(() { _licenses = r.data as List<dynamic>; if (_licenses.isNotEmpty && _licId == null) _licId = _licenses.first['id'] as String; });
      await _loadSlots();
    } catch (e) { if (mounted) setState(() => _err = e.toString()); }
  }
  Future<void> _loadSlots() async {
    if (_licId == null) return;
    try {
      final api = ref.read(apiClientProvider).dio;
      final r = await api.get('/admin/licenses/$_licId/slots');
      if (mounted) setState(() => _slots = r.data as List<dynamic>);
    } catch (e) { if (mounted) setState(() => _err = e.toString()); }
  }
  Future<void> _autoFill() async {
    if (_licId == null) return;
    final lic = _licenses.firstWhere((l) => l['id'] == _licId, orElse: () => null);
    if (lic == null) return;
    final max = (lic['max_whatsapp_slots'] as int?) ?? 5;
    final existing = _slots.map((s) => s['slot_number']).toSet();
    final api = ref.read(apiClientProvider).dio;
    for (int i = 1; i <= max; i++) {
      if (existing.contains(i)) continue;
      await api.post('/admin/licenses/$_licId/slots', data: {
        'slot_number': i,
        'display_name': 'Slot $i',
        'is_enabled': true,
      });
    }
    await _loadSlots();
  }
  Future<void> _addSlot() async {
    if (_licId == null) return;
    final nameCtrl = TextEditingController();
    final numCtrl = TextEditingController(text: '${_slots.length + 1}');
    final ok = await showDialog<bool>(context: context, builder: (_) => AlertDialog(
      title: const Text('Add Slot'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: numCtrl, decoration: const InputDecoration(labelText: 'Slot number')),
        TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Display name')),
      ]),
      actions: [TextButton(onPressed: ()=>Navigator.pop(context,false), child: const Text('Cancel')), FilledButton(onPressed: ()=>Navigator.pop(context,true), child: const Text('Create'))],
    ));
    if (ok != true) return;
    final lic = _licenses.firstWhere((l) => l['id'] == _licId, orElse: () => null);
    final maxAllowed = (lic?['max_whatsapp_slots'] as int?) ?? 5;
    final n = int.tryParse(numCtrl.text) ?? 1;
    final exists = _slots.any((s) => s['slot_number'] == n);
    if (n < 1 || n > maxAllowed || exists) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(exists ? 'Slot $n already exists' : 'Slot number must be 1..$maxAllowed (license limit)')));
      return;
    }
    final api = ref.read(apiClientProvider).dio;
    await api.post('/admin/licenses/$_licId/slots', data: {
      'slot_number': n,
      'display_name': nameCtrl.text.trim(),
      'is_enabled': true,
    });
    await _loadSlots();
  }
  Future<void> _rename(Map<String, dynamic> slot) async {
    final ctrl = TextEditingController(text: slot['display_name'] as String);
    final ok = await showDialog<bool>(context: context, builder: (_) => AlertDialog(
      title: const Text('Rename Slot'),
      content: TextField(controller: ctrl),
      actions: [TextButton(onPressed: ()=>Navigator.pop(context,false), child: const Text('Cancel')), FilledButton(onPressed: ()=>Navigator.pop(context,true), child: const Text('Save'))],
    ));
    if (ok != true) return;
    final api = ref.read(apiClientProvider).dio;
    await api.put('/admin/whatsapp-slots/${slot['id']}', data: {'display_name': ctrl.text.trim()});
    await _loadSlots();
  }
  Future<void> _toggle(Map<String, dynamic> slot) async {
    final api = ref.read(apiClientProvider).dio;
    await api.put('/admin/whatsapp-slots/${slot['id']}', data: {'is_enabled': !(slot['is_enabled'] as bool)});
    await _loadSlots();
  }
  @override
  Widget build(BuildContext context) {
    if (_err != null) return Text(_err!);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          DropdownButton<String>(
            value: _licId,
            items: _licenses.map((l) => DropdownMenuItem(value: l['id'] as String, child: Text(l['id'].toString().substring(0,8)))).toList(),
            onChanged: (v) { if (mounted) setState(() => _licId = v); _loadSlots(); },
          ),
          const SizedBox(width: 12),
          FilledButton(onPressed: _addSlot, child: const Text('Add Slot')),
          const SizedBox(width: 12),
          FilledButton(onPressed: _autoFill, child: const Text('Auto-fill')),
          const SizedBox(width: 12),
          FilledButton(onPressed: _loadSlots, child: const Text('Refresh')),
        ]),
        const SizedBox(height: 12),
        Expanded(
          child: ListView.builder(
            itemCount: _slots.length,
            itemBuilder: (ctx, i) {
              final sl = _slots[i] as Map<String, dynamic>;
              return ListTile(
                title: Text(sl['display_name'] as String),
                subtitle: Text('Slot ${sl['slot_number']}  ${sl['is_enabled'] == true ? 'Enabled' : 'Disabled'}'),
                trailing: Wrap(spacing: 4, children: [
                  TextButton(onPressed: () => _rename(sl), child: const Text('Rename')),
                  TextButton(onPressed: () => _toggle(sl), child: Text(sl['is_enabled'] == true ? 'Disable' : 'Enable')),
                ]),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _ComputersTab extends ConsumerStatefulWidget {
  const _ComputersTab();
  @override
  ConsumerState<_ComputersTab> createState() => _ComputersTabState();
}
class _ComputersTabState extends ConsumerState<_ComputersTab> {
  List<dynamic> _licenses = [];
  String? _licId;
  List<dynamic> _computers = [];
  String? _err;
  @override
  void initState() { super.initState(); _loadLicenses(); }
  Future<void> _loadLicenses() async {
    try {
      final api = ref.read(apiClientProvider).dio;
      final r = await api.get('/admin/licenses');
      if (mounted) setState(() { _licenses = r.data as List<dynamic>; if (_licenses.isNotEmpty) _licId = _licenses.first['id'] as String; });
      await _loadComputers();
    } catch (e) { if (mounted) setState(() => _err = e.toString()); }
  }
  Future<void> _loadComputers() async {
    if (_licId == null) return;
    try {
      final api = ref.read(apiClientProvider).dio;
      final r = await api.get('/admin/computers', queryParameters: {'license_id': _licId});
      if (mounted) setState(() => _computers = r.data as List<dynamic>);
    } catch (e) { if (mounted) setState(() => _err = e.toString()); }
  }
  Future<void> _release(String id) async {
    final api = ref.read(apiClientProvider).dio;
    await api.post('/admin/computers/$id/release');
    await _loadComputers();
  }
  @override
  Widget build(BuildContext context) {
    if (_err != null) return Text(_err!);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          DropdownButton<String>(
            value: _licId,
            items: _licenses.map((l) => DropdownMenuItem(value: l['id'] as String, child: Text(l['id'].toString().substring(0,8)))).toList(),
            onChanged: (v) { if (mounted) setState(() => _licId = v); _loadComputers(); },
          ),
          const SizedBox(width: 12),
          FilledButton(onPressed: _loadComputers, child: const Text('Refresh')),
        ]),
        const SizedBox(height: 12),
        Expanded(
          child: ListView.builder(
            itemCount: _computers.length,
            itemBuilder: (ctx, i) {
              final c = _computers[i] as Map<String, dynamic>;
              return ListTile(
                title: Text(c['device_name']?.toString() ?? c['id'].toString()),
                subtitle: Text('${c['status']}  ${c['operating_system'] ?? ''}'),
                trailing: TextButton(onPressed: () => _release(c['id'] as String), child: const Text('Release')),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _AuditTab extends ConsumerStatefulWidget {
  const _AuditTab();
  @override
  ConsumerState<_AuditTab> createState() => _AuditTabState();
}
class _AuditTabState extends ConsumerState<_AuditTab> {
  List<dynamic> _items = [];
  String? _err;
  @override
  void initState() { super.initState(); _load(); }
  Future<void> _load() async {
    try {
      final api = ref.read(apiClientProvider).dio;
      final r = await api.get('/admin/audit-logs');
      if (mounted) setState(() => _items = r.data as List<dynamic>);
    } catch (e) { if (mounted) setState(() => _err = e.toString()); }
  }
  @override
  Widget build(BuildContext context) {
    if (_err != null) return Text(_err!);
    return ListView.builder(
      itemCount: _items.length,
      itemBuilder: (ctx, i) {
        final a = _items[i] as Map<String, dynamic>;
        return ListTile(title: Text(a['action'] as String), subtitle: Text(a['created_at'].toString()));
      },
    );
  }
}
