import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Minimal Chrome DevTools Protocol client used only to read the WhatsApp
/// Web QR canvas (as a data: URL) and whether the page is past login, from
/// an already-launched, otherwise perfectly normal/interactive browser
/// window. Read-only: this never sends input, so the window stays fully
/// usable by the customer the whole time.
class CdpClient {
  CdpClient._(this._socket);

  final WebSocket _socket;
  final _pending = <int, Completer<Map<String, dynamic>>>{};
  int _nextId = 1;
  StreamSubscription? _sub;

  static Future<CdpClient?> connect(int port, {String urlContains = 'web.whatsapp.com', Duration timeout = const Duration(seconds: 5)}) async {
    try {
      final client = HttpClient();
      try {
        final req = await client.getUrl(Uri.parse('http://127.0.0.1:$port/json/list')).timeout(timeout);
        final res = await req.close().timeout(timeout);
        final body = await res.transform(utf8.decoder).join();
        final targets = (jsonDecode(body) as List).cast<Map<String, dynamic>>();
        final target = targets.firstWhere(
          (t) => (t['type'] == 'page') && (t['url'] as String? ?? '').contains(urlContains),
          orElse: () => const {},
        );
        final wsUrl = target['webSocketDebuggerUrl'] as String?;
        if (wsUrl == null) return null;
        final socket = await WebSocket.connect(wsUrl).timeout(timeout);
        return CdpClient._(socket);
      } finally {
        client.close(force: true);
      }
    } catch (_) {
      return null;
    }
  }

  void _listen() {
    _sub ??= _socket.listen((raw) {
      try {
        final msg = jsonDecode(raw as String) as Map<String, dynamic>;
        final id = msg['id'];
        if (id is int) _pending.remove(id)?.complete(msg);
      } catch (_) {}
    }, onDone: () {
      for (final c in _pending.values) {
        if (!c.isCompleted) c.completeError('socket closed');
      }
      _pending.clear();
    });
  }

  Future<Map<String, dynamic>> _send(String method, [Map<String, dynamic>? params]) {
    _listen();
    final id = _nextId++;
    final completer = Completer<Map<String, dynamic>>();
    _pending[id] = completer;
    _socket.add(jsonEncode({'id': id, 'method': method, 'params': params ?? {}}));
    return completer.future.timeout(const Duration(seconds: 5));
  }

  /// The QR canvas's image data, or null if there isn't one right now
  /// (already logged in, or the page hasn't rendered it yet).
  Future<String?> fetchQrDataUrl() async {
    try {
      final res = await _send('Runtime.evaluate', {
        'expression': "(() => { const c = document.querySelector('canvas'); return c ? c.toDataURL() : null; })()",
        'returnByValue': true,
      });
      final value = res['result']?['result']?['value'];
      return value is String ? value : null;
    } catch (_) {
      return null;
    }
  }

  /// True once the login QR canvas is gone - a simple, good-enough signal
  /// that this number is connected and showing the normal chat UI.
  Future<bool> isLoggedIn() async {
    try {
      final res = await _send('Runtime.evaluate', {
        'expression': "document.querySelector('canvas') === null",
        'returnByValue': true,
      });
      return res['result']?['result']?['value'] == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> dispose() async {
    for (final c in _pending.values) {
      if (!c.isCompleted) c.completeError('disposed');
    }
    _pending.clear();
    await _sub?.cancel();
    await _socket.close();
  }
}
