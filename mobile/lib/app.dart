import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'core/constants/app_theme.dart';
import 'core/routes/app_router.dart';
import 'core/services/auth_service.dart';
import 'core/services/preferences_service.dart';
import 'widgets/app_lock_gate.dart';

class FlowanceApp extends StatelessWidget {
  const FlowanceApp({super.key});

  @override
  Widget build(BuildContext context) {
    final authService = Provider.of<AuthService>(context);
    final prefs = Provider.of<PreferencesService>(context);

    return MaterialApp(
      title: 'Flowance',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: prefs.themeMode,
      initialRoute:
          authService.isAuthenticated ? AppRoutes.home : AppRoutes.login,
      builder: (context, child) => AppLockGate(child: child ?? const SizedBox.shrink()),
      onGenerateRoute: AppRouter.onGenerateRoute,
      // Only the initial route; the default also builds a bogus '/' route under it.
      onGenerateInitialRoutes: (name) =>
          [AppRouter.onGenerateRoute(RouteSettings(name: name))],
    );
  }
}
