import 'dart:io';
import 'package:flutter/material.dart';
import '../../../core/network/cdp_client.dart';
import '../../../core/windows/win32_window_utils.dart';
import '../../../core/windows/window_dock_engine.dart';
import '../data/browser_session.dart';

/// A rectangle in the Flutter layout that a real browser window (one
/// WhatsApp number) is glued onto. Size/position follow this widget exactly,
/// so resizing or moving the app window resizes/moves the browser with it.
///
/// The browser is automatically hidden whenever this pane isn't really on
/// screen: a dialog or menu is open over it, another page is pushed, it's
/// inside a hidden tab (IndexedStack/Offstage), or a page transition is
/// still animating. Underneath, a normal Flutter placeholder shows the
/// session state (loading / closed + Reopen / error + Retry).
class DockedBrowserPane extends StatefulWidget {
  const DockedBrowserPane({super.key, required this.profileId});
  final String profileId;

  @override
  State<DockedBrowserPane> createState() => _DockedBrowserPaneState();
}

class _DockedBrowserPaneState extends State<DockedBrowserPane> implements DockHost {
  late BrowserSession _session;
  final _boxKey = GlobalKey();
  double _dpr = 1;
  ModalRoute<dynamic>? _route;
  bool _tickerEnabled = true;

  @override
  void initState() {
    super.initState();
    _bind(widget.profileId);
  }

  void _bind(String profileId) {
    _session = BrowserSessionManager.instance.obtain(profileId);
    _session.addListener(_onSession);
    if (Platform.isWindows) WindowDockEngine.instance.attachHost(_session.window, this);
  }

  void _unbind() {
    _session.removeListener(_onSession);
    WindowDockEngine.instance.detachHost(_session.window, this);
  }

  void _onSession() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _dpr = MediaQuery.devicePixelRatioOf(context);
    _route = ModalRoute.of(context);
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
  }

  @override
  void didUpdateWidget(DockedBrowserPane old) {
    super.didUpdateWidget(old);
    if (old.profileId != widget.profileId) {
      _unbind();
      _bind(widget.profileId);
    }
  }

  @override
  void dispose() {
    _unbind();
    super.dispose();
  }

  /// Called by the dock engine every tick (~16 ms).
  @override
  DockPlacement? placement(IRect app) {
    if (!mounted || !_tickerEnabled) return null;
    final route = _route;
    if (route != null) {
      if (!route.isCurrent || !route.isActive) return null;
      // Don't show while this page or one above it is still animating.
      final a = route.animation;
      if (a != null && a.status != AnimationStatus.completed) return null;
      final sa = route.secondaryAnimation;
      if (sa != null && sa.status != AnimationStatus.dismissed) return null;
    }
    final box = _boxKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    final size = box.size;
    if (size.width < 8 || size.height < 8) return null;

    // Flutter works in logical pixels, Win32 in physical pixels:
    // convert with devicePixelRatio (125%/150% scaling etc.).
    final o = box.localToGlobal(Offset.zero);
    final d = _dpr;
    final target = IRect(
      app.left + (o.dx * d).round(),
      app.top + (o.dy * d).round(),
      app.left + ((o.dx + size.width) * d).round(),
      app.top + ((o.dy + size.height) * d).round(),
    );
    return DockPlacement(target: target, clip: app);
  }

  @override
  Widget build(BuildContext context) {
    final s = _session;
    final theme = Theme.of(context);
    Widget child;
    switch (s.status) {
      case SessionStatus.starting:
        child = const _Info(busy: true, text: 'Opening WhatsApp…');
      case SessionStatus.running:
        child = Platform.isWindows
            ? _Info(busy: true, text: s.page == WaPageState.qr ? 'Scan the QR code' : 'Loading…')
            : const _Info(icon: Icons.open_in_new, text: 'WhatsApp Web opened in its own window.');
      case SessionStatus.closed:
        child = _Info(
          icon: Icons.web_asset_off,
          text: "This number's window was closed.",
          action: FilledButton.icon(onPressed: s.start, icon: const Icon(Icons.refresh), label: const Text('Reopen')),
        );
      case SessionStatus.noBrowser:
      case SessionStatus.error:
        child = _Info(
          icon: Icons.error_outline,
          text: s.error ?? 'Something went wrong.',
          action: FilledButton(onPressed: s.start, child: const Text('Retry')),
        );
    }
    return ColoredBox(
      key: _boxKey,
      color: theme.colorScheme.surfaceContainerHighest,
      child: Center(child: child),
    );
  }
}

class _Info extends StatelessWidget {
  const _Info({required this.text, this.icon, this.busy = false, this.action});
  final String text;
  final IconData? icon;
  final bool busy;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (busy)
            const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 3))
          else if (icon != null)
            Icon(icon, size: 36),
          const SizedBox(height: 10),
          Text(text, textAlign: TextAlign.center),
          if (action != null) ...[const SizedBox(height: 10), action!],
        ],
      ),
    );
  }
}
