import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../core/auth_state.dart';
import '../features/activation/presentation/activation_screen.dart';
import '../features/subscription/presentation/customer_dashboard.dart';
import '../features/super_admin/presentation/admin_dashboard.dart';
import '../features/super_admin/presentation/admin_login_screen.dart';

final routerProvider = Provider<GoRouter>((ref) {
  final auth = ref.watch(authControllerProvider);
  return GoRouter(
    initialLocation: '/activation',
    redirect: (context, state) {
      final loc = state.matchedLocation;
      final isAuth = auth.isAuthenticated;
      if (!isAuth) {
        if (loc == '/admin') return null;
        if (loc == '/activation') return null;
        return '/activation';
      }
      if (auth.isAdmin) {
        if (loc.startsWith('/customer') || loc == '/activation') return '/admin/dashboard';
      } else {
        if (loc.startsWith('/admin') || loc == '/activation') return '/customer/dashboard';
      }
      return null;
    },
    routes: [
      GoRoute(path: '/activation', builder: (_, __) => const ActivationScreen()),
      GoRoute(path: '/admin', builder: (_, __) => const AdminLoginScreen()),
      GoRoute(path: '/admin/dashboard', builder: (_, __) => const AdminDashboard()),
      GoRoute(path: '/customer/dashboard', builder: (_, __) => const CustomerDashboard()),
    ],
  );
});

class AdminDashboardPlaceholder extends StatelessWidget {
  const AdminDashboardPlaceholder({super.key});
  @override
  Widget build(BuildContext context) => const Scaffold(body: Center(child: Text('Admin Dashboard (coming)')));
}

class CustomerDashboardPlaceholder extends StatelessWidget {
  const CustomerDashboardPlaceholder({super.key});
  @override
  Widget build(BuildContext context) => const Scaffold(body: Center(child: Text('Customer Dashboard (coming)')));
}
