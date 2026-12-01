import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:path_provider/path_provider.dart';
import '../../../core/utils/app_log.dart';

const _webView2DownloadUrl = 'https://go.microsoft.com/fwlink/p/?LinkId=2124703';

/// One isolated WhatsApp Web session (own cookies / IndexedDB / localStorage).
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
  // WebView2 must never get two environments for the same user-data folder
  // inside one process (that was crashing the app when a slot was re-opened).
  // So: one environment per folder, created once, cached for the app lifetime.
  static final Map<String, Future<WebViewEnvironment>> _envs = {};

  WebViewEnvironment? _env;
  InAppWebViewController? _controller;
  bool _initializing = true;
  bool _pageLoading = true;
  String? _fatalError; // environment/browser could not start
  String? _loadError; // page failed to load (recoverable via Retry)
  String? _absProfile;
  bool _missingRuntime = false; // WebView2 Runtime not installed

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<String> _baseDir() async {
    final base = (await getApplicationSupportDirectory()).path;
    // WebView2 can fail when the user-data path has non-ASCII characters
    // (e.g. an Arabic Windows user name). Fall back to a plain ASCII path.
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

      if (Platform.isWindows) {
        // Ship a pinned WebView2 Fixed Version runtime next to the exe
        // (installer puts it under <app>\webview2_runtime) instead of
        // trusting whatever Evergreen build happens to be on the customer's
        // PC - the Evergreen version was confirmed installed and still
        // crashed the process during create(). Falls back to the system
        // runtime when the bundled folder isn't there (e.g. `flutter run`
        // in dev, or an old install without it).
        final bundled = '${_exeDir()}${Platform.pathSeparator}webview2_runtime';
        final useBundled = await Directory(bundled).exists();
        final browserExecutableFolder = useBundled ? bundled : null;

        // getAvailableVersion() only asks the WebView2 loader whether the
        // runtime exists - it does not spin up a browser/environment, so it
        // cannot crash the process. create() below is the risky native call;
        // ruling out "runtime missing" first avoids hitting it needlessly.
        String? runtimeVersion;
        try {
          runtimeVersion = await WebViewEnvironment.getAvailableVersion(
              browserExecutableFolder: browserExecutableFolder);
        } catch (e) {
          await appLog('WebView2 getAvailableVersion failed (bundled=$useBundled): $e');
        }
        if (runtimeVersion == null || runtimeVersion.isEmpty) {
          if (useBundled) {
            // The bundled runtime folder exists but WebView2 can't see it -
            // a packaging problem, not something the user can fix.
            _fatalError = 'The browser engine bundled with this app is missing or corrupted.\n'
                'Please reinstall WhatsApp Manager.';
          } else {
            _missingRuntime = true;
            _fatalError = 'Microsoft Edge WebView2 Runtime is not installed on this PC.\n'
                'Install it, then reopen this WhatsApp number.';
          }
          await appLog('WebView2 runtime not found (bundled=$useBundled), profile=$_absProfile');
          if (mounted) setState(() => _initializing = false);
          return;
        }

        final fut = _envs.putIfAbsent(_absProfile!, () async {
          await appLog('WebView2 create() starting, profile=$_absProfile, runtime=$runtimeVersion, bundled=$useBundled');
          final env = await WebViewEnvironment.create(
            settings: WebViewEnvironmentSettings(
              userDataFolder: _absProfile!,
              browserExecutableFolder: browserExecutableFolder,
              // Hard process crashes with no catchable Dart error have been
              // traced to the embedded Chromium GPU process on machines with
              // older/unstable graphics drivers or no real GPU (VMs, RDP).
              // Forcing software rendering trades some rendering perf for not
              // taking the whole app down.
              additionalBrowserArguments: '--disable-gpu',
            ),
          );
          await appLog('WebView2 create() succeeded, profile=$_absProfile');
          return env;
        });
        try {
          _env = await fut;
        } catch (e) {
          _envs.remove(_absProfile!); // allow a clean retry next time
          await appLog('WebView2 create() threw, profile=$_absProfile: $e');
          rethrow;
        }
      } else if (Platform.isLinux) {
        final browser = _findBrowser();
        if (browser != null) {
          await Process.start(browser, ['--user-data-dir=$_absProfile', '--new-window', widget.url]);
        } else {
          _fatalError = 'No Chrome/Chromium found.';
        }
      }
    } catch (e) {
      _fatalError = 'Could not start the browser engine.\n'
          'Make sure "Microsoft Edge WebView2 Runtime" is installed.\n\n$e';
    }
    if (mounted) setState(() => _initializing = false);
  }

  String _exeDir() {
    final exe = Platform.resolvedExecutable;
    final idx = exe.lastIndexOf(Platform.pathSeparator);
    return idx == -1 ? exe : exe.substring(0, idx);
  }

  String? _findBrowser() {
    for (final name in ['google-chrome', 'google-chrome-stable', 'chromium-browser', 'chromium']) {
      for (final p in ['/usr/bin/$name', '/snap/bin/$name']) {
        if (File(p).existsSync()) return p;
      }
    }
    return null;
  }

  Future<void> reload() async {
    if (mounted) setState(() => _loadError = null);
    await _controller?.reload();
  }

  /// Wipes the WhatsApp session of this slot -> a fresh QR code is shown.
  Future<void> resetSession() async {
    final c = _controller;
    if (c == null) return;
    await c.evaluateJavascript(source: '''
(async () => {
  try {
    localStorage.clear(); sessionStorage.clear();
    if (indexedDB.databases) {
      const dbs = await indexedDB.databases();
      for (const d of dbs) { if (d.name) indexedDB.deleteDatabase(d.name); }
    }
    const regs = await navigator.serviceWorker.getRegistrations();
    for (const r of regs) { await r.unregister(); }
    const keys = await caches.keys();
    for (const k of keys) { await caches.delete(k); }
  } catch (e) {}
})();
''');
    await Future.delayed(const Duration(milliseconds: 800));
    await c.loadUrl(urlRequest: URLRequest(url: WebUri(widget.url)));
  }

  @override
  Widget build(BuildContext context) {
    if (_initializing) return const Center(child: CircularProgressIndicator());
    if (_fatalError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SelectableText(_fatalError!, textAlign: TextAlign.center),
              if (_missingRuntime) ...[
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () => Process.start('explorer', [_webView2DownloadUrl]),
                  child: const Text('Open download page'),
                ),
              ],
            ],
          ),
        ),
      );
    }
    if (Platform.isLinux) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.open_in_new, size: 48),
              const SizedBox(height: 12),
              const Text('WhatsApp Web opened in Chrome (independent profile).'),
              const SizedBox(height: 8),
              Text('Profile: $_absProfile', style: const TextStyle(fontSize: 11, color: Colors.grey)),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () {
                  final b = _findBrowser();
                  if (b != null) {
                    Process.start(b, ['--user-data-dir=$_absProfile', '--new-window', widget.url]);
                  }
                },
                child: const Text('Reopen WhatsApp Web'),
              ),
            ],
          ),
        ),
      );
    }
    return Stack(children: [
      Positioned.fill(
        child: InAppWebView(
          webViewEnvironment: _env,
          initialUrlRequest: URLRequest(url: WebUri(widget.url)),
          // NOTE: no custom userAgent on purpose. The old hard-coded
          // "Chrome/124" UA is too old for WhatsApp Web, which then shows the
          // "update your browser" page instead of the QR code.
          initialSettings: InAppWebViewSettings(
            javaScriptEnabled: true,
            domStorageEnabled: true,
            thirdPartyCookiesEnabled: true,
          ),
          onWebViewCreated: (c) => _controller = c,
          onLoadStart: (c, url) {
            if (mounted) setState(() { _pageLoading = true; _loadError = null; });
          },
          onLoadStop: (c, url) {
            if (mounted) setState(() => _pageLoading = false);
          },
          onReceivedError: (c, request, error) {
            // Only a failed MAIN page matters. Sub-resource errors used to
            // replace the whole WebView with an error text -> QR never loaded.
            if (request.isForMainFrame == true && mounted) {
              setState(() { _pageLoading = false; _loadError = error.description; });
            }
          },
        ),
      ),
      if (_pageLoading)
        const Positioned(top: 0, left: 0, right: 0, child: LinearProgressIndicator()),
      if (_loadError != null)
        Positioned.fill(
          child: Container(
            color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.95),
            alignment: Alignment.center,
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.wifi_off, size: 48),
              const SizedBox(height: 12),
              Text('Failed to load WhatsApp Web\n$_loadError', textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton(onPressed: reload, child: const Text('Retry')),
            ]),
          ),
        ),
    ]);
  }
}
