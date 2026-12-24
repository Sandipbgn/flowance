import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/repositories/catalog_repository.dart';
import '../../core/repositories/expense_repository.dart';
import '../../core/repositories/income_repository.dart';
import '../../models/catalog_models.dart';
import '../../widgets/reload_on_sync.dart';
import '../../widgets/ui.dart';

enum CatalogKind { expense, income }

/// Lower-cased, trimmed, inner whitespace collapsed: how the server compares names.
String normalizeName(String s) => s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

/// Live duplicate / validity check shared by the sheet and tests.
String? validateCatalogName(String raw, Iterable<String> existing) {
  final n = normalizeName(raw);
  if (n.isEmpty) return null; // nothing typed yet: no error, button stays disabled
  if (n.length > 50) return 'Use 50 characters or fewer';
  if (existing.map(normalizeName).contains(n)) return '"${capitalize(n)}" already exists';
  return null;
}

/// Moves item [from] to slot [to] the way [ReorderableListView.onReorder] reports it (`to` counts the removed item).
List<T> moveItem<T>(List<T> list, int from, int to) {
  final out = List.of(list);
  final item = out.removeAt(from);
  out.insert(to > from ? to - 1 : to, item);
  return out;
}

/// Reorder, add, rename and delete categories. Everything is written to the phone first (offline works) and syncs later.
class ManageCatalogScreen extends StatefulWidget {
  const ManageCatalogScreen({super.key});

  @override
  State<ManageCatalogScreen> createState() => _ManageCatalogScreenState();
}

class _ManageCatalogScreenState extends State<ManageCatalogScreen> with ReloadOnSync {
  final Map<CatalogKind, List<Category>> _items = {for (final k in CatalogKind.values) k: []};
  final Map<CatalogKind, Map<String, int>> _use = {for (final k in CatalogKind.values) k: {}};
  CatalogKind _kind = CatalogKind.expense;
  bool _loading = true, _loaded = false;
  String? _error;
  final Set<String> _deleting = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  Future<void> reloadFromSync() => _load(quiet: true);

