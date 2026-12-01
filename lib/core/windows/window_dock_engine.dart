import 'dart:async';
import 'dart:io';
import '../utils/app_log.dart';
import 'win32_window_utils.dart';

/// Where a docked window should sit right now, in physical screen pixels.
class DockPlacement {
  const DockPlacement({required this.target, required this.clip});

  /// Rectangle the web page itself must exactly cover (the tile).
  final IRect target;

  /// Part of the screen the window may be visible in (tile ∩ app client
  /// area). Anything outside is clipped away with a window region.
  final IRect clip;
}

/// Something on screen (a Flutter tile) that can host a [DockedWindow].
abstract class DockHost {
  /// Placement for this tick, or null if the host is not showing now
  /// (route covered by a dialog/another page, tab hidden, not laid out...).
  DockPlacement? placement(IRect appClientArea);
}

/// One external browser window that gets glued onto a Flutter tile.
/// Holds per-window Win32 state; [WindowDockEngine] drives it every tick.
class DockedWindow {
  DockedWindow(this.debugName);
  final String debugName;

  /// Process that owns the browser window. Set by the session after launch.
  int? pid;

  /// Frame size measured via DevTools, used only if Chromium's content child
  /// window can't be found to measure it natively.
  FrameInsets fallbackInsets = FrameInsets.zero;

  /// Called once the real window is found, and when it disappears (user
  /// pressed Alt+F4, browser crashed...).
  void Function()? onWindowFound;
  void Function()? onWindowLost;

  int? _hwnd;
  int? _content;
  bool _prepared = false;
  bool? _shown;
  IRect? _lastWin;
  IRect? _lastClip;
  FrameInsets _insets = FrameInsets.zero;
  FrameInsets? _candidateInsets;
  int _tick = 0;
  DateTime _nextSearch = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime? _missingSince;
  bool _hadWindow = false;

  int? get hwnd => _hwnd;
  bool get hasWindow => _hwnd != null;

  /// Drop everything known about the current window (e.g. before relaunch).
  void forget() {
    _hwnd = null;
    _content = null;
    _prepared = false;
    _shown = null;
    _lastWin = null;
    _lastClip = null;
    _insets = FrameInsets.zero;
    _candidateInsets = null;
    _missingSince = null;
    _hadWindow = false;
    _nextSearch = DateTime.fromMillisecondsSinceEpoch(0);
  }

  void _sync(int app, DockPlacement? placement, {required bool appMinimized}) {
    _tick++;
    final p = pid;
    if (p == null) return;

    var h = _hwnd;
    if (h != null && (!isWindowAlive(h) || windowPid(h) != p)) {
      appLog('dock[$debugName]: window $h went away');
      final had = _hadWindow;
      forget();
      _hadWindow = had;
      h = null;
    }

    if (h == null) {
      final now = DateTime.now();
      if (now.isBefore(_nextSearch)) return;
      _nextSearch = now.add(const Duration(milliseconds: 400));
      h = findBrowserWindow(p, appHwnd: app);
      if (h == null) {
        if (_hadWindow) {
          _missingSince ??= now;
          if (now.difference(_missingSince!) > const Duration(seconds: 2)) {
            _hadWindow = false;
            _missingSince = null;
            onWindowLost?.call();
          }
        }
        return;
      }
      _hwnd = h;
      _hadWindow = true;
      _missingSince = null;
      _shown = isVisible(h);
      appLog('dock[$debugName]: found window $h for pid=$p');
      onWindowFound?.call();
    }

    // While our app is minimized Windows already hides owned windows.
    if (appMinimized) return;

    // Own + strip frame once, then re-verify now and then: browsers
    // sometimes restore their own styles (theme change, DPI change...).
    if (!_prepared || _tick % 30 == 0) {
      if (!isPrepared(h, app)) {
        if (_shown != false) hideWindow(h); // refreshes taskbar button state
        _shown = false;
        prepareDockedWindow(h, app);
        _lastWin = null;
        _lastClip = null;
      }
      _prepared = true;
    }

    if (placement == null) {
      if (_shown != false) {
        hideWindow(h);
        _shown = false;
      }
      return;
    }

    if (isMinimized(h) || isMaximized(h)) {
      restoreWindow(h);
      _lastWin = null;
    }

    _updateInsets(h);
    final t = placement.target;
    final ins = _insets;
    final win = IRect(t.left - ins.left, t.top - ins.top, t.right + ins.right, t.bottom + ins.bottom);

    final visible = placement.clip.intersect(t);
    if (visible.isEmpty) {
      if (_shown != false) {
        hideWindow(h);
        _shown = false;
      }
      return;
    }

    if (win != _lastWin) {
      moveWindowAsync(h, win);
      _lastWin = win;
    }

    // Clip to the tile (in window-relative coords). Re-check every tick:
    // Chromium resets the region itself after some resizes.
    final clip = visible.translate(-win.left, -win.top);
    if (clip != _lastClip || windowRegionBox(h) != clip) {
      setWindowClip(h, clip);
      _lastClip = clip;
    }

    if (_shown != true) {
      showNoActivate(h);
      _shown = true;
    }
  }

