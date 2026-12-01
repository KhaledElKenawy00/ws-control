import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// What the WhatsApp Web page is currently showing.
enum WaPageState { loading, qr, connected }

/// Minimal Chrome DevTools Protocol client. Used read-only against the
/// WhatsApp page (login state, frame size) plus a few harmless browser-level
/// calls (process id, reload). It never sends input, so the window stays
/// fully usable by the customer the whole time.
class CdpClient {
  CdpClient._(this._socket);

  final WebSocket _socket;
  final _pending = <int, Completer<Map<String, dynamic>>>{};
  int _nextId = 1;
  StreamSubscription? _sub;
  bool _closed = false;

  bool get isClosed => _closed;

  static Future<dynamic> _getJson(int port, String path, Duration timeout) async {
    final client = HttpClient();
    try {
      final req = await client.getUrl(Uri.parse('http://127.0.0.1:$port$path')).timeout(timeout);
      final res = await req.close().timeout(timeout);
      final body = await res.transform(utf8.decoder).join().timeout(timeout);
      return jsonDecode(body);
    } finally {
      client.close(force: true);
    }
  }

  /// True if a DevTools endpoint answers on [port].
  static Future<bool> isAlive(int port) async {
    try {
      await _getJson(port, '/json/version', const Duration(seconds: 2));
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Connects to the page target whose URL contains [urlContains].
  static Future<CdpClient?> connect(int port,
      {String urlContains = 'web.whatsapp.com', Duration timeout = const Duration(seconds: 5)}) async {
    try {
      final targets = ((await _getJson(port, '/json/list', timeout)) as List).cast<Map<String, dynamic>>();
      final target = targets.firstWhere(
        (t) => (t['type'] == 'page') && (t['url'] as String? ?? '').contains(urlContains),
        orElse: () => const {},
      );
      final wsUrl = target['webSocketDebuggerUrl'] as String?;
      if (wsUrl == null) return null;
      return CdpClient._(await WebSocket.connect(wsUrl).timeout(timeout));
    } catch (_) {
      return null;
    }
  }

  /// Connects to the browser-level target (not a page).
  static Future<CdpClient?> connectBrowser(int port, {Duration timeout = const Duration(seconds: 5)}) async {
    try {
      final info = (await _getJson(port, '/json/version', timeout)) as Map<String, dynamic>;
      final wsUrl = info['webSocketDebuggerUrl'] as String?;
      if (wsUrl == null) return null;
      return CdpClient._(await WebSocket.connect(wsUrl).timeout(timeout));
    } catch (_) {
      return null;
    }
  }

  /// PID of the browser's main process, asked over DevTools. Needed when the
  /// profile was already running (our own launch then just hands off to the
  /// existing process and exits, so its PID owns no window).
  static Future<int?> browserPid(int port) async {
    final c = await connectBrowser(port);
    if (c == null) return null;
    try {
      final res = await c._send('SystemInfo.getProcessInfo');
      final list = (res['result']?['processInfo'] as List?) ?? const [];
      for (final p in list) {
        if (p is Map && p['type'] == 'browser' && p['id'] is int) return p['id'] as int;
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      await c.dispose();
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
      _closed = true;
      for (final c in _pending.values) {
        if (!c.isCompleted) c.completeError('socket closed');
      }
      _pending.clear();
    }, onError: (_) => _closed = true, cancelOnError: false);
  }

  Future<Map<String, dynamic>> _send(String method, [Map<String, dynamic>? params]) {
    if (_closed) return Future.error('socket closed');
    _listen();
    final id = _nextId++;
    final completer = Completer<Map<String, dynamic>>();
    _pending[id] = completer;
    _socket.add(jsonEncode({'id': id, 'method': method, 'params': params ?? {}}));
    return completer.future.timeout(const Duration(seconds: 5), onTimeout: () {
      _pending.remove(id);
      throw TimeoutException(method);
    });
  }

  Future<dynamic> evaluate(String expression) async {
    final res = await _send('Runtime.evaluate', {'expression': expression, 'returnByValue': true});
    return res['result']?['result']?['value'];
  }

  /// The QR canvas's image data, or null if there isn't one right now.
  Future<String?> fetchQrDataUrl() async {
    try {
      final v = await evaluate("(() => { const c = document.querySelector('canvas'); return c ? c.toDataURL() : null; })()");
      return v is String ? v : null;
    } catch (_) {
      return null;
    }
  }

  /// Login state: chat list present -> connected, QR canvas -> waiting for
  /// scan, otherwise still loading. Returns null if the page didn't answer.
  Future<WaPageState?> pageState() async {
    try {
      final v = await evaluate(
        "(() => { if (document.querySelector('#pane-side, #side')) return 'connected';"
        " if (document.querySelector('canvas')) return 'qr'; return 'loading'; })()",
      );
      return switch (v) {
        'connected' => WaPageState.connected,
        'qr' => WaPageState.qr,
        'loading' => WaPageState.loading,
        _ => null,
      };
    } catch (_) {
      return null;
    }
  }

  Future<bool> isLoggedIn() async => (await pageState()) == WaPageState.connected;

  /// Browser frame thickness around the page in physical pixels
  /// (left, top, right, bottom), measured from the page's point of view.
  Future<List<int>?> frameInsets() async {
    try {
      final v = await evaluate('[outerWidth, outerHeight, innerWidth, innerHeight, devicePixelRatio]');
      if (v is! List || v.length != 5) return null;
      final n = v.map((e) => (e as num).toDouble()).toList();
      final side = ((n[0] - n[2]) / 2).clamp(0, 20);
      final top = ((n[1] - n[3]) - side).clamp(0, 80);
      final dpr = n[4] <= 0 ? 1.0 : n[4];
      final s = (side * dpr).round();
      return [s, (top * dpr).round(), s, s];
    } catch (_) {
      return null;
    }
  }

  Future<void> reload() async {
    try {
      await _send('Page.reload', {'ignoreCache': false});
    } catch (_) {}
  }

  Future<void> dispose() async {
    _closed = true;
    for (final c in _pending.values) {
      if (!c.isCompleted) c.completeError('disposed');
    }
    _pending.clear();
    await _sub?.cancel();
    try {
      await _socket.close();
    } catch (_) {}
  }
}
