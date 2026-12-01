import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;
import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';
import 'app_log.dart';

/// Arranges the top-level windows owned by [pids] into a grid covering the
/// primary monitor's work area, so several external WhatsApp Web windows
/// (one real browser process per number, launched separately so a crash in
/// one can never take this app or the others down) show up together on one
/// screen instead of stacked on top of each other.
Future<void> tileWindowsByPid(
  List<int> pids, {
  Duration timeout = const Duration(seconds: 15),
}) async {
  if (!Platform.isWindows || pids.isEmpty) return;

  final wanted = pids.toSet();
  final deadline = DateTime.now().add(timeout);
  final byPid = <int, int>{}; // pid -> hwnd address

  while (byPid.length < wanted.length && DateTime.now().isBefore(deadline)) {
    final remaining = wanted.difference(byPid.keys.toSet());
    byPid.addAll(_findTopLevelWindows(remaining));
    if (byPid.length < wanted.length) {
      await Future.delayed(const Duration(milliseconds: 300));
    }
  }

  final hwndAddresses = byPid.values.toList();
  if (hwndAddresses.isEmpty) {
    await appLog('tileWindowsByPid: no windows found for pids=$pids');
    return;
  }

  final area = _workArea();
  final cols = math.sqrt(hwndAddresses.length).ceil();
  final rows = (hwndAddresses.length / cols).ceil();
  final cellW = (area.right - area.left) ~/ cols;
  final cellH = (area.bottom - area.top) ~/ rows;

  for (var i = 0; i < hwndAddresses.length; i++) {
    final hwnd = HWND(Pointer.fromAddress(hwndAddresses[i]));
    final col = i % cols;
    final row = i ~/ cols;
    final x = area.left + col * cellW;
    final y = area.top + row * cellH;
    ShowWindow(hwnd, SW_RESTORE);
    SetWindowPos(hwnd, null, x, y, cellW, cellH, SWP_NOZORDER | SWP_SHOWWINDOW);
  }
  await appLog('tileWindowsByPid: tiled ${hwndAddresses.length} window(s) in a ${cols}x$rows grid');
}

/// Finds the top-level window owned by process [pid], if any.
int? findWindowByPid(int pid) {
  if (!Platform.isWindows) return null;
  return _findTopLevelWindows({pid})[pid];
}

bool _loggedNoOwnWindow = false;

/// Screen-space origin and size of this app's own window client area (the
/// part under the title bar), used to translate a widget's on-screen
/// position into the coordinates [SetWindowPos] needs for another window.
({int x, int y, int width, int height})? appWindowScreenRect() {
  if (!Platform.isWindows) return null;
  final hwndAddr = findWindowByPid(pid); // dart:io's current-process pid
  if (hwndAddr == null) {
    if (!_loggedNoOwnWindow) {
      _loggedNoOwnWindow = true;
      appLog('appWindowScreenRect: could not find this app\'s own window (pid=$pid)');
    }
    return null;
  }
  final hwnd = HWND(Pointer.fromAddress(hwndAddr));

  final point = calloc<POINT>();
  final rect = calloc<RECT>();
  try {
    point.ref.x = 0;
    point.ref.y = 0;
    if (!ClientToScreen(hwnd, point)) return null;
    if (!GetClientRect(hwnd, rect).value) return null;
    return (x: point.ref.x, y: point.ref.y, width: rect.ref.right, height: rect.ref.bottom);
  } finally {
    calloc.free(point);
    calloc.free(rect);
  }
}

final _loggedDockedPids = <int>{};
final _loggedMissingPids = <int>{};

/// Moves/resizes the window owned by process [pid] to the given screen
/// rectangle and raises it above this app's own window, so it reads as a
/// "docked" pane of this app even though it's really a separate process.
void dockWindowByPid(int pid, {required int x, required int y, required int width, required int height}) {
  if (!Platform.isWindows) return;
  final hwndAddr = findWindowByPid(pid);
  if (hwndAddr == null) {
    if (_loggedMissingPids.add(pid)) {
      appLog('dockWindowByPid: no window found yet for pid=$pid');
    }
    return;
  }
  final hwnd = HWND(Pointer.fromAddress(hwndAddr));
  ShowWindow(hwnd, SW_RESTORE);
  SetWindowPos(hwnd, HWND_TOP, x, y, width, height, SWP_SHOWWINDOW);
  if (_loggedDockedPids.add(pid)) {
    appLog('dockWindowByPid: pid=$pid docked at x=$x y=$y width=$width height=$height');
  }
}

Map<int, int> _findTopLevelWindows(Set<int> wantedPids) {
  final found = <int, int>{};
  if (wantedPids.isEmpty) return found;

  final pidPtr = calloc<Uint32>();
  late final NativeCallable<WNDENUMPROC> callback;
  callback = NativeCallable<WNDENUMPROC>.isolateLocal(
    (Pointer hwndPtr, int lParam) {
      final hwnd = HWND(hwndPtr);
      if (!IsWindowVisible(hwnd)) return TRUE;
      if (GetWindow(hwnd, GW_OWNER).value.address != 0) return TRUE; // not top-level
      GetWindowThreadProcessId(hwnd, pidPtr);
      final pid = pidPtr.value;
      if (wantedPids.contains(pid)) found[pid] = hwndPtr.address;
      return TRUE; // keep enumerating
    },
    exceptionalReturn: TRUE,
  );
  try {
    EnumWindows(callback.nativeFunction, const LPARAM(0));
  } finally {
    callback.close();
    calloc.free(pidPtr);
  }
  return found;
}

({int left, int top, int right, int bottom}) _workArea() {
  final rect = calloc<RECT>();
  try {
    final ok = SystemParametersInfo(
      SPI_GETWORKAREA,
      0,
      rect,
      const SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS(0),
    ).value;
    if (ok) {
      return (left: rect.ref.left, top: rect.ref.top, right: rect.ref.right, bottom: rect.ref.bottom);
    }
  } finally {
    calloc.free(rect);
  }
  // Fallback: full primary monitor size (taskbar not excluded).
  return (left: 0, top: 0, right: GetSystemMetrics(SM_CXSCREEN), bottom: GetSystemMetrics(SM_CYSCREEN));
}
