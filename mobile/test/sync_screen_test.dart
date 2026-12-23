import 'package:flowance/core/services/api_client.dart';
import 'package:flowance/core/services/auth_service.dart';
import 'package:flowance/core/services/finance_api.dart';
import 'package:flowance/core/services/preferences_service.dart';
import 'package:flowance/core/sync/outbox.dart';
import 'package:flowance/core/sync/sync_engine.dart';
import 'package:flowance/screens/sync/sync_screen.dart';
import 'package:flowance/widgets/initial_sync_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Engine implements SyncEngine {
  @override
  final status = ValueNotifier(const SyncStatus());
  @override
  final dataVersion = ValueNotifier(0);
  List<OutboxOp> failed = [];
  final calls = <String>[];
  @override
  Future<List<OutboxOp>> failedOps() async => failed;
  @override
  Future<void> syncNow() async => calls.add('sync');
  @override
  Future<void> retry(String id) async => calls.add('retry $id');
  @override
  Future<void> discard(String id) async {
    calls.add('discard $id');
    failed = failed.where((o) => o.opId != id).toList();
    status.value = const SyncStatus();
  }

  @override
  noSuchMethod(Invocation i) => throw UnimplementedError();
}

OutboxOp op(String entity, String kind, Map<String, dynamic>? payload, {String? code, String? msg, String id = 'o1'}) => OutboxOp(
    opId: id, entity: entity, entityId: 'e', op: kind, payload: payload, status: 'failed', errorCode: code, errorMessage: msg);

String money(num n) => 'Rs ${n.toStringAsFixed(0)}';
String day(DateTime d) => '${d.day} Dec';

void main() {
  SharedPreferences.setMockInitialValues({});

  test('titles are plain language', () {
    String t(OutboxOp o) => opTitle(o, money: money, day: day);
    expect(t(op('expense', 'create', {'amount': 500, 'date': '2026-12-12'})), 'Expense Rs 500 on 12 Dec');
    expect(t(op('income', 'update', {'amount': 50, 'date': '2026-12-01'})), 'Edit income Rs 50 on 1 Dec');
    expect(t(op('expense', 'delete', null)), 'Delete expense');
    expect(t(op('category', 'create', {'name': 'Pets'})), 'Category "Pets"');
    expect(t(op('budget', 'create', {'category': 'food', 'month': 12, 'year': 2026, 'amount': 9})), 'Budget food Dec 2026');
  });

  test('reasons map error codes', () {
    expect(failureReason(op('category', 'create', {'name': 'Pets'}, code: 'NAME_TAKEN')), 'You already have one named "Pets"');
    expect(failureReason(op('expense', 'create', {}, code: 'UNKNOWN_ACCOUNT')), 'The account was deleted or not synced');
    expect(failureReason(op('account', 'delete', null, code: 'ACCOUNT_HAS_HISTORY')), contains('Archive it instead'));
    expect(failureReason(op('goal', 'update', {}, code: 'DELETED')), 'This was deleted on another device');
    expect(failureReason(op('goal', 'update', {}, code: 'VALIDATION', msg: 'amount too big')), contains('amount too big'));
    expect(failureReason(op('goal', 'update', {}, code: 'WEIRD', msg: 'Server says no')), 'Server says no');
  });

  test('subtitle reflects the state', () {
    final now = DateTime(2026, 1, 1, 12);
    expect(syncSubtitle(const SyncStatus(failed: 2)), '2 need attention');
    expect(syncSubtitle(const SyncStatus(state: SyncState.offline, pending: 3)), 'Offline · 3 waiting');
    expect(syncSubtitle(SyncStatus(lastSyncedAt: now.subtract(const Duration(minutes: 5))), now: now), 'Synced 5 min ago');
    expect(syncSubtitle(const SyncStatus()), 'Not synced yet');
  });

  test('initial sync view only blocks an empty first pull', () {
    const s = SyncStatus(state: SyncState.syncing);
    expect(InitialSyncView.shouldShow(s, localEmpty: true), isTrue);
    expect(InitialSyncView.shouldShow(s, localEmpty: false), isFalse);
    expect(InitialSyncView.shouldShow(const SyncStatus(state: SyncState.syncing, initialSyncDone: true), localEmpty: true), isFalse);
  });

  Widget host(_Engine e) => MultiProvider(
        providers: [
          Provider<SyncEngine>.value(value: e),
          ChangeNotifierProvider(create: (_) => PreferencesService(FinanceApi(ApiClient(AuthService())))),
        ],
        child: const MaterialApp(home: SyncScreen()),
      );

  testWidgets('empty state, then Sync now', (t) async {
    final e = _Engine();
    await t.pumpWidget(host(e));
    await t.pumpAndSettle();
    expect(find.textContaining('All synced'), findsOneWidget);
    await t.tap(find.text('Sync now'));
    expect(e.calls, ['sync']);
  });

  testWidgets('needs attention: retry and confirmed discard', (t) async {
    final e = _Engine()
      ..failed = [op('category', 'create', {'name': 'Pets', 'type': 'expense'}, code: 'NAME_TAKEN')]
      ..status.value = const SyncStatus(failed: 1);
    await t.pumpWidget(host(e));
    await t.pumpAndSettle();
    expect(find.text('Category "Pets"'), findsOneWidget);
    expect(find.text('You already have one named "Pets"'), findsOneWidget);
    await t.tap(find.text('Retry'));
    expect(e.calls, ['retry o1']);
    await t.tap(find.text('Discard'));
    await t.pumpAndSettle();
    expect(find.textContaining('removed from this phone'), findsOneWidget);
    await t.tap(find.text('Keep'));
    await t.pumpAndSettle();
    expect(e.calls, ['retry o1']);
    await t.tap(find.text('Discard'));
    await t.pumpAndSettle();
    await t.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Discard')));
    await t.pumpAndSettle();
    expect(e.calls.last, 'discard o1');
    expect(find.textContaining('All synced'), findsOneWidget);
  });
}