  /// Frame = offset of Chromium's content child from the window's corner.
  /// Only left/top are read from the child (it moves together with its
  /// parent, so those are always consistent); right/bottom borders are
  /// assumed symmetric to the left one, which avoids jitter while the
  /// browser is still re-laying-out after a resize.
  void _updateInsets(int h) {
    FrameInsets measured = fallbackInsets;
    var c = _content;
    if (c != null && !isWindowAlive(c)) c = _content = null;
    if (c == null && _tick % 15 == 0) c = _content = findContentChild(h);
    if (c != null) {
      final wr = windowRect(h);
      final cr = windowRect(c);
      if (wr != null && cr != null && cr.width > 40 && cr.height > 40) {
        final l = (cr.left - wr.left).clamp(0, 40).toInt();
        final t = (cr.top - wr.top).clamp(0, 120).toInt();
        measured = FrameInsets(l, t, l, l);
      }
    }
    if (measured == _insets) {
      _candidateInsets = null;
    } else if (measured == _candidateInsets) {
      _insets = measured; // same value two ticks in a row -> accept
      _candidateInsets = null;
    } else {
      _candidateInsets = measured;
    }
  }
}

/// Keeps every [DockedWindow] glued to its [DockHost] tile, ~60 times a
/// second. Cheap per tick: window handles are cached, and Win32 move/clip
/// calls are only issued when something actually changed. Moves are async,
/// so a frozen browser can never freeze this app.
class WindowDockEngine {
  WindowDockEngine._();
  static final instance = WindowDockEngine._();

  static const tickInterval = Duration(milliseconds: 16);

  final _windows = <DockedWindow>{};
  final _hosts = <DockedWindow, List<DockHost>>{};
  Timer? _timer;
  final _loggedErrors = <String>{};

  void register(DockedWindow w) {
    if (!Platform.isWindows) return;
    _windows.add(w);
    _timer ??= Timer.periodic(tickInterval, (_) => _tickAll());
  }

  void unregister(DockedWindow w) {
    _windows.remove(w);
    _hosts.remove(w);
    if (_windows.isEmpty) {
      _timer?.cancel();
      _timer = null;
    }
  }

  void attachHost(DockedWindow w, DockHost host) {
    final list = _hosts.putIfAbsent(w, () => []);
    if (!list.contains(host)) list.add(host);
  }

  void detachHost(DockedWindow w, DockHost host) {
    _hosts[w]?.remove(host);
  }

  void _tickAll() {
    final app = findAppWindow();
    if (app == null) return;
    final area = clientScreenRect(app);
    if (area == null) return;
    final minimized = isMinimized(app);

    for (final w in _windows.toList()) {
      try {
        DockPlacement? placement;
        if (!minimized) {
          final hosts = _hosts[w];
          if (hosts != null) {
            // Most recently attached host first (top-most route).
            for (final host in hosts.reversed) {
              placement = host.placement(area);
              if (placement != null) break;
            }
          }
        }
        w._sync(app, placement, appMinimized: minimized);
      } catch (e, st) {
        final key = '${w.debugName}:$e';
        if (_loggedErrors.add(key)) appLog('dock[${w.debugName}] error: $e\n$st');
      }
    }
  }
}
