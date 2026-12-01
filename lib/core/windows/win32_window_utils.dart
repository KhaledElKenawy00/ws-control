import 'dart:ffi';
import 'dart:io';
import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

/// Integer rectangle in physical screen pixels (Win32 coordinates).
class IRect {
  const IRect(this.left, this.top, this.right, this.bottom);
  const IRect.ltwh(int l, int t, int w, int h) : this(l, t, l + w, t + h);

  final int left, top, right, bottom;
  int get width => right - left;
  int get height => bottom - top;
  bool get isEmpty => width <= 0 || height <= 0;

  IRect intersect(IRect o) {
    final l = left > o.left ? left : o.left;
    final t = top > o.top ? top : o.top;
    final r = right < o.right ? right : o.right;
    final b = bottom < o.bottom ? bottom : o.bottom;
    return (r <= l || b <= t) ? const IRect(0, 0, 0, 0) : IRect(l, t, r, b);
  }

  IRect translate(int dx, int dy) => IRect(left + dx, top + dy, right + dx, bottom + dy);

  @override
  bool operator ==(Object o) =>
      o is IRect && o.left == left && o.top == top && o.right == right && o.bottom == bottom;
  @override
  int get hashCode => Object.hash(left, top, right, bottom);
  @override
  String toString() => 'IRect($left,$top ${width}x$height)';
}

/// Frame thickness between a browser's outer window edge and its web-content
/// area, in physical pixels. Used to push title bar/borders outside the
/// visible region so only the page itself shows inside our tile.
class FrameInsets {
  const FrameInsets(this.left, this.top, this.right, this.bottom);
  static const zero = FrameInsets(0, 0, 0, 0);
  final int left, top, right, bottom;
  @override
  bool operator ==(Object o) =>
      o is FrameInsets && o.left == left && o.top == top && o.right == right && o.bottom == bottom;
  @override
  int get hashCode => Object.hash(left, top, right, bottom);
}

HWND hwndOf(int address) => HWND(Pointer.fromAddress(address));

String windowClassName(int hwnd) {
  final buf = calloc<Uint16>(256);
  try {
    final n = GetClassName(hwndOf(hwnd), PWSTR(buf.cast<Utf16>()), 256).value;
    if (n <= 0) return '';
    return String.fromCharCodes(buf.asTypedList(n > 255 ? 255 : n));
  } finally {
    calloc.free(buf);
  }
}

int windowPid(int hwnd) {
  final p = calloc<Uint32>();
  try {
    GetWindowThreadProcessId(hwndOf(hwnd), p);
    return p.value;
  } finally {
    calloc.free(p);
  }
}

bool isWindowAlive(int hwnd) => hwnd != 0 && IsWindow(hwndOf(hwnd));

IRect? windowRect(int hwnd) {
  final r = calloc<RECT>();
  try {
    if (!GetWindowRect(hwndOf(hwnd), r).value) return null;
    return IRect(r.ref.left, r.ref.top, r.ref.right, r.ref.bottom);
  } finally {
    calloc.free(r);
  }
}

/// Client area of [hwnd] in screen coordinates.
IRect? clientScreenRect(int hwnd) {
  final pt = calloc<POINT>();
  final r = calloc<RECT>();
  try {
    if (!ClientToScreen(hwndOf(hwnd), pt)) return null;
    if (!GetClientRect(hwndOf(hwnd), r).value) return null;
    return IRect.ltwh(pt.ref.x, pt.ref.y, r.ref.right, r.ref.bottom);
  } finally {
    calloc.free(pt);
    calloc.free(r);
  }
}

/// Region currently applied to [hwnd] (window coordinates), or null if none.
IRect? windowRegionBox(int hwnd) {
  final r = calloc<RECT>();
  try {
    final type = GetWindowRgnBox(hwndOf(hwnd), r);
    if (type == RGN_ERROR) return null;
    return IRect(r.ref.left, r.ref.top, r.ref.right, r.ref.bottom);
  } finally {
    calloc.free(r);
  }
}

