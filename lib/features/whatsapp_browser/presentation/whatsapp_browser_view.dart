import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

class WhatsAppBrowserView extends StatefulWidget {
  const WhatsAppBrowserView({super.key, required this.profileDir, this.url = 'https://web.whatsapp.com'});
  final String profileDir;
  final String url;

  @override
  State<WhatsAppBrowserView> createState() => _WhatsAppBrowserViewState();
}

class _WhatsAppBrowserViewState extends State<WhatsAppBrowserView> {
  WebViewEnvironment? _env;
  InAppWebViewController? _controller;
  bool _loading = true;
  String? _error;
  String? _absProfile;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    try {
      final base = await getApplicationSupportDirectory();
      final dir = Directory('${base.path}/${widget.profileDir}');
      if (!await dir.exists()) await dir.create(recursive: true);
      _absProfile = dir.path;
      if (Platform.isWindows || Platform.isMacOS) {
        _env = await WebViewEnvironment.create(
          settings: WebViewEnvironmentSettings(userDataFolder: _absProfile!),
        );
      } else if (Platform.isLinux) {
        final browser = _findBrowser();
        if (browser != null) {
          await Process.start(browser, ['--user-data-dir=$_absProfile', '--new-window', widget.url]);
        } else {
          _error = 'No Chrome/Chromium found.';
        }
      }
    } catch (e) {
      _error = e.toString();
    }
    if (mounted) setState(() => _loading = false);
  }


  String? _findBrowser() {
    for (final name in ['google-chrome', 'google-chrome-stable', 'chromium-browser', 'chromium']) {
      for (final p in ['/usr/bin/$name', '/snap/bin/$name']) {
        if (File(p).existsSync()) return p;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) return Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!, textAlign: TextAlign.center)));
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
                  if (b != null) Process.start(b, ['--user-data-dir=$_absProfile', '--new-window', widget.url]);
                },
                child: const Text('Reopen WhatsApp Web'),
              ),
            ],
          ),
        ),
      );
    }
    return Stack(children: [
      Positioned.fill(child: InAppWebView(
      webViewEnvironment: _env,
      initialUrlRequest: URLRequest(url: WebUri(widget.url)),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        domStorageEnabled: true,
        thirdPartyCookiesEnabled: true,
        userAgent: 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36',
      ),
      onLoadStart: (c, url) => debugPrint('LOAD START $url'),
      onLoadStop: (c, url) => debugPrint('LOAD STOP $url'),
      onReceivedError: (c, request, error) {
        if (mounted) setState(() => _error = 'Failed to load: ${error.description}');
      },
      onWebViewCreated: (c) => _controller = c,
    ),
    ),
      Positioned(
        bottom: 12, right: 12,
        child: FloatingActionButton.small(
          onPressed: () => _controller?.reload(),
          child: const Icon(Icons.refresh),
        ),
      ),
    ]);
  }
}
