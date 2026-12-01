import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import '../../../core/network/cdp_client.dart';
import '../../../core/utils/app_log.dart';
import '../../../core/windows/win32_window_utils.dart';
import '../../../core/windows/window_dock_engine.dart';

enum SessionStatus { starting, running, closed, noBrowser, error }

/// One WhatsApp number = one real Edge/Chrome process with its own profile
/// folder (own cookies/login/QR). The process is never embedded: on Windows
/// its window is glued onto a Flutter tile by [WindowDockEngine], so a crash
/// in the browser can never take this app (or the other numbers) down.
///
/// Sessions outlive screens: leaving the grid only hides the windows, the
/// numbers stay logged in and keep receiving messages; reopening re-docks
/// the same windows instantly instead of relaunching.
class BrowserSession extends ChangeNotifier {
  BrowserSession._(this.profileId, this.url) : window = DockedWindow(profileId) {
    window.onWindowFound = () {
      appLog('session[$profileId]: window found (hwnd=${window.hwnd})');
      _setStatus(SessionStatus.running);
    };
    window.onWindowLost = () {
      appLog('session[$profileId]: window closed');
      window.pid = null;
      _dropCdp();
      _setStatus(SessionStatus.closed);
    };
    _poll = Timer.periodic(const Duration(seconds: 2), (_) => _pollPage());
  }

  final String profileId;
  final String url;
  final DockedWindow window;

  SessionStatus status = SessionStatus.starting;
  WaPageState? page;
  String? error;

  String? _dir;
  int? _port;
  Timer? _poll;
  CdpClient? _cdp;
  bool _polling = false;
  bool _disposed = false;
  Future<void>? _starting;
  int _cdpMisses = 0;

  static bool _edgePolicyApplied = false;

  bool get isConnected => page == WaPageState.connected;

  void _setStatus(SessionStatus s, {String? err}) {
    if (_disposed) return;
    status = s;
    error = err;
    notifyListeners();
  }

  /// Launches (or re-launches) this number's browser. Safe to call twice.
  Future<void> start() => _starting ??= _start().whenComplete(() => _starting = null);

  Future<void> _start() async {
    _setStatus(SessionStatus.starting);
    try {
      await _ensureEdgeFirstRunHidden();
      _dir ??= await _profileDir();
      final browser = _findBrowserExecutable();
      if (browser == null) {
        _setStatus(SessionStatus.noBrowser, err: 'No Edge/Chrome found. Install Microsoft Edge or Google Chrome.');
        return;
      }

      // Profile already running (app restarted, window closed but process
      // still alive...)? Launching again just opens a new window inside that
      // process, and our own launched process exits - so we must dock the
      // existing process' window, found via its DevTools port.
      final existingPort = await _runningDevToolsPort();
      final port = existingPort ?? await _freePort();

      window.pid = null;
      window.forget();
      await appLog('session[$profileId]: launching $browser (port=$port, reuse=${existingPort != null})');
      final process = await Process.start(
        browser,
        [
          '--user-data-dir=$_dir',
          '--no-first-run',
          '--no-default-browser-check',
          '--remote-debugging-port=$port',
          // Hidden/covered windows must keep running at full speed so every
          // number keeps receiving messages and notifications.
          '--disable-backgrounding-occluded-windows',
          '--disable-renderer-backgrounding',
          '--disable-background-timer-throttling',
          // Edge especially can still show a "Welcome"/sign-in wizard page
          // inside the --app window despite --no-first-run; these plus the
          // HideFirstRunExperience policy (set below) close that off.
          '--no-service-autorun',
          '--disable-sync',
          // Start off-screen: the dock engine moves it into its tile at once,
          // so there's no flash of a normal window at a random spot.
          if (Platform.isWindows) '--window-position=-10000,-10000',
          '--app=$url',
        ],
        mode: ProcessStartMode.detached,
      );
      _port = port;

      var browserPid = process.pid;
      if (existingPort != null) {
        browserPid = await CdpClient.browserPid(existingPort) ?? browserPid;
      }
      if (BrowserSessionManager.instance._pidTakenByOther(browserPid, this)) {
        throw StateError('Browser process $browserPid already belongs to another number');
      }
      window.pid = browserPid;
      unawaited(_verifyPidLater(process.pid));
    } catch (e) {
      await appLog('session[$profileId]: start failed: $e');
      _setStatus(SessionStatus.error, err: 'Could not start browser: $e');
    }
  }

