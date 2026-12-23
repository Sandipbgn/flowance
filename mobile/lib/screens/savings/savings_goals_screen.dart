import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/repositories/saving_goal_repository.dart';
import '../../core/routes/app_router.dart';
import '../../core/services/preferences_service.dart';
import '../../models/saving_goal_model.dart';
import '../../widgets/goal_widgets.dart';
import '../../widgets/reload_on_sync.dart';
import '../../widgets/ui.dart';

enum _Sort { deadline, progress }

class SavingsGoalsScreen extends StatefulWidget {
  const SavingsGoalsScreen({super.key});

  @override
  State<SavingsGoalsScreen> createState() => _SavingsGoalsScreenState();
}

class _SavingsGoalsScreenState extends State<SavingsGoalsScreen> with ReloadOnSync {
  @override
  Future<void> reloadFromSync() => _load();

  List<SavingGoal> _goals = [];
  bool _loading = true;
  bool _failed = false;
  bool _showDone = false;
  _Sort _sort = _Sort.deadline;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final goals = await context.read<SavingGoalRepository>().getSavingGoals();
      if (!mounted) return;
      setState(() {
        _goals = goals;
        _failed = false;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _failed = _goals.isEmpty;
        _loading = false;
      });
      if (_goals.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not refresh. Pull down to try again.')));
      }
    }
  }

  List<SavingGoal> get _active {
    final l = _goals.where((g) => !g.isAchieved).toList();
    l.sort(_sort == _Sort.deadline
        ? (a, b) => a.targetDate.compareTo(b.targetDate)
        : (a, b) => progressOf(b).compareTo(progressOf(a)));
    return l;
  }

  List<SavingGoal> get _done => _goals.where((g) => g.isAchieved).toList()..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  Future<void> _create() async {
    final made = await Navigator.of(context).pushNamed(AppRoutes.createSavingGoal);
    if (!mounted) return;
    await _load();
    if (made is SavingGoal && mounted) _open(made.id);
  }

  Future<void> _open(String id) async {
    final r = await Navigator.of(context).pushNamed('${AppRoutes.savings}/$id');
    if (!mounted) return;
    await _load();
    if (r is GoalDeleted && mounted) {
      final repo = context.read<SavingGoalRepository>();
      final m = ScaffoldMessenger.of(context);
      m.hideCurrentSnackBar();
      m.showSnackBar(SnackBar(
        content: Text('Deleted "${r.goal.name}"'),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () async {
            await repo.createSavingGoal(r.goal);
            if (mounted) _load();
          },
        ),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<PreferencesService>();
    final saved = _goals.fold<double>(0, (a, g) => a + g.currentAmount);
    final target = _goals.fold<double>(0, (a, g) => a + g.targetAmount);
    final pct = target <= 0 ? 0.0 : (saved / target).clamp(0.0, 1.0);
    final active = _active, done = _done;

    return Scaffold(
      body: Column(children: [
        GradientHeader(
          padding: EdgeInsets.fromLTRB(16, MediaQuery.of(context).padding.top + 8, 16, 20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              HeaderButton(icon: Icons.chevron_left, label: 'Back', onTap: () => Navigator.of(context).maybePop()),
              const Expanded(
                child: Text('Savings goals', textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
              ),
              HeaderButton(icon: Icons.add, label: 'New goal', onTap: _create),
            ]),
            if (_goals.isNotEmpty) ...[
              const SizedBox(height: 14),
              const Text('Total saved', style: TextStyle(color: Colors.white70, fontSize: 13.5)),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(prefs.formatMoney(saved), style: AppTheme.amount(context, size: 38, color: Colors.white)),
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: LinearProgressIndicator(value: pct, minHeight: 7, backgroundColor: Colors.white24, valueColor: const AlwaysStoppedAnimation(Colors.white)),
              ),
              const SizedBox(height: 8),
              Text('${(pct * 100).round()}% of ${prefs.formatMoney(target)} target · ${active.length} active', style: const TextStyle(color: Colors.white, fontSize: 12.5)),
            ],
          ]),
        ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(16, 14, 16, 24 + MediaQuery.of(context).padding.bottom),
                    children: _failed
                        ? [_message(Icons.cloud_off_outlined, 'Could not load your goals', 'Something went wrong reading them from this phone.', 'Try again', _load)]
                        : _goals.isEmpty
                            ? [_message(Icons.savings_outlined, 'No goals yet', 'Pick something to save for, set a date, and see how much to put aside each month.', 'Create your first goal', _create)]
                            : _body(prefs, active, done),
                  ),
                ),
        ),
      ]),
    );
  }

  Widget _message(IconData icon, String title, String text, String action, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.only(top: 40),
        child: Column(children: [
          IconTile(icon: icon, color: AppTheme.indigo, size: 64),
          const SizedBox(height: 16),
          Text(title, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 6),
          Text(text, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: AppTheme.sub(context))),
          const SizedBox(height: 20),
          SizedBox(width: double.infinity, child: ElevatedButton(onPressed: onTap, child: Text(action))),
        ]),
      );

  List<Widget> _body(PreferencesService prefs, List<SavingGoal> active, List<SavingGoal> done) => [
        if (active.length > 1)
          Wrap(spacing: 8, runSpacing: 8, children: [
            GoalChip(label: 'Nearest deadline', on: _sort == _Sort.deadline, onTap: () => setState(() => _sort = _Sort.deadline)),
            GoalChip(label: 'Most progress', on: _sort == _Sort.progress, onTap: () => setState(() => _sort = _Sort.progress)),
          ]),
        if (active.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text('All your goals are reached. Start a new one?', textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyMedium),
          ),
        for (final g in active) ...[const SizedBox(height: 12), _card(g, prefs)],
        if (done.isNotEmpty) ...[
          const SizedBox(height: 16),
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => setState(() => _showDone = !_showDone),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(children: [
                Expanded(child: Text('Completed (${done.length})', style: Theme.of(context).textTheme.titleMedium)),
                Icon(_showDone ? Icons.expand_less : Icons.expand_more),
              ]),
            ),
          ),
          if (_showDone) for (final g in done) ...[const SizedBox(height: 8), _card(g, prefs)],
        ],
      ];

  Widget _card(SavingGoal g, PreferencesService prefs) {
    final theme = Theme.of(context);
    final style = GoalStyle.parse(g.iconName);
    final pace = paceOf(g);
    final pct = (progressOf(g) * 100).floor();
    return FlowCard(
      onTap: () => _open(g.id),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          IconTile(icon: style.icon, color: style.tint),
          const SizedBox(width: 12),
          Expanded(child: Text(g.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleMedium)),
          const SizedBox(width: 8),
          ProgressRing(
            value: progressOf(g),
            color: style.tint,
            size: 46,
            stroke: 5,
            child: Text('$pct%', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
          ),
        ]),
        const SizedBox(height: 12),
        Text.rich(TextSpan(children: [
          TextSpan(text: prefs.formatMoney(g.currentAmount), style: AppTheme.amount(context, size: 15)),
          TextSpan(text: ' of ${prefs.formatMoney(g.targetAmount)}', style: theme.textTheme.bodySmall),
        ])),
        const SizedBox(height: 8),
        FlowBar(value: progressOf(g), color: style.tint),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          PaceChip(pace),
          if (pace != GoalPace.done) Text(daysLeftLabel(g), style: theme.textTheme.bodySmall),
        ]),
      ]),
    );
  }
}
