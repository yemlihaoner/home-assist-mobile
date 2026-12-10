import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:home_assist_mobile/core/app_theme.dart';
import 'package:home_assist_mobile/features/auth/auth_controller.dart';
import 'package:home_assist_mobile/features/auth/auth_screen.dart';
import 'package:home_assist_mobile/features/dashboard/dashboard_screen.dart';

void main() {
  runApp(const ProviderScope(child: HomeAssistApp()));
}

class HomeAssistApp extends ConsumerStatefulWidget {
  const HomeAssistApp({super.key});

  @override
  ConsumerState<HomeAssistApp> createState() => _HomeAssistAppState();
}

class _HomeAssistAppState extends ConsumerState<HomeAssistApp> {
  @override
  void initState() {
    super.initState();
    Future.microtask(
      () => ref.read(authControllerProvider.notifier).restoreSession(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authControllerProvider);
    return MaterialApp(
      title: 'Home Assist',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark(),
      home: auth.isAuthenticated ? const DashboardScreen() : const AuthScreen(),
    );
  }
}