  /// Safety net: if no window shows up for the launched PID (it handed off to
  /// a browser instance we didn't detect), ask DevTools for the real PID.
  /// Keeps retrying every few seconds instead of checking once: with several
  /// numbers launching their browsers at the same time, a cold start can
  /// easily take longer than a single fixed delay to expose its DevTools
  /// port, and a one-shot check would then leave that number stuck forever.
  Future<void> _verifyPidLater(int launchedPid) async {
    for (var attempt = 0; attempt < 40; attempt++) {
      await Future<void>.delayed(const Duration(seconds: 3));
      if (_disposed || window.hasWindow || window.pid != launchedPid) return;
      final port = await _runningDevToolsPort();
      if (port == null) continue;
      final real = await CdpClient.browserPid(port);
      if (real != null && real != launchedPid && !BrowserSessionManager.instance._pidTakenByOther(real, this)) {
        await appLog('session[$profileId]: pid $launchedPid owns no window, using browser pid $real');
        _port = port;
        window.pid = real;
        return;
      }
    }
    if (!_disposed && !window.hasWindow) {
      await appLog('session[$profileId]: gave up looking for a window owned by pid $launchedPid after 2 minutes');
    }
  }

  /// Microsoft Edge can show its own "Welcome to Edge" / sign-in-to-Windows
  /// wizard inside the --app window even with --no-first-run, especially on
  /// a brand new profile - which blocks web.whatsapp.com from ever loading.
  /// This is the policy Microsoft documents to suppress it outright; the
  /// HKCU key needs no admin rights and applies before this process' own
  /// browser launches, so it never races its own first run.
  static Future<void> _ensureEdgeFirstRunHidden() async {
    if (_edgePolicyApplied || !Platform.isWindows) return;
    _edgePolicyApplied = true;
    try {
      final r = await Process.run('reg', [
        'add', r'HKCU\SOFTWARE\Policies\Microsoft\Edge',
        '/v', 'HideFirstRunExperience',
        '/t', 'REG_DWORD', '/d', '1', '/f',
      ]);
      await appLog('edge first-run policy: exit=${r.exitCode}');
    } catch (e) {
      await appLog('edge first-run policy failed: $e');
    }
  }

  Future<void> _pollPage() async {
    if (_polling || _disposed || window.pid == null || _port == null) return;
    _polling = true;
    try {
      var c = _cdp;
      if (c == null || c.isClosed) {
        c = _cdp = await CdpClient.connect(_port!);
        if (c == null) {
          _cdpMisses++;
          if (_cdpMisses == 5) {
            await appLog('session[$profileId]: no web.whatsapp.com DevTools target yet after ~10s '
                '(window found=${window.hasWindow})');
          }
          return;
        }
        _cdpMisses = 0;
      }
      final s = await c.pageState();
      if (s == null) {
        _dropCdp();
        return;
      }
      final ins = await c.frameInsets();
      if (ins != null) window.fallbackInsets = FrameInsets(ins[0], ins[1], ins[2], ins[3]);
      if (s != page && !_disposed) {
        await appLog('session[$profileId]: page state -> $s');
        page = s;
        notifyListeners();
      }
    } finally {
      _polling = false;
    }
  }

  void _dropCdp() {
    final c = _cdp;
    _cdp = null;
    c?.dispose();
  }

  Future<void> reload() async {
    final c = _cdp;
    if (status == SessionStatus.running && c != null && !c.isClosed) {
      await c.reload();
    } else {
      await start();
    }
  }

  /// Closes the browser normally (saves the profile -> stays logged in).
  Future<void> close() async {
    final h = window.hwnd;
    final p = window.pid;
    window.pid = null;
    window.forget();
    _dropCdp();
    if (Platform.isWindows && h != null && isWindowAlive(h)) {
      postClose(h);
    } else if (p != null) {
      Process.killPid(p);
    }
    page = null;
    _setStatus(SessionStatus.closed);
  }

