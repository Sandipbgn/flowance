import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_theme.dart';
import '../../core/repositories/expense_repository.dart';
import '../../core/services/api_client.dart';
import '../../core/services/finance_api.dart';
import '../../widgets/ui.dart';

enum CatalogKind { expense, income, method }

/// Lower-cased, trimmed, inner whitespace collapsed: how the server compares names.
String normalizeName(String s) => s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

/// Live duplicate / validity check shared by the add sheet and tests.
String? validateCatalogName(String raw, Iterable<String> existing) {
  final n = normalizeName(raw);
  if (n.isEmpty) return null; // nothing typed yet: no error, button stays disabled
  if (n.length > 50) return 'Use 50 characters or fewer';
  if (existing.map(normalizeName).contains(n)) return '"${capitalize(n)}" already exists';
  return null;
}

class ManageCatalogScreen extends StatefulWidget {
  const ManageCatalogScreen({super.key});

  @override
  State<ManageCatalogScreen> createState() => _ManageCatalogScreenState();
}

class _ManageCatalogScreenState extends State<ManageCatalogScreen> {
  final _search = TextEditingController();
  final Map<CatalogKind, List<Json>> _items = {for (final k in CatalogKind.values) k: []};
  Map<String, int> _catUse = {}; // expense category -> count (local expenses)
  Map<String, int> _methodUse = {};
  CatalogKind _kind = CatalogKind.expense;
  bool _loading = true;
  bool _loaded = false;
  String? _error;
  final Set<String> _deleting = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final api = context.read<FinanceApi>();
      final repo = context.read<ExpenseRepository>();
      final r = await Future.wait([api.categories(type: 'expense'), api.categories(type: 'income'), api.paymentMethods()]);
      final cats = <String, int>{}, methods = <String, int>{};
      try {
        for (final e in await repo.getExpenses()) {
          cats.update(normalizeName(e.categoryKey), (v) => v + 1, ifAbsent: () => 1);
          final m = e.paymentMethod;
          if (m != null && m.isNotEmpty) methods.update(normalizeName(m), (v) => v + 1, ifAbsent: () => 1);
        }
      } catch (_) {/* counts are a nicety */}
      if (!mounted) return;
      setState(() {
        _items[CatalogKind.expense] = r[0];
        _items[CatalogKind.income] = r[1];
        _items[CatalogKind.method] = r[2];
        _catUse = cats;
        _methodUse = methods;
        _loading = false;
        _loaded = true;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not load your categories. Check your connection and retry.';
        _loading = false;
      });
    }
  }

  void _toast(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  String get _noun => _kind == CatalogKind.method ? 'payment method' : 'category';

  int? _usage(Json item) {
    final n = normalizeName('${item['name']}');
    return switch (_kind) {
      CatalogKind.expense => _catUse[n] ?? 0,
      CatalogKind.method => _methodUse[n] ?? 0,
      CatalogKind.income => null, // income lives on the server only
    };
  }

  Future<bool> _create(String name) async {
    final api = context.read<FinanceApi>();
    try {
      if (_kind == CatalogKind.method) {
        await api.createPaymentMethod(name);
      } else {
        await api.createCategory(name, _kind.name);
      }
      if (!mounted) return true;
      _toast('Added "${capitalize(name)}"');
      await _load();
      return true;
    } on ApiException catch (e) {
      if (mounted) _toast(e.message);
    } catch (_) {
      if (mounted) _toast('Could not add the $_noun. Check your connection and try again.');
    }
    return false;
  }

  Future<void> _add() async {
    final existing = (_items[_kind] ?? []).map((e) => '${e['name']}').toList();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _AddSheet(kind: _kind, existing: existing, onCreate: _create),
    );
  }

  /// Confirm first; the row only disappears after the server accepts the delete.
  Future<bool> _confirmDelete(Json item) async {
    final id = '${item['id']}';
    if (_deleting.contains(id)) return false;
    final name = capitalize('${item['name']}');
    final used = _usage(item);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Delete "$name"?'),
        content: Text(
          _kind == CatalogKind.method
              ? '${used != null && used > 0 ? 'It is used by $used transaction${used == 1 ? '' : 's'}. ' : ''}'
                  'Those transactions keep "$name" as their payment method. You just will not be able to pick it for new ones.'
              : '${used != null && used > 0 ? 'It is used by $used transaction${used == 1 ? '' : 's'}. ' : ''}'
                  'Existing transactions keep the "$name" label and stay in your reports. You just will not be able to pick it for new ones.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep it')),
          TextButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text('Delete', style: TextStyle(color: AppTheme.money(c, income: false))),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return false;
    setState(() => _deleting.add(id));
    try {
      final api = context.read<FinanceApi>();
      _kind == CatalogKind.method ? await api.deletePaymentMethod(id) : await api.deleteCategory(id);
      if (!mounted) return true;
      setState(() => _items[_kind]!.removeWhere((e) => '${e['id']}' == id));
      _toast('Deleted "$name"');
      return true;
    } on ApiException catch (e) {
      if (mounted) _toast(e.message);
    } catch (_) {
      if (mounted) _toast('Could not delete it. Check your connection and try again.');
    } finally {
      if (mounted) setState(() => _deleting.remove(id));
    }
    return false;
  }

  List<Json> get _visible {
    final q = normalizeName(_search.text);
    final list = <Json>[...(_items[_kind] ?? [])]
      ..sort((a, b) {
        // custom first (they are the ones you manage), then A-Z
        final d = (a['userId'] == null ? 1 : 0) - (b['userId'] == null ? 1 : 0);
        return d != 0 ? d : '${a['name']}'.compareTo('${b['name']}');
      });
    return q.isEmpty ? list : list.where((e) => normalizeName('${e['name']}').contains(q)).toList();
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

  Widget _row(Json item) {
    final t = Theme.of(context).textTheme;
    final name = '${item['name']}';
    final isDefault = item['userId'] == null;
    final used = _usage(item);
    final v = _kind == CatalogKind.method ? const CatVisual(Icons.account_balance_wallet_outlined, AppTheme.indigo) : catVisual(name);
    final sub = [
      isDefault ? 'Built in' : 'Yours',
      if (used != null) used == 0 ? 'Unused' : '$used transaction${used == 1 ? '' : 's'}',
    ].join(' · ');
    final tile = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 60),
      child: Row(children: [
        IconTile(icon: v.icon, color: v.color),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(capitalize(name), style: t.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(sub, style: t.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
          ]),
        ),
        if (isDefault)
          Tooltip(message: 'Built-in items cannot be deleted', child: Icon(Icons.lock_outline, size: 18, color: AppTheme.sub(context)))
        else
          IconButton(
            tooltip: 'Delete ${capitalize(name)}',
            icon: Icon(Icons.delete_outline, color: AppTheme.money(context, income: false)),
            onPressed: () => _confirmDelete(item),
          ),
      ]),
    );
    if (isDefault) return tile;
    return Dismissible(
      key: ValueKey('${item['id']}'),
      direction: DismissDirection.endToStart,
      confirmDismiss: (_) => _confirmDelete(item),
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        color: AppTheme.money(context, income: false).withOpacity(0.15),
        child: Icon(Icons.delete_outline, color: AppTheme.money(context, income: false)),
      ),
      child: GestureDetector(onLongPress: () => _confirmDelete(item), child: tile),
    );
  }

  @override
  Widget build(BuildContext context) {
    Widget body;
    if (_loading && !_loaded) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_error != null && !_loaded) {
      body = _message(Icons.cloud_off_outlined, _error!, null, action: 'Retry', onAction: _load);
    } else {
      final all = _items[_kind] ?? [];
      final list = _visible;
      if (all.isEmpty) {
        body = _message(Icons.category_outlined, 'No ${_noun}s yet', 'Add one and it shows up when you log a transaction.',
            action: 'Add a $_noun', onAction: _add);
      } else if (list.isEmpty) {
        body = _message(Icons.search_off, 'No match for "${_search.text.trim()}"', 'Check the spelling, or add it as a new $_noun.',
            action: 'Add "${capitalize(_search.text.trim())}"', onAction: _add);
      } else {
        body = ListView.separated(
          physics: const AlwaysScrollableScrollPhysics(),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
          itemCount: list.length,
          separatorBuilder: (_, __) => Divider(height: 1, color: AppTheme.rule(context)),
          itemBuilder: (_, i) => _row(list[i]),
        );
      }
      body = RefreshIndicator(onRefresh: _load, child: body);
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Categories & payment methods')),
      floatingActionButton: _loaded
          ? FloatingActionButton.extended(onPressed: _add, icon: const Icon(Icons.add), label: Text('Add $_noun'))
          : null,
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: SizedBox(
            width: double.infinity,
            child: SegmentedButton<CatalogKind>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: CatalogKind.expense, label: Text('Expense')),
                ButtonSegment(value: CatalogKind.income, label: Text('Income')),
                ButtonSegment(value: CatalogKind.method, label: Text('Payment')),
              ],
              selected: {_kind},
              onSelectionChanged: (s) => setState(() {
                _kind = s.first;
                _search.clear();
              }),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: TextField(inputFormatters: [LengthLimitingTextInputFormatter(100)],
            controller: _search,
            onChanged: (_) => setState(() {}),
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: 'Search ${_noun}s',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(tooltip: 'Clear search', icon: const Icon(Icons.close), onPressed: () => setState(_search.clear)),
            ),
          ),
        ),
        Expanded(child: body),
      ]),
    );
  }
}

