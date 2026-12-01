import 'dart:io';
import 'package:path_provider/path_provider.dart';

/// Appends a line to `error.log` in the app support directory.
/// Used to leave breadcrumbs around native calls (e.g. WebView2 creation)
/// that can crash the process before Dart's own error handlers ever run.
Future<void> appLog(String text) async {
  try {
    final dir = await getApplicationSupportDirectory();
    await File('${dir.path}${Platform.pathSeparator}error.log')
        .writeAsString('${DateTime.now().toIso8601String()}  $text\n', mode: FileMode.append);
  } catch (_) {}
}
