import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'app/app.dart';
import 'core/utils/app_log.dart';

// SECURITY: never keep DB passwords / access tokens / master keys in source.
// Supabase URL + publishable key live in core/constants/app_constants.dart.

void main() {
  runZonedGuarded(() {
    WidgetsFlutterBinding.ensureInitialized();
    FlutterError.onError = (d) {
      FlutterError.presentError(d);
      appLog('FlutterError: ${d.exceptionAsString()}\n${d.stack}');
    };
    runApp(const ProviderScope(child: WhatsAppManagerApp()));
  }, (e, st) => appLog('Uncaught: $e\n$st'));
}
