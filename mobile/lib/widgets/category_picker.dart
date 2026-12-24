import 'package:flutter/material.dart';
import '../core/constants/app_theme.dart';
import 'ui.dart';

// ---- pure logic (unit tested) ----

const kMaxNameLength = 30;

/// Names ranked by how often they appear in [history] (newest first); ties go to the more recent.
List<String> usageOrder(List<String> history) {
  final count = <String, int>{};
  final first = <String, int>{};
  for (var i = 0; i < history.length; i++) {
    count[history[i]] = (count[history[i]] ?? 0) + 1;
    first.putIfAbsent(history[i], () => i);
  }
  final keys = count.keys.toList()
    ..sort((a, b) => count[a] != count[b] ? count[b]!.compareTo(count[a]!) : first[a]!.compareTo(first[b]!));
  return keys;
}

/// At most [max] names for the compact grid: [history] ranks first (pass empty to keep exactly the given order), then the rest in order.
/// A [selected] name outside the cut replaces the last tile so the choice is always visible.
List<String> quickItems(List<String> all, List<String> history, String? selected, {int max = 7}) {
  final ranked = usageOrder(history).where(all.contains).toList();
  final out = [...ranked, ...all.where((c) => !ranked.contains(c))].take(max).toList();
  if (selected != null && all.contains(selected) && !out.contains(selected)) {
    out.isEmpty ? out.add(selected) : out[out.length - 1] = selected;
  }
  return out;
}

/// Distinct most recently used names (newest first) that still exist.
List<String> recentItems(List<String> all, List<String> history, {int max = 5}) =>
    history.where(all.contains).toSet().take(max).toList();

/// Names containing [query] (case-insensitive), in the order given (the user's own order).
List<String> filterNames(List<String> all, String query) {
  final q = query.trim().toLowerCase();
  return all.where((n) => n.toLowerCase().contains(q)).toList();
}

/// Error text for a new name, or null when fine.
String? validateNewName(String raw, List<String> existing) {
  final n = raw.trim();
  if (n.isEmpty) return 'Type a name first.';
  if (n.length > kMaxNameLength) return 'Keep it to $kMaxNameLength characters or fewer.';
  if (existing.any((e) => e.toLowerCase() == n.toLowerCase())) return '"$n" already exists. Pick it from the list.';
  return null;
}

// ---- UI ----

double _tileHeight(BuildContext context) => 76 + (MediaQuery.textScalerOf(context).scale(12.5) - 12.5) * 2;

/// Compact category grid: quick tiles plus a final "More" tile.
class CategoryGrid extends StatelessWidget {
  final List<String> quick;
  final String? selected;
  final ValueChanged<String> onSelect;
  final VoidCallback onMore;
  const CategoryGrid({super.key, required this.quick, required this.selected, required this.onSelect, required this.onMore});

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) => GridView.count(
        crossAxisCount: 3,
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        childAspectRatio: (box.maxWidth - 16) / 3 / _tileHeight(context), // own width, not the screen's: the grid also lives in a width-capped sheet
        children: [
          for (final c in quick) CatTile(name: c, selected: c == selected, onTap: () => onSelect(c)),
          CatTile(name: 'More', icon: Icons.apps_rounded, color: AppTheme.indigo, selected: false, onTap: onMore),
        ],
      ));
}

class CatTile extends StatelessWidget {
  final String name;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;
  final Color? color;
  const CatTile({super.key, required this.name, required this.selected, required this.onTap, this.icon, this.color});

