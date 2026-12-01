import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import '../../../core/utils/app_log.dart';

/// One isolated, fully interactive WhatsApp Web session. Each slot opens in
/// its own real Edge/Chrome window with a separate profile folder (own
/// cookies/login/QR). The browser runs as its own OS process - not embedded
/// via any WebView plugin - so a crash in the browser's own rendering engine
/// can never take this app down with it.
class WhatsAppBrowserView extends StatefulWidget {
  const WhatsAppBrowserView({
    super.key,
    required this.profileDir,
    this.url = 'https://web.whatsapp.com',
  });
  final String profileDir;
  final String url;

  @override
  State<WhatsAppBrowserView> createState() => WhatsAppBrowserViewState();
}

class WhatsAppBrowserViewState extends State<WhatsAppBrowserView> {
  bool _initializing = true;
  String? _error;
  String? _note;
  String? _absProfile;
  int? _pid;
  int? _debugPort;

  /// PID of the launched browser process, once started - used by a parent
  /// widget to collect all open slots' windows and tile them on screen.
  int? get pid => _pid;

  /// Chrome DevTools debugging port for this slot's browser, once started -
  /// used to read (never control) the WhatsApp QR canvas for the "connect
  /// all" grid, without affecting normal interactive use of the window.
  int? get debugPort => _debugPort;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<String> _baseDir() async {
    final base = (await getApplicationSupportDirectory()).path;
    // Non-ASCII user names (e.g. Arabic) can break browser profile paths.
    if (Platform.isWindows && base.runes.any((r) => r > 127)) {
      final pub = Platform.environment['PUBLIC'] ?? r'C:\Users\Public';
      return '$pub${Platform.pathSeparator}WhatsAppManager';
    }
    return base;
  }

  Future<void> _init() async {
    try {
      final safe = widget.profileDir.replaceAll(RegExp(r'[^A-Za-z0-9_\-/\\]'), '_');
      final base = await _baseDir();
      final full = '$base/$safe'.replaceAll(RegExp(r'[\\/]+'), Platform.pathSeparator);
      final dir = Directory(full);
      if (!await dir.exists()) await dir.create(recursive: true);
      _absProfile = dir.path;
      _debugPort = await _findFreePort();
      await _launch();
    } catch (e) {
      _error = 'Could not prepare the session folder:\n$e';
    }
    if (mounted) setState(() => _initializing = false);
  }

  Future<int> _findFreePort() async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    return port;
  }

  String? _findBrowser() {
    final candidates = <String>[];
    if (Platform.isWindows) {
      final pf = Platform.environment['ProgramFiles'] ?? r'C:\Program Files';
      final pf86 = Platform.environment['ProgramFiles(x86)'] ?? r'C:\Program Files (x86)';
      final local = Platform.environment['LOCALAPPDATA'] ?? '';
      candidates.addAll([
        '$pf86\\Microsoft\\Edge\\Application\\msedge.exe',
        '$pf\\Microsoft\\Edge\\Application\\msedge.exe',
        '$pf\\Google\\Chrome\\Application\\chrome.exe',
        '$pf86\\Google\\Chrome\\Application\\chrome.exe',
        '$local\\Google\\Chrome\\Application\\chrome.exe',
      ]);
    } else if (Platform.isMacOS) {
      candidates.addAll([
        '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
        '/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge',
      ]);
    } else {
      for (final n in ['google-chrome', 'google-chrome-stable', 'chromium-browser', 'chromium']) {
        candidates.addAll(['/usr/bin/$n', '/snap/bin/$n']);
      }
    }
    for (final p in candidates) {
      if (File(p).existsSync()) return p;
    }
    return null;
  }

  Future<void> _launch() async {
    final browser = _findBrowser();
    if (browser == null) {
      if (mounted) setState(() => _error = 'No Edge/Chrome found. Install Microsoft Edge or Google Chrome.');
      return;
    }
    try {
      await appLog('Launching browser for profile=$_absProfile: $browser');
      // --app opens a minimal window (no tabs/address bar) scoped to this
      // profile. Launching again against the same --user-data-dir while a
      // window from it is already open just opens a new window in that
      // same running browser instance, so this also works as "reopen".
      final process = await Process.start(
        browser,
        [
          '--user-data-dir=$_absProfile',
          '--no-first-run',
          '--no-default-browser-check',
          if (_debugPort != null) '--remote-debugging-port=$_debugPort',
          '--app=${widget.url}',
        ],
        mode: ProcessStartMode.detached,
      );
      _pid = process.pid;
      if (mounted) setState(() { _error = null; _note = null; });
    } catch (e) {
      await appLog('Launching browser failed, profile=$_absProfile: $e');
      if (mounted) setState(() => _error = 'Could not start browser: $e');
    }
  }

  Future<void> reload() => _launch();

  /// Deletes this slot's saved session -> a fresh QR code on next open.
  Future<void> resetSession() async {
    try {
      await Directory(_absProfile!).delete(recursive: true);
      await Directory(_absProfile!).create(recursive: true);
      await _launch();
    } catch (_) {
      if (mounted) setState(() => _note = "Close this number's WhatsApp window first, then press Reset again.");
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_initializing) return const Center(child: CircularProgressIndicator());
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(_error == null ? Icons.open_in_new : Icons.error_outline, size: 48),
            const SizedBox(height: 12),
            if (_error != null)
              SelectableText(_error!, textAlign: TextAlign.center)
            else
              const Text('WhatsApp Web opened in its own window.\nScan the QR code there.', textAlign: TextAlign.center),
            if (_note != null)
              Padding(padding: const EdgeInsets.only(top: 8), child: Text(_note!, style: const TextStyle(color: Colors.red))),
            const SizedBox(height: 12),
            FilledButton(onPressed: _launch, child: const Text('Open WhatsApp Web window')),
          ],
        ),
      ),
    );
  }
}
