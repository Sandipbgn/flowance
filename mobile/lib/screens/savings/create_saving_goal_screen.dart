import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/repositories/saving_goal_repository.dart';
import '../../core/services/preferences_service.dart';
import '../../models/saving_goal_model.dart';
import '../../widgets/goal_widgets.dart';
import '../../widgets/ui.dart';

/// Create or edit a goal on one screen. Pops with the saved [SavingGoal];
/// the goals list opens the details page for a new goal, so Back from there returns to the list.
class CreateSavingGoalScreen extends StatefulWidget {
  /// When set, edits that goal instead of creating a new one.
  final String? goalId;
  const CreateSavingGoalScreen({super.key, this.goalId});

  @override
  State<CreateSavingGoalScreen> createState() => _CreateSavingGoalScreenState();
}

class _CreateSavingGoalScreenState extends State<CreateSavingGoalScreen> {
  final _name = TextEditingController();
  final _target = TextEditingController();
  final _start = TextEditingController();
  late DateTime _date = _monthsFromNow(6);
  GoalStyle _style = const GoalStyle('savings', 0);

  SavingGoal? _existing;
  Set<String> _otherNames = {};
  bool _loading = false;
  bool _missing = false;
  bool _saving = false;
  bool _tried = false;
  // Snapshot of the form after load, to know if the user changed anything.
  String _initial = '';

  bool get _editing => widget.goalId != null;

  static DateTime _monthsFromNow(int m) {
    final n = DateTime.now();
    return DateTime(n.year, n.month + m, n.day);
  }

  String _signature() => '${_name.text}|${_target.text}|${_start.text}|${dayOf(_date)}|${_style.encode()}';
  bool get _dirty => _signature() != _initial;

  double get _targetV => double.tryParse(_target.text) ?? 0;
  double get _startV => double.tryParse(_start.text) ?? 0;

