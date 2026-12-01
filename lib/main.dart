import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'app/app.dart';

// SECURITY: never keep DB passwords / access tokens / master keys in source.
// Supabase URL + publishable key live in core/constants/app_constants.dart.

Future<void> _log(String text) async {
  try {
    final dir = await getApplicationSupportDirectory();
    await File('${dir.path}${Platform.pathSeparator}error.log')
        .writeAsString('${DateTime.now().toIso8601String()}  $text\n', mode: FileMode.append);
  } catch (_) {}
}

void main() {
  runZonedGuarded(() {
    WidgetsFlutterBinding.ensureInitialized();
    FlutterError.onError = (d) {
      FlutterError.presentError(d);
      _log('FlutterError: ${d.exceptionAsString()}\n${d.stack}');
    };
    runApp(const ProviderScope(child: WhatsAppManagerApp()));
  }, (e, st) => _log('Uncaught: $e\n$st'));
}
