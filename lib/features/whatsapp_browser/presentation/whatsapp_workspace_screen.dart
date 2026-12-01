import 'package:flutter/material.dart';
import '../../../core/network/cdp_client.dart';
import '../../subscription/presentation/customer_dashboard.dart' show SlotView;
import '../data/browser_session.dart';
import 'docked_browser_pane.dart';

/// All enabled numbers on one screen, open at once. Every number is its own
/// real browser process (crash-isolated, own profile/session), but each
/// window is glued onto its tile in this grid, so together they read as one
/// page of this app:
/// - the grid always fills the window exactly (no scrolling); making the app
///   smaller/bigger shrinks/grows every tile, and each window follows its
///   tile live;
/// - the column count adapts to the window shape;
/// - double-click a tile header (or the expand button) to focus one number
///   full-size, and back.
///
/// This is the only workspace screen: there is no per-number tab/rail, so
/// every authorized number stays visible (and connected) by default, with
/// the option to zoom into one.
class WhatsAppWorkspace extends StatefulWidget {
  const WhatsAppWorkspace({super.key, required this.slots, this.initialFocusProfileId});
  final List<SlotView> slots;

  /// If set, the number with this `profileId` opens already focused instead
  /// of the grid (e.g. the customer picked one number's "Open" button).
  final String? initialFocusProfileId;

  @override
  State<WhatsAppWorkspace> createState() => _WhatsAppWorkspaceState();
}

class _WhatsAppWorkspaceState extends State<WhatsAppWorkspace> {
  late final List<SlotView> _enabled = widget.slots.where((s) => s.enabled).toList();
  late int? _focused = switch (widget.initialFocusProfileId) {
    final id? => _indexOrNull(_enabled, id),
    null => null,
  };

  static int? _indexOrNull(List<SlotView> list, String profileId) {
    final i = list.indexWhere((s) => s.profileId == profileId);
    return i == -1 ? null : i;
  }

  static const _gap = 6.0;
  static const _headerH = 34.0;

  /// Picks the column count that gives the biggest usable tiles, preferring
  /// tiles a bit wider than tall (WhatsApp Web's layout likes width).
  int _bestColumns(int n, double w, double h) {
    var best = 1;
    var bestScore = -1.0;
    for (var cols = 1; cols <= n; cols++) {
      final rows = (n / cols).ceil();
      final cw = (w - _gap * (cols - 1)) / cols;
      final ch = (h - _gap * (rows - 1)) / rows - _headerH;
      if (cw <= 0 || ch <= 0) continue;
      final score = cw < ch * 1.4 ? cw : ch * 1.4;
      if (score > bestScore) {
        bestScore = score;
        best = cols;
      }
    }
    return best;
  }

  void _toggleFocus(int i) => setState(() => _focused = _focused == i ? null : i);

  Future<void> _reset(SlotView slot) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Reset "${slot.name}"?'),
        content: const Text('The number will be logged out of this app and a new QR code will be shown.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Reset')),
        ],
      ),
    );
    if (ok == true) await BrowserSessionManager.instance.obtain(slot.profileId).resetSession();
  }

  @override
  Widget build(BuildContext context) {
    final f = _focused;
    return Scaffold(
      appBar: AppBar(
        title: Text(f != null ? _enabled[f].name : '${_enabled.length} WhatsApp number(s)'),
        actions: [
          if (f != null)
            IconButton(
              tooltip: 'Back to grid',
              icon: const Icon(Icons.grid_view),
              onPressed: () => setState(() => _focused = null),
            ),
        ],
      ),
      body: _enabled.isEmpty
          ? const Center(child: Text('No enabled WhatsApp numbers on this license.'))
          : Padding(
              padding: const EdgeInsets.all(_gap),
              child: f != null ? _tile(f) : LayoutBuilder(builder: (ctx, c) => _grid(c)),
            ),
    );
  }

  Widget _grid(BoxConstraints c) {
    final n = _enabled.length;
    final cols = _bestColumns(n, c.maxWidth, c.maxHeight);
    final rows = (n / cols).ceil();
    return Column(
      children: [
        for (var r = 0; r < rows; r++) ...[
          if (r > 0) const SizedBox(height: _gap),
          Expanded(
            child: Row(
              children: [
                for (var col = 0; col < cols; col++) ...[
                  if (col > 0) const SizedBox(width: _gap),
                  Expanded(
                    child: (r * cols + col) < n ? _tile(r * cols + col) : const SizedBox.shrink(),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _tile(int i) {
    final slot = _enabled[i];
    final focused = _focused == i;
    return Material(
      key: ValueKey('tile-${slot.profileId}'),
      elevation: 1,
      borderRadius: BorderRadius.circular(8),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            onDoubleTap: () => _toggleFocus(i),
            child: SizedBox(
              height: _headerH,
              child: _TileHeader(
                slot: slot,
                focused: focused,
                onFocus: () => _toggleFocus(i),
                onReset: () => _reset(slot),
              ),
            ),
          ),
          Expanded(child: DockedBrowserPane(profileId: slot.profileId)),
        ],
      ),
    );
  }
}

class _TileHeader extends StatelessWidget {
  const _TileHeader({required this.slot, required this.focused, required this.onFocus, required this.onReset});
  final SlotView slot;
  final bool focused;
  final VoidCallback onFocus;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final session = BrowserSessionManager.instance.obtain(slot.profileId);
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        final (color, tip) = switch ((session.status, session.page)) {
          (SessionStatus.running, WaPageState.connected) => (Colors.green, 'Connected'),
          (SessionStatus.running, WaPageState.qr) => (Colors.orange, 'Waiting for QR scan'),
          (SessionStatus.running, _) => (Colors.blueGrey, 'Loading'),
          (SessionStatus.starting, _) => (Colors.blueGrey, 'Starting'),
          (SessionStatus.closed, _) => (Colors.grey, 'Closed'),
          _ => (Colors.red, 'Error'),
        };
        const small = BoxConstraints.tightFor(width: 30, height: 30);
        return Padding(
          padding: const EdgeInsets.only(left: 10, right: 2),
          child: Row(
            children: [
              Tooltip(
                message: tip,
                child: Container(width: 10, height: 10, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(slot.name, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleSmall),
              ),
              IconButton(
                tooltip: 'Reload',
                constraints: small,
                padding: EdgeInsets.zero,
                iconSize: 18,
                icon: const Icon(Icons.refresh),
                onPressed: session.reload,
              ),
              IconButton(
                tooltip: 'Reset session (new QR)',
                constraints: small,
                padding: EdgeInsets.zero,
                iconSize: 18,
                icon: const Icon(Icons.qr_code_2),
                onPressed: onReset,
              ),
              IconButton(
                tooltip: focused ? 'Back to grid' : 'Focus this number',
                constraints: small,
                padding: EdgeInsets.zero,
                iconSize: 18,
                icon: Icon(focused ? Icons.close_fullscreen : Icons.open_in_full),
                onPressed: onFocus,
              ),
            ],
          ),
        );
      },
    );
  }
}