  /// Reads the local database only; works with no connection.
  Future<void> _load({bool quiet = false}) async {
    if (!quiet) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final cats = context.read<CategoryRepository>();
      final expenses = context.read<ExpenseRepository>(), incomes = context.read<IncomeRepository>();
      final exp = await cats.getCategories(type: 'expense'), inc = await cats.getCategories(type: 'income');
      final eUse = <String, int>{}, iUse = <String, int>{};
      try {
        for (final e in await expenses.getExpenses()) {
          eUse.update(normalizeName(e.categoryKey), (v) => v + 1, ifAbsent: () => 1);
        }
        for (final i in await incomes.getIncomes()) {
          iUse.update(normalizeName(i.category), (v) => v + 1, ifAbsent: () => 1);
        }
      } catch (_) {/* counts are a nicety */}
      if (!mounted) return;
      setState(() {
        _items[CatalogKind.expense] = exp;
        _items[CatalogKind.income] = inc;
        _use[CatalogKind.expense] = eUse;
        _use[CatalogKind.income] = iUse;
        _loading = false;
        _loaded = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not read your categories from this phone. Try again.';
        _loading = false;
      });
    }
  }

  void _toast(String m, {SnackBarAction? action}) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m), action: action));

  List<Category> get _list => _items[_kind]!;
  int _usage(Category c) => _use[_kind]![normalizeName(c.name)] ?? 0;

  Future<void> _reorder(int from, int to) async {
    final next = moveItem(_list, from, to);
    final kind = _kind;
    setState(() => _items[kind] = next);
    try {
      await context.read<CategoryRepository>().reorderCategories(kind.name, [for (final c in next) c.id]);
    } catch (_) {
      if (mounted) _toast('Could not save the new order. Try again.');
      await _load(quiet: true);
    }
  }

  /// Saved on the phone at once; if the server later refuses it (e.g. the name exists on another device)
  /// it shows up under Settings → Sync → Needs attention.
  Future<bool> _create(String name) async {
    try {
      await context.read<CategoryRepository>().createCategory(name, _kind.name);
      if (!mounted) return true;
      _toast('Added "${capitalize(name)}" at the end of your list');
      await _load(quiet: true);
      return true;
    } catch (_) {
      if (mounted) _toast('Could not add the category. Try again.');
    }
    return false;
  }

  Future<bool> _rename(Category c, String name) async {
    try {
      await context.read<CategoryRepository>().renameCategory(c.id, name);
      if (!mounted) return true;
      await _load(quiet: true);
      return true;
    } on CategoryInUseException {
      if (mounted) _toast('Transactions or budgets use "${capitalize(c.name)}", so its name is locked.');
    } on CategoryNameTakenException {
      if (mounted) _toast('"${capitalize(name)}" already exists.');
    } catch (_) {
      if (mounted) _toast('Could not rename it. Try again.');
    }
    return false;
  }

  Future<void> _openSheet({Category? edit}) async {
    final existing = [for (final c in _list) if (c.id != edit?.id) c.name];
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _NameSheet(
        kind: _kind,
        existing: existing,
        edit: edit,
        used: edit == null ? 0 : _usage(edit),
        onSave: (n) => edit == null ? _create(n) : _rename(edit, n),
      ),
    );
  }

  /// Confirm first, then delete on the phone at once with an Undo. If the server refuses it, it appears under Needs attention.
  Future<void> _confirmDelete(Category c) async {
    if (_deleting.contains(c.id)) return;
    final name = capitalize(c.name);
    final used = _usage(c);
    final builtIn = isDefaultCategory(c);
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(builtIn ? 'Hide "$name"?' : 'Delete "$name"?'),
        content: Text(
          '${used > 0 ? 'It is used by $used transaction${used == 1 ? '' : 's'}. ' : ''}'
          'Existing transactions keep the "$name" label and stay in your reports. You just will not be able to pick it for new ones.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Keep it')),
          TextButton(onPressed: () => Navigator.pop(d, true), child: Text(builtIn ? 'Hide' : 'Delete', style: TextStyle(color: AppTheme.money(d, income: false)))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final kind = _kind, index = _list.indexWhere((x) => x.id == c.id);
    setState(() => _deleting.add(c.id));
    try {
      await context.read<CategoryRepository>().deleteCategory(c.id);
      if (!mounted) return;
      setState(() => _items[kind] = [for (final x in _items[kind]!) if (x.id != c.id) x]);
      _toast('${builtIn ? 'Hid' : 'Deleted'} "$name"', action: SnackBarAction(label: 'Undo', onPressed: () => _undo(c, kind, index)));
    } catch (_) {
      if (mounted) _toast('Could not delete it. Try again.');
    } finally {
      if (mounted) setState(() => _deleting.remove(c.id));
    }
  }

  Future<void> _undo(Category c, CatalogKind kind, int index) async {
    try {
      final repo = context.read<CategoryRepository>();
      final back = await repo.createCategory(c.name, kind.name);
      final rows = await repo.getCategories(type: kind.name);
      final ids = [for (final x in rows) if (x.id != back.id) x.id];
      ids.insert(index.clamp(0, ids.length), back.id);
      await repo.reorderCategories(kind.name, ids);
      if (mounted) await _load(quiet: true);
    } catch (_) {
      if (mounted) _toast('Could not bring it back. Add it again from the + button.');
    }
  }

  Widget _message(IconData icon, String title, String? body, {String? action, VoidCallback? onAction}) => ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(32),
        children: [
          const SizedBox(height: 40),
          Icon(icon, size: 52, color: AppTheme.sub(context)),
          const SizedBox(height: 16),
          Text(title, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
          if (body != null) ...[
            const SizedBox(height: 8),
            Text(body, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
          ],
          if (action != null) ...[
            const SizedBox(height: 16),
            Center(child: ElevatedButton(onPressed: onAction, child: Text(action))),
          ],
        ],
      );

  Widget _row(int index, Category c) {
    final t = Theme.of(context).textTheme;
    final used = _usage(c);
    final v = catVisual(c.name);
    final sub = [
      isDefaultCategory(c) ? 'Built in' : 'Yours',
      used == 0 ? 'Unused' : '$used transaction${used == 1 ? '' : 's'}',
    ].join(' · ');
    return Material(
      key: ValueKey(c.id),
      color: Colors.transparent,
      child: InkWell(
        onTap: () => _openSheet(edit: c),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 64),
          child: Row(children: [
            IconTile(icon: v.icon, color: v.color),
            const SizedBox(width: 12),
            Expanded(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(capitalize(c.name), style: t.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(sub, style: t.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
              ]),
            ),
            IconButton(
              tooltip: 'Delete ${capitalize(c.name)}',
              icon: Icon(Icons.delete_outline, color: AppTheme.money(context, income: false)),
              onPressed: () => _confirmDelete(c),
            ),
            ReorderableDragStartListener(
              index: index,
              child: Semantics(
                label: 'Reorder ${capitalize(c.name)}',
                child: Container(
                  key: ValueKey('drag_${c.id}'),
                  width: 44,
                  height: 48,
                  alignment: Alignment.center,
                  child: Icon(Icons.drag_handle, color: AppTheme.sub(context)),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    Widget body;
    if (_loading && !_loaded) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_error != null && !_loaded) {
      body = _message(Icons.error_outline, _error!, null, action: 'Retry', onAction: _load);
    } else if (_list.isEmpty) {
      body = _message(Icons.category_outlined, 'No categories yet', 'Add one and it shows up when you log a transaction.',
          action: 'Add a category', onAction: _openSheet);
    } else {
      body = RefreshIndicator(
        onRefresh: _load,
        child: ReorderableListView.builder(
          key: ValueKey('list_${_kind.name}'),
          buildDefaultDragHandles: false,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
          itemCount: _list.length,
          onReorder: _reorder,
          itemBuilder: (_, i) => _row(i, _list[i]),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Categories')),
      floatingActionButton: _loaded ? FloatingActionButton.extended(onPressed: _openSheet, icon: const Icon(Icons.add), label: const Text('Add category')) : null,
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: SizedBox(
            width: double.infinity,
            child: SegmentedButton<CatalogKind>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: CatalogKind.expense, label: Text('Expense')),
                ButtonSegment(value: CatalogKind.income, label: Text('Income')),
              ],
              selected: {_kind},
              onSelectionChanged: (s) => setState(() => _kind = s.first),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
          child: Text('Drag the handles to set the order. The first ones show on the Add page.', style: Theme.of(context).textTheme.bodySmall),
        ),
        Expanded(child: body),
      ]),
    );
  }
}

/// Add (edit == null) or rename a category.
class _NameSheet extends StatefulWidget {
  final CatalogKind kind;
  final List<String> existing;
  final Category? edit;
  final int used;
  final Future<bool> Function(String name) onSave;
  const _NameSheet({required this.kind, required this.existing, required this.edit, required this.used, required this.onSave});

  @override
  State<_NameSheet> createState() => _NameSheetState();
}

class _NameSheetState extends State<_NameSheet> {
  late final _c = TextEditingController(text: widget.edit == null ? '' : capitalize(widget.edit!.name));
  bool _busy = false;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  bool get _locked => widget.edit != null && widget.used > 0;

  Future<void> _submit() async {
    final name = normalizeName(_c.text);
    if (_busy || name.isEmpty || validateCatalogName(name, widget.existing) != null) return;
    if (widget.edit != null && name == widget.edit!.name) return Navigator.pop(context);
    setState(() => _busy = true);
    final ok = await widget.onSave(name);
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context);
    } else {
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.edit != null;
    final name = normalizeName(_c.text);
    final err = validateCatalogName(name, widget.existing);
    final v = catVisual(name);
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(editing ? 'Rename category' : 'New ${widget.kind.name} category', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 16),
          Row(children: [
            IconTile(icon: v.icon, color: v.color),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: _c,
                autofocus: !_locked,
                enabled: !_busy && !_locked,
                maxLength: 60,
                textCapitalization: TextCapitalization.sentences,
                textInputAction: TextInputAction.done,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _submit(),
                decoration: InputDecoration(labelText: 'Name', hintText: 'e.g. Pets', errorText: err, counterText: ''),
              ),
            ),
          ]),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _locked
                  ? '${widget.used} transaction${widget.used == 1 ? ' uses' : 's use'} this name, so it cannot be renamed. Add a new category and hide this one instead.'
                  : 'The icon is picked from the name.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          const SizedBox(height: 16),
          ElevatedButton(
            onPressed: (_busy || _locked || name.isEmpty || err != null) ? null : _submit,
            child: _busy
                ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                : Text(editing ? 'Save name' : 'Add ${name.isEmpty ? 'category' : '"${capitalize(name)}"'}'),
          ),
        ]),
      ),
    );
  }
}