  @override
  void initState() {
    super.initState();
    _initial = _signature();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final repo = context.read<SavingGoalRepository>();
      final all = await repo.getSavingGoals();
      final goal = _editing ? await repo.getSavingGoalById(widget.goalId!) : null;
      if (!mounted) return;
      setState(() {
        _otherNames = {for (final g in all) if (g.id != widget.goalId) g.name.trim().toLowerCase()};
        if (_editing) {
          if (goal == null) {
            _missing = true;
          } else {
            _existing = goal;
            _name.text = goal.name;
            _target.text = _fmt(goal.targetAmount);
            _date = goal.targetDate;
            _style = GoalStyle.parse(goal.iconName);
          }
        }
        _initial = _signature();
      });
    } catch (_) {
      if (mounted && _editing) setState(() => _missing = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _fmt(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);

  @override
  void dispose() {
    _name.dispose();
    _target.dispose();
    _start.dispose();
    super.dispose();
  }

  String? get _nameError => _tried ? validateGoalName(_name.text) : null;
  String? get _dateError => _tried ? validateGoalDate(_date) : null;
  String? get _amountError => _tried ? validateGoalAmounts(target: _targetV, start: _editing ? 0 : _startV) : null;
  bool get _duplicate => _otherNames.contains(_name.text.trim().toLowerCase());

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final tomorrow = dayOf(now).add(const Duration(days: 1));
    final picked = await showDatePicker(
      context: context,
      initialDate: _date.isBefore(tomorrow) ? tomorrow : _date,
      firstDate: tomorrow,
      lastDate: DateTime(now.year + 50),
    );
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _tried = true);
    if (validateGoalName(_name.text) != null ||
        validateGoalDate(_date) != null ||
        validateGoalAmounts(target: _targetV, start: _editing ? 0 : _startV) != null) {
      return;
    }
    setState(() => _saving = true);
    try {
      final repo = context.read<SavingGoalRepository>();
      final now = DateTime.now();
      // Editing starts from the goal as stored NOW, not as it was when the form opened: money added (or a sync
      // that arrived) in between must not be overwritten by the old balance.
      final current = _editing ? await repo.getSavingGoalById(widget.goalId!) : null;
      if (_editing && current == null) throw Exception('goal is gone');
      final base = current ??
          SavingGoal(id: '', name: '', targetAmount: 0, currentAmount: _startV, targetDate: _date, createdAt: now, updatedAt: now);
      final goal = base.copyWith(name: _name.text.trim(), targetAmount: _targetV, targetDate: _date, iconName: _style.encode());
      final saved = _editing ? await repo.updateSavingGoal(goal) : await repo.createSavingGoal(goal);
      if (saved == null) throw Exception('not saved');
      HapticFeedback.lightImpact();
      if (mounted) Navigator.of(context).pop(saved);
    } catch (_) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not save the goal. Try again.')));
      }
    }
  }

  Future<bool> _confirmDiscard() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Discard changes?'),
        content: const Text('Your changes to this goal will be lost.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep editing')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Discard')),
        ],
      ),
    );
    return ok ?? false;
  }

  Future<void> _close() async {
    if (!_dirty || await _confirmDiscard()) {
      if (mounted) Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<PreferencesService>();
    final symbol = prefs.formatMoney(0).replaceAll(RegExp(r'[0-9.,]'), '');
    final theme = Theme.of(context);
    final err = _amountError;

    return PopScope(
      canPop: !_dirty || _saving,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final discard = await _confirmDiscard();
        if (discard && context.mounted) Navigator.of(context).pop();
      },
      child: Scaffold(
        body: Column(children: [
          GradientHeader(
            padding: EdgeInsets.fromLTRB(16, MediaQuery.of(context).padding.top + 8, 16, 18),
            child: Column(children: [
              Row(children: [
                HeaderButton(icon: Icons.close, label: 'Close', onTap: _close),
                Expanded(child: Text(_editing ? 'Edit goal' : 'New goal', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700))),
                const SizedBox(width: 44),
              ]),
              const SizedBox(height: 12),
              const Text('Target amount', style: TextStyle(color: Colors.white, fontSize: 13.5)),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.center, children: [
                  Text(symbol, style: AppTheme.amount(context, size: 40, color: Colors.white)),
                  ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 40),
                    child: IntrinsicWidth(
                      child: TextField(
                        controller: _target,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d{0,9}(\.\d{0,2})?'))],
                        onChanged: (_) => setState(() {}),
                        cursorColor: Colors.white,
                        style: AppTheme.amount(context, size: 40, color: Colors.white),
                        decoration: InputDecoration(
                          isCollapsed: true,
                          filled: false,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          hintText: '0',
                          hintStyle: AppTheme.amount(context, size: 40, color: Colors.white54),
                          semanticCounterText: 'Target amount',
                        ),
                      ),
                    ),
                  ),
                ]),
              ),
              if (err != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(err, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600))),
            ]),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _missing
                    ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text('This goal no longer exists. Go back to your goals.', textAlign: TextAlign.center, style: theme.textTheme.bodyMedium)))
                    : ListView(
                        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                        children: [
                          Text('Name', style: theme.textTheme.titleSmall),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _name,
                            maxLength: 40,
                            textCapitalization: TextCapitalization.sentences,
                            onChanged: (_) => setState(() {}),
                            decoration: InputDecoration(hintText: 'e.g. New laptop', counterText: '', errorText: _nameError),
                          ),
                          if (_duplicate)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text('You already have a goal with this name. You can still save it.', style: theme.textTheme.bodySmall?.copyWith(color: AppTheme.warningColor)),
                            ),
                          const SizedBox(height: 16),
                          Text('Target date', style: theme.textTheme.titleSmall),
                          const SizedBox(height: 8),
                          Wrap(spacing: 8, runSpacing: 8, children: [
                            for (final (label, m) in const [('3 months', 3), ('6 months', 6), ('1 year', 12)])
                              GoalChip(label: label, on: dayOf(_date) == dayOf(_monthsFromNow(m)), onTap: () => setState(() => _date = _monthsFromNow(m))),
                            GoalChip(
                              label: [3, 6, 12].any((m) => dayOf(_date) == dayOf(_monthsFromNow(m))) ? 'Pick date' : prefs.formatDate(_date),
                              on: ![3, 6, 12].any((m) => dayOf(_date) == dayOf(_monthsFromNow(m))),
                              icon: Icons.calendar_today_outlined,
                              onTap: _pickDate,
                            ),
                          ]),
                          if (_dateError != null)
                            Padding(padding: const EdgeInsets.only(top: 6), child: Text(_dateError!, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error))),
                          const SizedBox(height: 16),
                          Text('Icon', style: theme.textTheme.titleSmall),
                          const SizedBox(height: 8),
                          Wrap(spacing: 10, runSpacing: 10, children: [
                            for (final k in goalIcons.keys)
                              _Swatch(
                                selected: _style.key == k,
                                label: k,
                                onTap: () => setState(() => _style = GoalStyle(k, _style.color)),
                                child: Icon(goalIcons[k], color: _style.tint, size: 22),
                              ),
                          ]),
                          const SizedBox(height: 16),
                          Text('Colour', style: theme.textTheme.titleSmall),
                          const SizedBox(height: 8),
                          Wrap(spacing: 10, runSpacing: 10, children: [
                            for (var i = 0; i < goalColors.length; i++)
                              _Swatch(
                                selected: _style.color == i,
                                label: 'Colour ${i + 1}',
                                onTap: () => setState(() => _style = GoalStyle(_style.key, i)),
                                child: CircleAvatar(radius: 11, backgroundColor: goalColors[i]),
                              ),
                          ]),
                          if (!_editing) ...[
                            const SizedBox(height: 16),
                            Text('Starting amount (optional)', style: theme.textTheme.titleSmall),
                            const SizedBox(height: 8),
                            TextField(
                              controller: _start,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d{0,9}(\.\d{0,2})?'))],
                              onChanged: (_) => setState(() {}),
                              decoration: InputDecoration(hintText: 'Already saved so far', prefixText: symbol),
                            ),
                          ],
                          const SizedBox(height: 16),
                          _preview(prefs),
                        ],
                      ),
          ),
          Container(
            padding: EdgeInsets.fromLTRB(16, 10, 16, 10 + MediaQuery.of(context).padding.bottom),
            decoration: BoxDecoration(
              color: AppTheme.card(context),
              borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
              boxShadow: AppTheme.isDark(context) ? null : const [BoxShadow(color: Color(0x1414162B), blurRadius: 14, offset: Offset(0, -3))],
            ),
            child: SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _saving || _loading || _missing ? null : _save,
                child: _saving
                    ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                    : Text(_editing ? 'Save changes' : 'Create goal'),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _preview(PreferencesService prefs) {
    final String text;
    if (_targetV <= 0) {
      text = 'Enter a target to see how much to save each month.';
    } else if (validateGoalDate(_date) != null) {
      text = 'Pick a future date to see your monthly amount.';
    } else {
      final saved = _editing ? (_existing?.currentAmount ?? 0) : _startV;
      final left = _targetV - saved;
      if (left <= 0) {
        text = 'You have already reached this target.';
      } else {
        final per = monthlyNeeded(_targetV, saved, _date);
        text = 'Save ${prefs.formatMoney(per.ceil())} a month to reach ${prefs.formatMoney(_targetV)} by ${prefs.formatDate(_date)}.';
      }
    }
    return FlowCard(
      child: Row(children: [
        const IconTile(icon: Icons.insights_outlined, color: AppTheme.indigo),
        const SizedBox(width: 12),
        Expanded(child: Text(text, style: Theme.of(context).textTheme.bodyMedium)),
      ]),
    );
  }
}

class _Swatch extends StatelessWidget {
  final bool selected;
  final String label;
  final VoidCallback onTap;
  final Widget child;
  const _Swatch({required this.selected, required this.label, required this.onTap, required this.child});

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        selected: selected,
        label: label,
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            width: 46,
            height: 46,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? AppTheme.indigo.withOpacity(AppTheme.isDark(context) ? 0.25 : 0.1) : AppTheme.card(context),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: selected ? AppTheme.indigo : AppTheme.rule(context), width: selected ? 1.8 : 1),
            ),
            child: child,
          ),
        ),
      );
}