/// Enumerates top-level windows (visible or not) and returns those accepted
/// by [test] (called with hwnd address and owning pid).
List<int> enumTopLevel(bool Function(int hwnd, int pid) test) {
  final out = <int>[];
  final pidPtr = calloc<Uint32>();
  final callback = NativeCallable<WNDENUMPROC>.isolateLocal(
    (Pointer h, int _) {
      GetWindowThreadProcessId(HWND(h), pidPtr);
      if (test(h.address, pidPtr.value)) out.add(h.address);
      return TRUE;
    },
    exceptionalReturn: TRUE,
  );
  try {
    EnumWindows(callback.nativeFunction, const LPARAM(0));
  } finally {
    callback.close();
    calloc.free(pidPtr);
  }
  return out;
}

List<int> enumChildren(int parent) {
  final out = <int>[];
  final callback = NativeCallable<WNDENUMPROC>.isolateLocal(
    (Pointer h, int _) {
      out.add(h.address);
      return TRUE;
    },
    exceptionalReturn: TRUE,
  );
  try {
    EnumChildWindows(hwndOf(parent), callback.nativeFunction, const LPARAM(0));
  } finally {
    callback.close();
  }
  return out;
}

int? _appHwnd;

/// This Flutter app's own top-level runner window.
int? findAppWindow() {
  if (!Platform.isWindows) return null;
  final cached = _appHwnd;
  if (cached != null && isWindowAlive(cached)) return cached;
  final me = pid;
  var mine = enumTopLevel((h, p) => p == me && windowClassName(h) == 'FLUTTER_RUNNER_WIN32_WINDOW');
  // Custom runner class name? Fall back to our visible, unowned window.
  if (mine.isEmpty) {
    mine = enumTopLevel((h, p) =>
        p == me && IsWindowVisible(hwndOf(h)) && GetWindow(hwndOf(h), GW_OWNER).value.address == 0);
  }
  _appHwnd = mine.isEmpty ? null : mine.first;
  return _appHwnd;
}

/// The main Chromium window (Edge/Chrome) owned by process [browserPid]:
/// class `Chrome_WidgetWin_1`, has a title, and either visible or already
/// owned by us (we may have hidden it ourselves). Picks the largest.
int? findBrowserWindow(int browserPid, {int? appHwnd}) {
  final candidates = enumTopLevel((h, p) {
    if (p != browserPid) return false;
    if (windowClassName(h) != 'Chrome_WidgetWin_1') return false;
    final owner = GetWindow(hwndOf(h), GW_OWNER).value.address;
    final ownedByUs = appHwnd != null && owner == appHwnd;
    if (!ownedByUs && (owner != 0 || !IsWindowVisible(hwndOf(h)))) return false;
    return GetWindowTextLength(hwndOf(h)).value > 0;
  });
  int? best;
  var bestArea = -1;
  for (final h in candidates) {
    final r = windowRect(h);
    if (r == null) continue;
    final area = r.width * r.height;
    if (area > bestArea) {
      bestArea = area;
      best = h;
    }
  }
  return best;
}

/// Chromium's content child window ("Chrome Legacy Window",
/// class `Chrome_RenderWidgetHostHWND`) - its rectangle is exactly where the
/// web page is drawn, which tells us how thick the browser's own frame is.
int? findContentChild(int browserHwnd) {
  int? best;
  var bestArea = 0;
  for (final h in enumChildren(browserHwnd)) {
    if (windowClassName(h) != 'Chrome_RenderWidgetHostHWND') continue;
    final r = windowRect(h);
    if (r == null) continue;
    final area = r.width * r.height;
    if (area > bestArea) {
      bestArea = area;
      best = h;
    }
  }
  return best;
}

const _frameStyles = 0x00C00000 /*WS_CAPTION*/ |
    0x00040000 /*WS_THICKFRAME*/ |
    0x00080000 /*WS_SYSMENU*/ |
    0x00020000 /*WS_MINIMIZEBOX*/ |
    0x00010000 /*WS_MAXIMIZEBOX*/;
