import 'package:flowance/core/repositories/saving_goal_repository.dart';
import 'package:flowance/core/services/api_client.dart';
import 'package:flowance/core/services/auth_service.dart';
import 'package:flowance/core/services/finance_api.dart';
import 'package:flowance/core/services/preferences_service.dart';
import 'package:flowance/models/saving_goal_model.dart';
import 'package:flowance/screens/savings/create_saving_goal_screen.dart';
import 'package:flowance/screens/savings/savings_goals_screen.dart';
import 'package:flowance/widgets/goal_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class FakeRepo implements SavingGoalRepository {
  final List<SavingGoal> goals;
  FakeRepo([List<SavingGoal>? g]) : goals = g ?? [];

  @override
  Future<SavingGoal?> createSavingGoal(SavingGoal g) async {
    final c = g.copyWith(id: g.id.isEmpty ? 'g${goals.length + 1}' : g.id);
    goals.add(c);
    return c;
  }

  @override
  Future<List<SavingGoal>> getSavingGoals() async => List.of(goals);
  @override
  Future<SavingGoal?> getSavingGoalById(String id) async => goals.where((g) => g.id == id).firstOrNull;
  SavingGoal? lastUpdate;
  @override
  Future<SavingGoal?> updateSavingGoal(SavingGoal g) async => lastUpdate = g;
  @override
  Future<bool> deleteSavingGoal(String id) async => true;
  @override
  Future<SavingGoal?> contributeFunds(String id, double a) async => null;
  @override
  Future<SavingGoal?> withdrawFunds(String id, double a) async => null;
}

SavingGoal goal(String id, String name, double cur, double target, {int days = 100}) {
  final now = DateTime.now();
  return SavingGoal(id: id, name: name, targetAmount: target, currentAmount: cur, targetDate: now.add(Duration(days: days)), createdAt: now, updatedAt: now);
}

Widget host(SavingGoalRepository repo, Widget child, {double scale = 1}) => MultiProvider(
      providers: [
        Provider<SavingGoalRepository>.value(value: repo),
        ChangeNotifierProvider(create: (_) => PreferencesService(FinanceApi(ApiClient(AuthService())))),
      ],
      child: MaterialApp(
        builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: w!),
        home: child,
      ),
    );

void main() {
  test('validation rules', () {
    expect(validateGoalName('  '), isNotNull);
    expect(validateGoalName('a' * 41), isNotNull);
    expect(validateGoalName('Car'), isNull);
    expect(validateGoalAmounts(target: 0, start: 0), isNotNull);
    expect(validateGoalAmounts(target: 100, start: 200), isNotNull);
    expect(validateGoalAmounts(target: 1e12, start: 0), isNotNull);
    expect(validateGoalAmounts(target: 100, start: 100), isNull);
    expect(validateGoalDate(DateTime.now(), DateTime.now()), isNotNull);
    expect(validateGoalDate(DateTime.now().add(const Duration(days: 2))), isNull);
  });

  test('monthly needed and style parsing', () {
    final now = DateTime(2026, 1, 1);
    expect(monthlyNeeded(1200, 0, DateTime(2027, 1, 1), now).round(), 100);
    expect(monthlyNeeded(500, 100, now, now), 400); // due today: all of it
    expect(GoalStyle.parse('home').key, 'home');
    expect(GoalStyle.parse('car|3').color, 3);
    expect(GoalStyle.parse('x|99').color, 0);
  });

  testWidgets('list shows empty state with a create CTA', (t) async {
    await t.pumpWidget(host(FakeRepo(), const SavingsGoalsScreen()));
    await t.pumpAndSettle();
    expect(find.text('Create your first goal'), findsOneWidget);
    expect(find.byTooltip('Back'), findsNothing); // semantics label, not tooltip
  });

  testWidgets('list shows goals, total and completed section at 1.5x on a narrow screen', (t) async {
    t.view.physicalSize = const Size(320, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final repo = FakeRepo([goal('1', 'A very long goal name that keeps going and going on', 250, 1000), goal('2', 'Done one', 500, 500)]);
    await t.pumpWidget(host(repo, const SavingsGoalsScreen(), scale: 1.5));
    await t.pumpAndSettle();
    expect(find.textContaining('A very long goal name'), findsOneWidget);
    expect(find.text('Completed (1)'), findsOneWidget);
    expect(find.text('Done one'), findsNothing); // collapsed
    await t.tap(find.text('Completed (1)'));
    await t.pumpAndSettle();
    expect(find.text('Done one', skipOffstage: false), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('create validates and then saves', (t) async {
    final repo = FakeRepo([goal('1', 'Laptop', 0, 100)]);
    await t.pumpWidget(host(repo, const CreateSavingGoalScreen()));
    await t.pumpAndSettle();
    await t.tap(find.text('Create goal'));
    await t.pumpAndSettle();
    expect(find.text('Enter a target above 0.'), findsOneWidget);
    expect(find.text('Give your goal a name.'), findsOneWidget);
    expect(repo.goals.length, 1);

    await t.enterText(find.byType(TextField).first, '5000');
    await t.enterText(find.byType(TextField).at(1), 'laptop');
    await t.pump();
    expect(find.textContaining('already have a goal', skipOffstage: false), findsOneWidget);
    await t.enterText(find.byType(TextField).at(1), 'Phone');
    await t.pump();
    expect(find.textContaining('a month to reach', skipOffstage: false), findsOneWidget);
    await t.tap(find.text('Create goal'));
    await t.pumpAndSettle();
    expect(repo.goals.map((g) => g.name), contains('Phone'));
  });

  testWidgets('editing keeps the balance as stored now, not as it was when the form opened', (t) async {
    final repo = FakeRepo([goal('1', 'Laptop', 100, 1000)]);
    await t.pumpWidget(host(repo, const CreateSavingGoalScreen(goalId: '1')));
    await t.pumpAndSettle();
    repo.goals[0] = repo.goals[0].copyWith(currentAmount: 300); // money added / a sync arrived meanwhile
    await t.ensureVisible(find.text('Save changes'));
    await t.tap(find.text('Save changes'));
    await t.pumpAndSettle();
    expect(repo.lastUpdate?.currentAmount, 300);
  });
}
