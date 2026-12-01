import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'app/app.dart';

// SECURITY: never keep DB passwords / access tokens / master keys in source.
// Supabase URL + publishable key live in core/constants/app_constants.dart.

void main() {
  runApp(const ProviderScope(child: WhatsAppManagerApp()));
}