class _AddSheet extends StatefulWidget {
  final CatalogKind kind;
  final List<String> existing;
  final Future<bool> Function(String name) onCreate;
  const _AddSheet({required this.kind, required this.existing, required this.onCreate});

  @override
  State<_AddSheet> createState() => _AddSheetState();
}

class _AddSheetState extends State<_AddSheet> {
  final _c = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final name = normalizeName(_c.text);
    if (_busy || name.isEmpty || validateCatalogName(name, widget.existing) != null) return;
    setState(() => _busy = true);
    final ok = await widget.onCreate(name);
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context);
    } else {
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isMethod = widget.kind == CatalogKind.method;
    final name = normalizeName(_c.text);
    final err = validateCatalogName(name, widget.existing);
    final v = isMethod ? const CatVisual(Icons.account_balance_wallet_outlined, AppTheme.indigo) : catVisual(name);
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(isMethod ? 'New payment method' : 'New ${widget.kind.name} category', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 16),
          Row(children: [
            IconTile(icon: v.icon, color: v.color),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: _c,
                autofocus: true,
                enabled: !_busy,
                maxLength: 60,
                textCapitalization: TextCapitalization.sentences,
                textInputAction: TextInputAction.done,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _submit(),
                decoration: InputDecoration(
                  labelText: 'Name',
                  hintText: isMethod ? 'e.g. eSewa' : 'e.g. Pets',
                  errorText: err,
                  counterText: '',
                ),
              ),
            ),
          ]),
          if (!isMethod && name.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('The icon is picked from the name.', style: Theme.of(context).textTheme.bodySmall),
            ),
          const SizedBox(height: 16),
          ElevatedButton(
            onPressed: (_busy || name.isEmpty || err != null) ? null : _submit,
            child: _busy
                ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                : Text('Add ${name.isEmpty ? (isMethod ? 'payment method' : 'category') : '"${capitalize(name)}"'}'),
          ),
        ]),
      ),
    );
  }
}
