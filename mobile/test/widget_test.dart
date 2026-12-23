import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flowance/app.dart';
import 'package:flowance/core/services/api_client.dart';
import 'package:flowance/core/services/app_lock_service.dart';
import 'package:flowance/core/services/auth_service.dart';
import 'package:flowance/core/services/finance_api.dart';
import 'package:flowance/core/services/preferences_service.dart';

void main() {
  testWidgets('App launches to the splash screen', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final auth = AuthService();
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthService>.value(value: auth),
        ChangeNotifierProvider(create: (_) => AppLockService(supportCheck: () async => false)),
        ChangeNotifierProvider(
            create: (_) => PreferencesService(FinanceApi(ApiClient(auth)))),
      ],
      child: const FlowanceApp(),
    ));
    expect(find.byType(MaterialApp), findsOneWidget);
    await tester.pump();
  });
}