  /// Deletes this number's saved session -> fresh QR code.
  Future<void> resetSession() async {
    await close();
    final dir = Directory(_dir ?? await _profileDir());
    for (var i = 0; i < 30; i++) {
      try {
        if (await dir.exists()) await dir.delete(recursive: true);
        break;
      } catch (_) {
        // Browser still shutting down and holding files - wait a bit.
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    }
    await dir.create(recursive: true);
    await start();
  }

  /// Stops polling/docking. The notifier itself stays usable so widgets
  /// still listening to it can unsubscribe safely.
  void _shutdown() {
    _disposed = true;
    _poll?.cancel();
    _dropCdp();
    WindowDockEngine.instance.unregister(window);
  }

  @override
  void dispose() {
    _shutdown();
    super.dispose();
  }

  // ---------------------------------------------------------------- helpers

  Future<String> _profileDir() async {
    var base = (await getApplicationSupportDirectory()).path;
    // Non-ASCII user names (e.g. Arabic) can break browser profile paths.
    if (Platform.isWindows && base.runes.any((r) => r > 127)) {
      final pub = Platform.environment['PUBLIC'] ?? r'C:\Users\Public';
      base = '$pub${Platform.pathSeparator}WhatsAppManager';
    }
    final safe = 'WhatsAppManager/profiles/$profileId'.replaceAll(RegExp(r'[^A-Za-z0-9_\-/\\]'), '_');
    final full = '$base/$safe'.replaceAll(RegExp(r'[\\/]+'), Platform.pathSeparator);
    final dir = Directory(full);
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir.path;
  }

  /// DevTools port of a browser already running on this profile, if any.
  /// Chromium writes it to `<user-data-dir>/DevToolsActivePort`.
  Future<int?> _runningDevToolsPort() async {
    final dir = _dir;
    if (dir == null) return null;
    try {
      final f = File('$dir${Platform.pathSeparator}DevToolsActivePort');
      if (!await f.exists()) return null;
      final port = int.tryParse((await f.readAsLines()).first.trim());
      if (port == null) return null;
      return await CdpClient.isAlive(port) ? port : null;
    } catch (_) {
      return null;
    }
  }

  static Future<int> _freePort() async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    return port;
  }

  static String? _findBrowserExecutable() {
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
}

/// Owns every [BrowserSession] for the lifetime of the app.
class BrowserSessionManager {
  BrowserSessionManager._();
  static final instance = BrowserSessionManager._();

  final _sessions = <String, BrowserSession>{};
  AppLifecycleListener? _lifecycle;

  /// Call once after `WidgetsFlutterBinding.ensureInitialized()`: closes all
  /// browser windows cleanly when the app's own window is closed.
  void init() {
    _lifecycle ??= AppLifecycleListener(
      onExitRequested: () async {
        await closeAll();
        return AppExitResponse.exit;
      },
    );
  }

  /// The session for [profileId], launching its browser the first time.
  ///
  /// When several numbers are obtained in the same moment (opening the grid
  /// with multiple numbers not yet started), their actual process launches
  /// are staggered a bit instead of firing all at once: cold-starting many
  /// full browser processes together can starve each other of CPU/disk long
  /// enough that window-finding looks stuck, which this avoids up front.
  BrowserSession obtain(String profileId, {String url = 'https://web.whatsapp.com'}) {
    final existing = _sessions[profileId];
    if (existing != null) return existing;
    final starting = _sessions.values.where((x) => x.status == SessionStatus.starting).length;
    final s = BrowserSession._(profileId, url);
    _sessions[profileId] = s;
    WindowDockEngine.instance.register(s.window);
    if (starting == 0) {
      s.start();
    } else {
      final delay = Duration(milliseconds: 450 * starting.clamp(0, 6));
      Future<void>.delayed(delay, () {
        if (!s._disposed) s.start();
      });
    }
    return s;
  }

  BrowserSession? peek(String profileId) => _sessions[profileId];

  bool _pidTakenByOther(int pid, BrowserSession me) =>
      _sessions.values.any((s) => !identical(s, me) && s.window.pid == pid);

  /// Closes every browser (e.g. on logout or app exit).
  Future<void> closeAll() async {
    final all = _sessions.values.toList();
    _sessions.clear();
    for (final s in all) {
      try {
        await s.close();
      } catch (_) {}
      s._shutdown();
    }
  }
}
