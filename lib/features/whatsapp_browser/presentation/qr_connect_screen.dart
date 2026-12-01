import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../core/network/cdp_client.dart';
import '../../subscription/presentation/customer_dashboard.dart' show SlotView;
import 'whatsapp_browser_view.dart';

/// Launches every enabled number's real browser window (same as opening
/// them individually) but, instead of leaving the customer to hunt through
/// several separate windows for each QR code, mirrors every QR onto one
/// grid here by peeking at each window over Chrome's remote-debugging
/// protocol. Read-only: the windows stay fully real and interactive, so
/// once a number is connected the customer just uses its own window
/// normally, exactly as before.
class QrConnectScreen extends StatefulWidget {
  const QrConnectScreen({super.key, required this.slots});
  final List<SlotView> slots;

  @override
  State<QrConnectScreen> createState() => _QrConnectScreenState();
}

class _QrConnectScreenState extends State<QrConnectScreen> {
  late final List<SlotView> _enabled = widget.slots.where((s) => s.enabled).toList();
  late final List<GlobalKey<WhatsAppBrowserViewState>> _keys =
      List.generate(_enabled.length, (_) => GlobalKey<WhatsAppBrowserViewState>());
  final Map<int, CdpClient> _cdp = {};
  final Map<int, String> _qrData = {};
  final Set<int> _connected = {};
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _poll());
  }

  Future<void> _poll() async {
    for (var i = 0; i < _enabled.length; i++) {
      if (_connected.contains(i)) continue;
      final port = _keys[i].currentState?.debugPort;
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
        continue;
      }

      final qr = await client.fetchQrDataUrl();
      if (qr != null && mounted) setState(() => _qrData[i] = qr);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    for (final c in _cdp.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Connect ${_enabled.length} WhatsApp number(s)')),
      body: Stack(
        children: [
          // Keeps each slot's real browser launch running - never painted,
          // never shown to the user; only this screen's grid below is.
          Offstage(
            child: Column(
              children: [
                for (var i = 0; i < _enabled.length; i++)
                  WhatsAppBrowserView(
                    key: _keys[i],
                    profileDir: 'WhatsAppManager/profiles/${_enabled[i].profileId}',
                  ),
              ],
            ),
          ),
          if (_enabled.isEmpty)
            const Center(child: Text('No enabled WhatsApp numbers on this license.'))
          else
            Padding(
              padding: const EdgeInsets.all(16),
              child: GridView.builder(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisSpacing: 16,
                  crossAxisSpacing: 16,
                  childAspectRatio: 0.8,
                ),
                itemCount: _enabled.length,
                itemBuilder: (ctx, i) {
                  final connected = _connected.contains(i);
                  final qr = _qrData[i];
                  return Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        children: [
                          Text(_enabled[i].name, style: const TextStyle(fontWeight: FontWeight.bold)),
                          const SizedBox(height: 8),
                          Expanded(
                            child: connected
                                ? const Center(child: Icon(Icons.check_circle, color: Colors.green, size: 64))
                                : qr != null
                                    ? Image.memory(base64Decode(qr.split(',').last), gaplessPlayback: true)
                                    : const Center(child: CircularProgressIndicator()),
                          ),
                          const SizedBox(height: 8),
                          Text(connected ? 'Connected - use its window to chat' : 'Scan with your phone'),
                        ],
                      ),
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
