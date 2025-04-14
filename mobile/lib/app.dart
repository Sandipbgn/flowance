import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'core/constants/app_theme.dart';
import 'core/routes/app_router.dart';
import 'core/services/auth_service.dart';

class FlowanceApp extends StatelessWidget {
  const FlowanceApp({super.key});

  @override
  Widget build(BuildContext context) {
    final authService = Provider.of<AuthService>(context);

    return MaterialApp(
      title: 'Flowance',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: ThemeMode.system,
      initialRoute:
          authService.isAuthenticated ? AppRoutes.home : AppRoutes.login,
      onGenerateRoute: AppRouter.onGenerateRoute,
    );
  }
}