  @override
  Widget build(BuildContext context) {
    final v = catVisual(name);
    final dark = AppTheme.isDark(context);
    return Semantics(
      button: true,
      selected: selected,
      label: capitalize(name),
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          decoration: BoxDecoration(
            color: selected ? AppTheme.indigo.withOpacity(dark ? 0.25 : 0.1) : AppTheme.card(context),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: selected ? AppTheme.indigo : AppTheme.rule(context), width: selected ? 1.8 : 1),
          ),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            IconTile(icon: icon ?? v.icon, color: color ?? v.color, size: 36),
            const SizedBox(height: 5),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(capitalize(name), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Opens the search / recent / all sheet. Returns the chosen (or newly created) name.
/// [onCreate] returns an error message, or null when the item was created.
Future<String?> showPickSheet(
  BuildContext context, {
  required String title,
  required List<String> items,
  required List<String> recent,
  required String? selected,
  required String noun,
  required Future<String?> Function(String name) onCreate,
  bool icons = true,
  VoidCallback? onManage,
}) =>
    showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: AppTheme.card(context),
      builder: (_) => _PickSheet(title: title, items: items, recent: recent, selected: selected, noun: noun, onCreate: onCreate, icons: icons, onManage: onManage),
    );

class _PickSheet extends StatefulWidget {
  final String title, noun;
  final List<String> items, recent;
  final String? selected;
  final Future<String?> Function(String) onCreate;
  final bool icons;
  final VoidCallback? onManage;
  const _PickSheet({required this.title, required this.items, required this.recent, required this.selected, required this.noun, required this.onCreate, required this.icons, this.onManage});

  @override
  State<_PickSheet> createState() => _PickSheetState();
}

class _PickSheetState extends State<_PickSheet> {
  final _q = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final name = _q.text.trim();
    final bad = validateNewName(name, widget.items);
    if (bad != null) return setState(() => _error = bad);
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final err = await widget.onCreate(name);
    if (!mounted) return;
    if (err == null) {
      Navigator.of(context).pop(name);
    } else {
      setState(() {
        _busy = false;
        _error = err;
      });
    }
  }

  Widget _row(String n) {
    final on = n == widget.selected;
    final v = catVisual(n);
    return ListTile(
      key: ValueKey('pick_$n'),
      minTileHeight: 52,
      leading: widget.icons ? IconTile(icon: v.icon, color: v.color, size: 36) : null,
      title: Text(capitalize(n), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: on ? FontWeight.w700 : FontWeight.w500)),
      trailing: on ? const Icon(Icons.check_circle, color: AppTheme.indigo) : null,
      selected: on,
      onTap: () => Navigator.of(context).pop(n),
    );
  }

  Widget _head(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
        child: Text(t, style: Theme.of(context).textTheme.labelLarge?.copyWith(color: AppTheme.sub(context))),
      );

  @override
  Widget build(BuildContext context) {
    final query = _q.text.trim();
    final hits = filterNames(widget.items, query);
    final showRecent = query.isEmpty && widget.recent.isNotEmpty;
    final exact = widget.items.any((e) => e.toLowerCase() == query.toLowerCase());
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.8,
        minChildSize: 0.4,
        maxChildSize: 0.95,
        builder: (context, scroll) => Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Row(children: [
              Expanded(child: Text(widget.title, style: Theme.of(context).textTheme.titleLarge)),
              if (widget.onManage != null)
                TextButton.icon(
                  key: const ValueKey('manage_categories'),
                  icon: const Icon(Icons.tune, size: 18),
                  label: const Text('Manage categories'),
                  onPressed: () {
                    Navigator.of(context).pop();
                    widget.onManage!();
                  },
                ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: TextField(
              controller: _q,
              maxLength: kMaxNameLength,
              textInputAction: TextInputAction.search,
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: (_) {
                if (hits.length == 1) Navigator.of(context).pop(hits.first);
              },
              decoration: InputDecoration(
                hintText: 'Search or add a ${widget.noun}',
                prefixIcon: const Icon(Icons.search),
                counterText: '',
                errorText: _error,
                suffixIcon: query.isEmpty ? null : IconButton(tooltip: 'Clear search', icon: const Icon(Icons.close), onPressed: () => setState(_q.clear)),
              ),
            ),
          ),
          Expanded(
            child: ListView(
              controller: scroll,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.only(bottom: 16),
              children: [
                if (showRecent) ...[_head('Recent'), for (final n in widget.recent) _row(n)],
                if (hits.isNotEmpty) ...[_head(query.isEmpty ? 'All, in your order' : 'Results'), for (final n in hits) _row(n)],
                if (hits.isEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 28, 24, 8),
                    child: Text('No ${widget.noun} matches "$query".', textAlign: TextAlign.center, style: TextStyle(color: AppTheme.sub(context))),
                  ),
                if (query.isNotEmpty && !exact)
                  ListTile(
                    key: const ValueKey('pick_create'),
                    minTileHeight: 56,
                    leading: _busy
                        ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5))
                        : const Icon(Icons.add_circle_outline, color: AppTheme.indigo),
                    title: Text('Add "$query" as new ${widget.noun}', style: const TextStyle(fontWeight: FontWeight.w700, color: AppTheme.indigo)),
                    onTap: _busy ? null : _create,
                  ),
              ],
            ),
          ),
        ]),
      ),
    );
  }
}