const _exFrameStyles = 0x00000001 /*WS_EX_DLGMODALFRAME*/ |
    0x00000100 /*WS_EX_WINDOWEDGE*/ |
    0x00000200 /*WS_EX_CLIENTEDGE*/ |
    0x00040000 /*WS_EX_APPWINDOW*/;
const _exToolWindow = 0x00000080; // WS_EX_TOOLWINDOW

/// True if [hwnd] is already owned by [appHwnd] with frame & taskbar
/// button removed (browsers occasionally restore their own styles).
bool isPrepared(int hwnd, int appHwnd) {
  final h = hwndOf(hwnd);
  final owner = GetWindowLongPtr(h, GWLP_HWNDPARENT).value;
  final style = GetWindowLongPtr(h, GWL_STYLE).value;
  final ex = GetWindowLongPtr(h, GWL_EXSTYLE).value;
  return owner == appHwnd && (style & _frameStyles) == 0 && (ex & _exToolWindow) != 0 && (ex & _exFrameStyles) == 0;
}

/// Makes [hwnd] look and behave like a pane of [appHwnd] while staying its
/// own process:
/// - owned by our window -> always stacked just above it (never above other
///   apps), minimized/restored together, no own taskbar button;
/// - title bar / resize border / system buttons removed.
void prepareDockedWindow(int hwnd, int appHwnd) {
  final h = hwndOf(hwnd);
  SetWindowLongPtr(h, GWLP_HWNDPARENT, appHwnd);
  final style = GetWindowLongPtr(h, GWL_STYLE).value;
  SetWindowLongPtr(h, GWL_STYLE, style & ~_frameStyles);
  final ex = GetWindowLongPtr(h, GWL_EXSTYLE).value;
  SetWindowLongPtr(h, GWL_EXSTYLE, (ex & ~_exFrameStyles) | _exToolWindow);
  SetWindowPos(
    h,
    null,
    0,
    0,
    0,
    0,
    SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED | SWP_ASYNCWINDOWPOS,
  );
}

/// Moves/resizes without activating and without waiting for the browser's
/// UI thread (SWP_ASYNCWINDOWPOS) - a hung browser can never freeze us.
void moveWindowAsync(int hwnd, IRect r) {
  SetWindowPos(
    hwndOf(hwnd),
    null,
    r.left,
    r.top,
    r.width,
    r.height,
    SWP_NOZORDER | SWP_NOOWNERZORDER | SWP_NOACTIVATE | SWP_ASYNCWINDOWPOS,
  );
}

/// Clips what's visible of [hwnd] to [r] (window-relative coordinates).
/// Hides the title bar/borders we pushed outside the tile, and anything a
/// browser draws beyond its tile when it refuses to shrink below its own
/// minimum size.
void setWindowClip(int hwnd, IRect r) {
  final rgn = CreateRectRgn(r.left, r.top, r.right, r.bottom);
  // On success the system owns the region; free it only on failure.
  if (SetWindowRgn(hwndOf(hwnd), rgn, true) == 0) DeleteObject(HGDIOBJ(rgn));
}

void showNoActivate(int hwnd) => ShowWindowAsync(hwndOf(hwnd), SW_SHOWNOACTIVATE);
void hideWindow(int hwnd) => ShowWindowAsync(hwndOf(hwnd), SW_HIDE);
void restoreWindow(int hwnd) => ShowWindowAsync(hwndOf(hwnd), SW_RESTORE);
bool isMinimized(int hwnd) => IsIconic(hwndOf(hwnd));
bool isMaximized(int hwnd) => IsZoomed(hwndOf(hwnd));
bool isVisible(int hwnd) => IsWindowVisible(hwndOf(hwnd));

/// Asks the window to close normally (like clicking X) - the browser saves
/// its profile (cookies = WhatsApp login) and exits cleanly.
void postClose(int hwnd) => PostMessage(hwndOf(hwnd), WM_CLOSE, const WPARAM(0), const LPARAM(0));
