import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/repositories/saving_goal_repository.dart';
import '../../core/routes/app_router.dart';
import '../../core/services/preferences_service.dart';
import '../../models/saving_goal_model.dart';
import '../../widgets/goal_widgets.dart';
import '../../widgets/reload_on_sync.dart';
import '../../widgets/ui.dart';

class SavingGoalDetailsScreen extends StatefulWidget {
  final String goalId;
  const SavingGoalDetailsScreen({super.key, required this.goalId});

  @override
  State<SavingGoalDetailsScreen> createState() => _SavingGoalDetailsScreenState();
}

class _SavingGoalDetailsScreenState extends State<SavingGoalDetailsScreen> with ReloadOnSync {
  @override
  Future<void> reloadFromSync() => _busy ? Future.value() : _load();

  SavingGoal? _goal;
  bool _loading = true;
  bool _failed = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = _goal == null;
      _failed = false;
    });
    try {
      final g = await context.read<SavingGoalRepository>().getSavingGoalById(widget.goalId);
      if (!mounted) return;
      setState(() {
        _goal = g;
        _loading = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _failed = true;
          _loading = false;
        });
      }
    }
  }

  void _toast(String m) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m)));
  }

  Future<void> _move({required bool add}) async {
    final g = _goal!;
    if (_busy) return;
    final amount = await showAmountSheet(
      context,
      title: add ? 'Add money' : 'Withdraw money',
      confirmLabel: add ? 'Add to goal' : 'Withdraw',
      quick: add ? const [500, 1000, 5000] : [500, 1000, 5000, g.currentAmount],
      max: add ? null : g.currentAmount,
    );
    if (amount == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final repo = context.read<SavingGoalRepository>();
      final updated = add ? await repo.contributeFunds(g.id, amount) : await repo.withdrawFunds(g.id, amount);
      if (updated == null) throw Exception('not saved');
      if (!mounted) return;
      setState(() => _goal = updated);
      HapticFeedback.lightImpact();
      final prefs = context.read<PreferencesService>();
      if (add && !g.isAchieved && updated.isAchieved) {
        _toast('Goal reached! You saved ${prefs.formatMoney(updated.currentAmount)} for ${updated.name}.');
      } else {
        _toast('${add ? 'Added' : 'Withdrew'} ${prefs.formatMoney(amount)}');
      }
    } catch (_) {
      if (mounted) _toast('Could not update the goal. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit() async {
    final r = await Navigator.of(context).pushNamed('${AppRoutes.savings}/${widget.goalId}/edit');
    if (r != null && mounted) _load();
  }

  Future<void> _delete() async {
    final g = _goal!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Delete this goal?'),
        content: Text('"${g.name}" and its progress will be removed. You can undo right after.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep goal')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: Text('Delete', style: TextStyle(color: Theme.of(c).colorScheme.error))),
        ],
      ),
    );
    if (ok != true || !mounted || _busy) return;
    setState(() => _busy = true);
    try {
      final done = await context.read<SavingGoalRepository>().deleteSavingGoal(g.id);
      if (!done) throw Exception('not deleted');
      if (mounted) Navigator.of(context).pop(GoalDeleted(g));
    } catch (_) {
      if (mounted) {
        setState(() => _busy = false);
        _toast('Could not delete the goal. Try again.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<PreferencesService>();
    final g = _goal;
    final style = GoalStyle.parse(g?.iconName);
    final pad = MediaQuery.of(context).padding;

    return Scaffold(
      body: Column(children: [
        GradientHeader(
          padding: EdgeInsets.fromLTRB(16, pad.top + 8, 16, 20),
          child: Column(children: [
            Row(children: [
              HeaderButton(icon: Icons.chevron_left, label: 'Back', onTap: () => Navigator.of(context).maybePop()),
              Expanded(
                child: Text(g?.name ?? 'Goal', textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
              ),
              g == null ? const SizedBox(width: 44) : HeaderButton(icon: Icons.edit_outlined, label: 'Edit goal', onTap: _edit),
            ]),
            if (g != null) ...[
              const SizedBox(height: 16),
              ProgressRing(
                value: progressOf(g),
                color: Colors.white,
                trackColor: Colors.white24,
                size: 124,
                stroke: 10,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(style.icon, color: Colors.white, size: 22),
                  Text('${(progressOf(g) * 100).floor()}%', style: AppTheme.amount(context, size: 24, color: Colors.white)),
                ]),
              ),
              const SizedBox(height: 12),
              FittedBox(fit: BoxFit.scaleDown, child: Text(prefs.formatMoney(g.currentAmount), style: AppTheme.amount(context, size: 32, color: Colors.white))),
              Text('of ${prefs.formatMoney(g.targetAmount)}', style: const TextStyle(color: Colors.white70, fontSize: 13.5)),
            ],
          ]),
        ),
        Expanded(child: _body(prefs, g, pad)),
      ]),
    );
  }

  Widget _body(PreferencesService prefs, SavingGoal? g, EdgeInsets pad) {
    final theme = Theme.of(context);
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_failed || g == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(_failed ? 'Could not load this goal.' : 'This goal no longer exists.', style: theme.textTheme.titleMedium),
            const SizedBox(height: 12),
            if (_failed) ElevatedButton(onPressed: _load, child: const Text('Try again')),
          ]),
        ),
      );
    }
    final pace = paceOf(g);
    final monthly = monthlyNeeded(g.targetAmount, g.currentAmount, g.targetDate);
    return ListView(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 24 + pad.bottom),
      children: [
        if (g.isAchieved)
          FlowCard(
            child: Row(children: [
              IconTile(icon: Icons.celebration_outlined, color: AppTheme.money(context, income: true)),
              const SizedBox(width: 12),
              Expanded(child: Text('Goal reached. Nice work!', style: theme.textTheme.titleMedium)),
            ]),
          )
        else
          Align(alignment: Alignment.centerLeft, child: PaceChip(pace)),
        const SizedBox(height: 12),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: _stat('Saved', prefs.formatMoney(g.currentAmount))),
          const SizedBox(width: 12),
          Expanded(child: _stat('Remaining', prefs.formatMoney(remainingOf(g)))),
        ]),
        const SizedBox(height: 12),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: _stat('Monthly needed', g.isAchieved ? '—' : prefs.formatMoney(monthly.ceil()))),
          const SizedBox(width: 12),
          Expanded(child: _stat('Time left', g.isAchieved ? 'Done' : daysLeftLabel(g).replaceAll(' left', ''), sub: 'Target ${prefs.formatDate(g.targetDate)}')),
        ]),
        const SizedBox(height: 20),
        Row(children: [
          Expanded(child: ElevatedButton.icon(onPressed: _busy ? null : () => _move(add: true), icon: const Icon(Icons.add), label: const Text('Add money'))),
          const SizedBox(width: 10),
          Expanded(child: OutlinedButton.icon(onPressed: _busy || g.currentAmount <= 0 ? null : () => _move(add: false), icon: const Icon(Icons.remove), label: const Text('Withdraw'))),
        ]),
        const SizedBox(height: 20),
        Center(
          child: TextButton.icon(
            onPressed: _busy ? null : _delete,
            icon: Icon(Icons.delete_outline, color: theme.colorScheme.error),
            label: Text('Delete goal', style: TextStyle(color: theme.colorScheme.error)),
          ),
        ),
      ],
    );
  }

  Widget _stat(String label, String value, {String? sub}) => FlowCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 4),
          FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(value, style: AppTheme.amount(context, size: 18))),
          if (sub != null) Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.labelSmall),
        ]),
      );
}
