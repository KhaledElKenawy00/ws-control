import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import '../../../core/network/cdp_client.dart';
import '../../../core/utils/window_tiler.dart';
import '../../subscription/presentation/customer_dashboard.dart' show SlotView;
import 'whatsapp_browser_view.dart';

/// Launches every enabled number's real browser window (same as opening
/// them individually - own process, own profile) and, on Windows, docks
/// each one into its own cell of a grid on this one screen by moving/
/// resizing the real window with Win32 every tick. Nothing is embedded: the
/// windows are still separate, crash-isolated processes, just positioned to
/// read as one combined page instead of scattered across the screen.
class QrConnectScreen extends StatefulWidget {
  const QrConnectScreen({super.key, required this.slots});
  final List<SlotView> slots;

  @override
  State<QrConnectScreen> createState() => _QrConnectScreenState();
}

class _QrConnectScreenState extends State<QrConnectScreen> {
  late final List<SlotView> _enabled = widget.slots.where((s) => s.enabled).toList();
  late final List<GlobalKey<WhatsAppBrowserViewState>> _launchKeys =
      List.generate(_enabled.length, (_) => GlobalKey<WhatsAppBrowserViewState>());
  late final List<GlobalKey> _tileKeys = List.generate(_enabled.length, (_) => GlobalKey());
  final Map<int, CdpClient> _cdp = {};
  final Set<int> _connected = {};
  Timer? _dockTimer;
  Timer? _statusTimer;

  @override
  void initState() {
    super.initState();
    if (Platform.isWindows) {
      _dockTimer = Timer.periodic(const Duration(milliseconds: 500), (_) => _dockAll());
    }
    _statusTimer = Timer.periodic(const Duration(seconds: 2), (_) => _pollStatus());
  }

  void _dockAll() {
    if (!mounted) return;
    final appRect = appWindowScreenRect();
    if (appRect == null) return;
    // Win32 (SetWindowPos, GetClientRect...) works in physical pixels - this
    // app is declared PerMonitorV2 DPI-aware (see runner.exe.manifest) so
    // those calls return real screen pixels. Flutter's own RenderBox
    // coordinates are logical pixels, scaled by devicePixelRatio to become
    // physical ones. Mixing the two without converting silently docks every
    // window at the wrong place/size on any display above 100% scaling.
    final dpr = MediaQuery.devicePixelRatioOf(context);
    for (var i = 0; i < _enabled.length; i++) {
      final pid = _launchKeys[i].currentState?.pid;
      final box = _tileKeys[i].currentContext?.findRenderObject() as RenderBox?;
      if (pid == null || box == null || !box.hasSize) continue;
      final offset = box.localToGlobal(Offset.zero);
      dockWindowByPid(
        pid,
        x: appRect.x + (offset.dx * dpr).round(),
        y: appRect.y + (offset.dy * dpr).round(),
        width: (box.size.width * dpr).round(),
        height: (box.size.height * dpr).round(),
      );
    }
  }

  Future<void> _pollStatus() async {
    for (var i = 0; i < _enabled.length; i++) {
      if (_connected.contains(i)) continue;
      final port = _launchKeys[i].currentState?.debugPort;
      if (port == null) continue;

      var client = _cdp[i];
      if (client == null) {
        client = await CdpClient.connect(port);
        if (client == null) continue;
        _cdp[i] = client;
      }

      if (await client.isLoggedIn()) {
        if (mounted) setState(() => _connected.add(i));
        await client.dispose();
        _cdp.remove(i);
      }
    }
  }

  @override
  void dispose() {
    _dockTimer?.cancel();
    _statusTimer?.cancel();
    for (final c in _cdp.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('${_enabled.length} WhatsApp number(s)')),
      body: Stack(
        children: [
          // Keeps each slot's real browser launch running - never painted
          // here; on Windows the real window gets docked over its tile
          // below instead, on other platforms it just opens its own window.
          Offstage(
            child: Column(
              children: [
                for (var i = 0; i < _enabled.length; i++)
                  WhatsAppBrowserView(
                    key: _launchKeys[i],
                    profileDir: 'WhatsAppManager/profiles/${_enabled[i].profileId}',
                  ),
              ],
            ),
          ),
          if (_enabled.isEmpty)
            const Center(child: Text('No enabled WhatsApp numbers on this license.'))
          else
            Padding(
              padding: const EdgeInsets.all(12),
              child: GridView.builder(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  childAspectRatio: 0.8,
                ),
                itemCount: _enabled.length,
                itemBuilder: (ctx, i) {
                  final connected = _connected.contains(i);
                  return Card(
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          child: Row(
                            children: [
                              Expanded(child: Text(_enabled[i].name, overflow: TextOverflow.ellipsis)),
                              if (connected) const Icon(Icons.check_circle, color: Colors.green, size: 16),
                            ],
                          ),
                        ),
                        Expanded(
                          child: Container(
                            key: _tileKeys[i],
                            color: Theme.of(context).colorScheme.surfaceContainerHighest,
                            alignment: Alignment.center,
                            child: Platform.isWindows
                                ? null
                                : const Text('Opened in its own window', textAlign: TextAlign.center),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}
