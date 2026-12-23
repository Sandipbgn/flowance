import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import '../core/constants/app_theme.dart';
import '../core/constants/currencies.dart';
import 'ui.dart';

/// Small caption + one FlowCard holding [children] separated by hairlines.
class SettingsGroup extends StatelessWidget {
  final String? title;
  final List<Widget> children;
  const SettingsGroup({super.key, this.title, required this.children});

  @override
  Widget build(BuildContext context) {
    final divider = Divider(height: 1, color: AppTheme.rule(context));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (title != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
          child: Text(title!, style: Theme.of(context).textTheme.titleSmall),
        ),
      FlowCard(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        child: Column(children: [
          for (var i = 0; i < children.length; i++) ...[if (i > 0) divider, children[i]],
        ]),
      ),
    ]);
  }
}

/// Tappable row: icon tile, title, optional subtitle, chevron (or [trailing]).
class SettingsRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final Color? color;
  final Widget? trailing;
  const SettingsRow({super.key, required this.icon, required this.title, this.subtitle, this.onTap, this.color, this.trailing});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: Row(children: [
            IconTile(icon: icon, color: color ?? AppTheme.indigo),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: t.titleMedium),
                if (subtitle != null) Text(subtitle!, style: t.bodySmall),
              ]),
            ),
            if (trailing != null) trailing! else if (onTap != null) Icon(Icons.chevron_right, color: AppTheme.sub(context)),
          ]),
        ),
      ),
    );
  }
}

/// Switch row with a description underneath.
class SettingsSwitch extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  const SettingsSwitch({super.key, required this.icon, required this.title, required this.subtitle, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) => SettingsRow(
        icon: icon,
        title: title,
        subtitle: subtitle,
        onTap: onChanged == null ? null : () => onChanged!(!value),
        trailing: Switch(value: value, onChanged: onChanged),
      );
}

/// Searchable currency list in a bottom sheet. Returns the chosen code, or null if dismissed.
Future<String?> showCurrencySheet(BuildContext context, String selected) => showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _CurrencySheet(selected),
    );

class _CurrencySheet extends StatefulWidget {
  final String selected;
  const _CurrencySheet(this.selected);
  @override
  State<_CurrencySheet> createState() => _CurrencySheetState();
}

class _CurrencySheetState extends State<_CurrencySheet> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final q = _q.trim().toLowerCase();
    final list = [
      for (final c in kCurrencies)
        if (q.isEmpty || c.code.toLowerCase().contains(q) || c.name.toLowerCase().contains(q) || c.symbol.toLowerCase().contains(q)) c
    ];
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextField(inputFormatters: [LengthLimitingTextInputFormatter(100)],
            autofocus: true,
            decoration: const InputDecoration(hintText: 'Search by code, symbol or name', prefixIcon: Icon(Icons.search)),
            onChanged: (v) => setState(() => _q = v),
          ),
        ),
        Flexible(
          child: list.isEmpty
              ? const Padding(padding: EdgeInsets.all(32), child: Text('No currency matches. Try a different code or name.'))
              : ListView.builder(
                  shrinkWrap: true,
                  itemCount: list.length,
                  itemBuilder: (_, i) {
                    final c = list[i];
                    return ListTile(
                      leading: SizedBox(width: 44, child: Text(c.symbol, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
                      title: Text('${c.code} · ${c.name}', maxLines: 1, overflow: TextOverflow.ellipsis),
                      trailing: c.code == widget.selected ? const Icon(Icons.check, color: AppTheme.indigo) : null,
                      onTap: () => Navigator.pop(context, c.code),
                    );
                  },
                ),
        ),
      ]),
    );
  }
}
