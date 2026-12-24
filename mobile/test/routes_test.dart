import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowance/core/routes/app_router.dart';

void main() {
  // Every route the app navigates to must resolve to a real screen, never the
  // "Page not found" fallback (which is a plain Scaffold).
  testWidgets('all named routes resolve to a screen', (tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (c) {
      ctx = c;
      return const SizedBox();
    })));

    Widget build(String name, [Object? args]) {
      final route = AppRouter.onGenerateRoute(RouteSettings(name: name, arguments: args));
      if (route is ModalBottomSheetRoute) return ((route.builder(ctx) as FractionallySizedBox).child as ClipRRect).child!; // add form sheet
      return (route as MaterialPageRoute).builder(ctx);
    }

    final names = <String>[
      AppRoutes.splash, AppRoutes.login, AppRoutes.register, AppRoutes.home,
      AppRoutes.budget, AppRoutes.createBudget, AppRoutes.expenses,
      AppRoutes.addExpense, AppRoutes.editExpense, AppRoutes.insights,
      AppRoutes.profile, AppRoutes.me, AppRoutes.devices, AppRoutes.savings, AppRoutes.createSavingGoal,
      AppRoutes.income, AppRoutes.addIncome, AppRoutes.manageCatalog,
      AppRoutes.notifications, AppRoutes.preferences, AppRoutes.activity,
      AppRoutes.syncStatus, AppRoutes.addTransfer, AppRoutes.accounts, AppRoutes.editTransfer, '/savings/abc-123', '/savings/abc-123/edit',
    ];
    for (final n in names) {
      expect(build(n, n == AppRoutes.editExpense ? 'id-1' : null).runtimeType, isNot(Scaffold),
          reason: '$n fell through to "Page not found"');
    }
    expect(build('/nope').runtimeType, Scaffold);
  });
}
