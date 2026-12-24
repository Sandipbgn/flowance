import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:sqflite/sqflite.dart';
import '../core/constants/app_theme.dart';
import '../core/constants/currencies.dart';
import '../core/local/currency_conversion.dart';
import '../core/local/db_provider.dart';
import '../core/repositories/account_repository.dart';
import '../core/repositories/expense_repository.dart';
import '../core/repositories/income_repository.dart';
import '../core/repositories/transfer_repository.dart';
import '../core/services/exchange_rate_service.dart';
import '../core/services/export_service.dart';
import '../core/services/preferences_service.dart';
import '../core/sync/sync_engine.dart';
import 'settings_widgets.dart';
import 'ui.dart';

/// What the sheet did, for the caller's snackbar.
class CurrencyChangeOutcome {
  final String from, to;
  final ConversionResult? converted; // null = only the symbol changed
  const CurrencyChangeOutcome(this.from, this.to, [this.converted]);
}

/// Entry point for every "change currency" row: picker, then the Change currency sheet (relabel or convert),
/// or Undo first when a conversion from the last 24 h can still be reverted.
Future<void> changeCurrencyFlow(BuildContext context) async {
  final prefs = context.read<PreferencesService>();
  final engine = context.read<SyncEngine>();
  final messenger = ScaffoldMessenger.of(context);
  final db = await DBProvider().database;
  void refresh() => engine.dataVersion.value++;

  final snap = await CurrencyConversion.activeSnapshot(db);
  // The app died between the data commit and the preference write: the snapshot knows what the data is in.
  if (snap != null && prefs.currency != snap.toCurrency) await prefs.update({'currency': snap.toCurrency});
  if (snap != null && context.mounted) {
    final act = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _UndoOrChange(snap),
    );
    if (act == 'undo') {
      await undoConversion(db, prefs, messenger, refresh);
      return;
    }
    if (act != 'change') return;
  }
  if (!context.mounted) return;
  final code = await showCurrencySheet(context, prefs.currency);
  if (code == null || code == prefs.currency || !context.mounted) return;
  final out = await showModalBottomSheet<CurrencyChangeOutcome>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    enableDrag: false,
    builder: (_) => CurrencyChangeSheet(
      from: prefs.currency,
      to: code,
      db: db,
      prefs: prefs,
      rates: ExchangeRateService(),
      beforeConvert: () => engine.syncNow().timeout(const Duration(seconds: 15)),
      onBackup: () => exportTransactions(
          context.read<ExpenseRepository>(), context.read<IncomeRepository>(), context.read<TransferRepository>(), context.read<AccountRepository>()),
      onChanged: refresh,
    ),
  );
  if (out == null) return;
  final c = out.converted;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      duration: kUndoWindow, // stays until dismissed or the undo window ends
      showCloseIcon: true,
      content: Text(c == null ? 'Currency is now ${out.to}. Amounts were not changed.' : 'Converted ${c.changed} amounts to ${out.to}.'),
      action: c == null ? null : SnackBarAction(label: 'Undo', onPressed: () => undoConversion(db, prefs, messenger, refresh)),
    ));
}

/// Reverts the last conversion (rows edited since are left alone) and the currency; tells the user what happened.
Future<void> undoConversion(Database db, PreferencesService prefs, ScaffoldMessengerState messenger, VoidCallback refresh) async {
  String msg;
  try {
    final r = await CurrencyConversion.undo(db);
    if (r == null) {
      msg = 'The undo window has passed (24 hours).';
    } else {
      await prefs.update({'currency': r.fromCurrency});
      refresh();
      msg = 'Restored ${r.restored} amounts to ${r.fromCurrency}.'
          '${r.skipped > 0 ? ' ${r.skipped} were edited since and were left as they are.' : ''}';
    }
  } on ConversionException catch (e) {
    msg = e.message;
  } catch (_) {
    msg = 'Could not undo. Nothing was changed.';
  }
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg)));
}

class _UndoOrChange extends StatelessWidget {
  final SnapshotInfo s;
  const _UndoOrChange(this.s);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('You converted your amounts', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Text('${s.rowCount} amounts were converted from ${s.fromCurrency} to ${s.toCurrency}. You can undo this until '
              '${s.expiresAt.day}/${s.expiresAt.month} ${s.expiresAt.hour.toString().padLeft(2, '0')}:${s.expiresAt.minute.toString().padLeft(2, '0')}. '
              'Amounts you edited since stay as they are.'),
          const SizedBox(height: 16),
          FilledButton(onPressed: () => Navigator.pop(context, 'undo'), child: Text('Undo conversion to ${s.fromCurrency}')),
          const SizedBox(height: 8),
          OutlinedButton(onPressed: () => Navigator.pop(context, 'change'), child: const Text('Change currency again')),
        ]),
      );
}

class CurrencyChangeSheet extends StatefulWidget {
  final String from, to;
  final Database db;
  final PreferencesService prefs;

  /// Runs before converting (the app syncs first so other devices see the old state before the rewrite).
  final Future<void> Function()? beforeConvert;
  final Future<void> Function()? onBackup;
  final VoidCallback? onChanged;

  /// Live rate source for the Convert option; null = manual entry only.
  final ExchangeRateService? rates;
  const CurrencyChangeSheet({super.key, required this.from, required this.to, required this.db, required this.prefs, this.beforeConvert, this.onBackup, this.onChanged, this.rates});

  @override
  State<CurrencyChangeSheet> createState() => _CurrencyChangeSheetState();
}

class _CurrencyChangeSheetState extends State<CurrencyChangeSheet> {
  final _rateCtl = TextEditingController();
  bool _convert = false, _confirm = false, _swapped = false, _busy = false, _replaces = false;
  double _progress = 0;
  String? _error;
  PreviewData? _data;
  ExchangeRate? _live;
  bool _loadingRate = false, _rateFailed = false, _askedRate = false;
  int _rateReq = 0; // a newer request (or dispose) makes older answers ignored
  String? _autoText; // the text we put in the field from the live rate, to tell it from the user's own

  @override
  void initState() {
    super.initState();
    () async {
      try {
        final d = await CurrencyConversion.loadPreview(widget.db);
        final snap = await CurrencyConversion.activeSnapshot(widget.db);
        if (mounted) {
          setState(() {
          _data = d;
          _replaces = snap != null;
        });
        }
      } catch (_) {
        if (mounted) setState(() => _error = 'Could not read your data. Close this and try again.');
      }
    }();
  }

  @override
  void dispose() {
    _rateReq++;
    _rateCtl.dispose();
    super.dispose();
  }

  Currency get _fromC => currencyFor(widget.from);
  Currency get _toC => currencyFor(widget.to);

  /// Effective from→to rate, the typed one, or why it is unusable.
  (Rate?, String?) get _rate {
    if (_rateCtl.text.trim().isEmpty) return (null, null);
    try {
      final r = Rate.parse(_rateCtl.text);
      if (r.isOne) return (null, 'A rate of 1 changes nothing. Choose "My amounts are already in ${widget.to}".');
      return (_swapped ? r.inverse : r, null);
    } on FormatException catch (e) {
      return (null, e.message);
    }
  }

  ConversionPreview? get _preview {
    final r = _rate.$1, d = _data;
    return r == null || d == null ? null : computePreview(d, r);
  }

  bool get _canReview {
    final p = _preview;
    return p != null && p.overLimit == 0;
  }

  String _fmt(double v, Currency c) => formatCurrency(v, c);

  /// Live rate in the direction the field is showing.
  double? get _liveDir => _live == null ? null : (_swapped ? 1 / _live!.value : _live!.value);

  static String _plain(double v) {
    final t = v.toStringAsFixed(6).replaceFirst(RegExp(r'0+$'), '');
    return t.endsWith('.') ? t.substring(0, t.length - 1) : t;
  }

  Future<void> _loadRate() async {
    final svc = widget.rates;
    if (svc == null) return;
    final id = ++_rateReq;
    setState(() {
      _loadingRate = true;
      _rateFailed = false;
    });
    ExchangeRate? r;
    try {
      r = await svc.fetch(widget.from, widget.to);
    } catch (_) {}
    if (!mounted || id != _rateReq) return;
    setState(() {
      _loadingRate = false;
      _live = r;
      _rateFailed = r == null;
    });
    // Auto-fill only an empty field or one we filled ourselves; the user's own number is never overwritten.
    if (r != null && (_rateCtl.text.trim().isEmpty || _rateCtl.text == _autoText)) _useLive();
  }

  void _useLive() {
    final v = _liveDir;
    if (v == null) return;
    final t = _plain(v);
    if (t.isEmpty || t == '0') return;
    setState(() {
      _autoText = t;
      _rateCtl.text = t;
      _error = null;
    });
  }

  void _swap() {
    final wasAuto = _rateCtl.text == _autoText;
    setState(() => _swapped = !_swapped);
    if (wasAuto) _useLive();
  }

  /// Warning (never a block) when the typed from→to rate is far from the live one.
  String? get _farWarning {
    final r = _rate.$1, l = _live;
    if (r == null || l == null) return null;
    final off = (r.num.toDouble() / r.den.toDouble() / l.value - 1).abs();
    if (!off.isFinite || off <= 0.10) return null;
    return "This is ${(off * 100).round()}% away from ${l.stale ? 'the last known' : "today's"} rate. Check it?";
  }

  Future<void> _relabel() async {
    setState(() => _busy = true);
    try {
      await widget.db.transaction(clearCurrencySnapshot); // an older undo no longer matches the data
      await widget.prefs.update({'currency': widget.to});
      widget.onChanged?.call();
      if (mounted) Navigator.pop(context, CurrencyChangeOutcome(widget.from, widget.to));
    } catch (_) {
      if (mounted) {
        setState(() {
        _busy = false;
        _error = 'Could not change the currency. Try again.';
      });
      }
    }
  }

  Future<void> _run() async {
    final rate = _rate.$1;
    if (rate == null) return;
    setState(() {
      _busy = true;
      _error = null;
      _progress = 0;
    });
    try {
      try {
        await widget.beforeConvert?.call(); // offline or slow: carry on, everything is local first
      } catch (_) {}
      final res = await CurrencyConversion.convert(widget.db, rate,
          from: widget.from, to: widget.to, onProgress: (p) => mounted ? setState(() => _progress = p) : null);
      await widget.prefs.update({'currency': widget.to});
      widget.onChanged?.call();
      if (mounted) Navigator.pop(context, CurrencyChangeOutcome(widget.from, widget.to, res));
    } on ConversionException catch (e) {
      if (mounted) {
        setState(() {
        _busy = false;
        _confirm = false;
        _error = e.message;
      });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
        _busy = false;
        _error = 'Could not convert. Nothing was changed. Try again.';
      });
      }
    }
  }

  Future<void> _backup() async {
    try {
      await widget.onBackup?.call();
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not export a backup. Try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = _data?.counts;
    return PopScope(
      canPop: !_busy,
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Change currency', style: t.titleLarge),
            const SizedBox(height: 4),
            Text('${widget.from} to ${widget.to}', style: t.bodySmall),
            const SizedBox(height: 16),
            if (_confirm) ..._confirmStep(t, c) else ..._chooseStep(t, c),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: const TextStyle(color: AppTheme.errorColor, fontWeight: FontWeight.w600)),
            ],
          ]),
        ),
      ),
    );
  }

  Widget _option({required bool selected, required String title, required String body, required VoidCallback onTap, Widget? extra}) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: FlowCard(
          onTap: _busy ? null : onTap,
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(selected ? Icons.radio_button_checked : Icons.radio_button_off, color: selected ? AppTheme.indigo : AppTheme.textTertiaryColor),
              const SizedBox(width: 10),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(body, style: Theme.of(context).textTheme.bodySmall),
              ])),
            ]),
            if (extra != null) extra,
          ]),
        ),
      );

  List<Widget> _chooseStep(TextTheme t, ConversionCounts? c) {
    final from = widget.from, to = widget.to;
    final (rate, rateErr) = _rate;
    final p = _preview;
    return [
      Text('Your amounts are in $from today. Changing the currency can either keep the numbers or convert them.', style: t.bodyMedium),
      const SizedBox(height: 14),
      _option(
        selected: !_convert,
        title: 'My amounts are already in $to',
        body: 'Only the symbol changes. Rs 5,000 would show as ${_fmt(5000, _toC)}. Nothing is converted.',
        onTap: () => setState(() => _convert = false),
      ),
      _option(
        selected: _convert,
        title: 'Convert my existing amounts',
        body: 'Multiplies every amount you saved by an exchange rate you enter. You can undo it for 24 hours.',
        onTap: () {
          setState(() => _convert = true);
          if (!_askedRate) {
            _askedRate = true;
            _loadRate();
          }
        },
        extra: !_convert ? null : _rateBlock(t, rate, rateErr, p, c),
      ),
      const SizedBox(height: 4),
      if (!_convert) ...[
        Text('Use this only if the numbers you already saved are really in $to. Otherwise your history will be wrong.',
            style: const TextStyle(color: AppTheme.warningColor, fontWeight: FontWeight.w600)),
        const SizedBox(height: 14),
        FilledButton(onPressed: _busy || _data == null ? null : _relabel, child: Text('Change symbol to $to')),
      ] else
        FilledButton(onPressed: _canReview && !_busy ? () => setState(() => _confirm = true) : null, child: const Text('Review conversion')),
      const SizedBox(height: 12),
      Text(
          'Works offline and syncs when you are back online. Another device with unsynced changes in $from may show mixed amounts until it syncs.',
          style: t.bodySmall),
      if (_replaces && _convert) ...[
        const SizedBox(height: 8),
        Text('You converted recently. Converting again replaces that undo.', style: t.bodySmall?.copyWith(color: AppTheme.warningColor)),
      ],
    ];
  }

  Widget _rateBlock(TextTheme t, Rate? rate, String? err, ConversionPreview? p, ConversionCounts? c) {
    final a = _swapped ? widget.to : widget.from, b = _swapped ? widget.from : widget.to;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: TextField(
              controller: _rateCtl,
              enabled: !_busy,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')), LengthLimitingTextInputFormatter(14)],
              decoration: InputDecoration(labelText: '1 $a =', suffixText: b, errorText: err, errorMaxLines: 3, isDense: true),
              onChanged: (_) => setState(() => _error = null),
            ),
          ),
          IconButton(tooltip: 'Swap direction', icon: const Icon(Icons.swap_horiz), onPressed: _busy ? null : _swap),
        ]),
        const SizedBox(height: 4),
        if (widget.rates != null && (_loadingRate || _live != null || _rateFailed))
          _rateCard(t)
        else
          Text("Use today's rate from your bank or a currency site.", style: t.bodySmall),
        if (_farWarning != null) ...[
          const SizedBox(height: 6),
          Text(_farWarning!, style: const TextStyle(color: AppTheme.warningColor, fontWeight: FontWeight.w600)),
        ],
        if (p != null && c != null) ...[
          const SizedBox(height: 12),
          for (final s in p.samples)
            Text('${s.title}: ${_fmt(s.before, _fromC)} → ${_fmt(s.after, _toC)}', maxLines: 1, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 4),
          Text('Spent this month: ${_fmt(p.monthBefore, _fromC)} → ${_fmt(p.monthAfter, _toC)}', style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text('This changes ${c.transactions} transactions, ${c.transfers} transfers, ${c.accounts} accounts, ${c.budgets} budgets, ${c.goals} goals.'),
          const SizedBox(height: 4),
          Text('Amounts are rounded to cents; totals may differ by a few cents.', style: t.bodySmall),
          if (p.raisesTinyAmounts) Text('Amounts that would round to zero are raised to 0.01.', style: t.bodySmall),
          if (p.overLimit > 0)
            const Text('Some amounts would pass 1,000,000,000 after converting. Check the rate.', style: TextStyle(color: AppTheme.errorColor, fontWeight: FontWeight.w600)),
        ],
      ]),
    );
  }

  Widget _rateCard(TextTheme t) {
    final l = _live;
    final a = _swapped ? widget.to : widget.from, b = _swapped ? widget.from : widget.to;
    final own = l != null && _rateCtl.text.trim().isNotEmpty && _rateCtl.text != _autoText;
    final differs = l != null && _rateCtl.text != _autoText;
    final d = l == null ? null : DateFormat('d MMM').format(l.asOf);
    final String head, sub;
    if (_loadingRate) {
      head = "Getting today's rate…";
      sub = 'You can type a rate meanwhile.';
    } else if (l == null) {
      head = 'Could not get a live rate';
      sub = 'Type one, or try again.';
    } else {
      head = '1 $a = ${_plain(_liveDir!)} $b';
      sub = l.stale ? 'Last known rate from $d' : "Today's rate · from ${l.source} · updated $d";
    }
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
          decoration: BoxDecoration(color: AppTheme.indigo.withOpacity(0.08), borderRadius: BorderRadius.circular(12)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              if (_loadingRate)
                const Padding(padding: EdgeInsets.only(right: 10), child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))),
              Expanded(child: Text(head, style: const TextStyle(fontWeight: FontWeight.w700))),
              if (widget.rates != null)
                Semantics(
                  button: true,
                  label: 'Refresh rate',
                  child: IconButton(
                      tooltip: 'Refresh rate',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.refresh),
                      onPressed: _busy || _loadingRate ? null : _loadRate),
                ),
            ]),
            Padding(padding: const EdgeInsets.only(right: 8), child: Text(sub, style: t.bodySmall)),
            if (own) Padding(padding: const EdgeInsets.only(top: 2, right: 8), child: Text('You entered your own rate', style: t.bodySmall?.copyWith(fontWeight: FontWeight.w600))),
            if (differs && !_loadingRate) TextButton(onPressed: _busy ? null : _useLive, child: const Text('Use this rate')),
            if (l != null && l.source == 'Exchange Rate API')
              Padding(padding: const EdgeInsets.only(right: 8), child: Text('Rates by Exchange Rate API (exchangerate-api.com)', style: t.bodySmall?.copyWith(fontSize: 11))),
          ]),
      ),
    );
  }

  List<Widget> _confirmStep(TextTheme t, ConversionCounts? c) {
    final p = _preview;
    return [
      FlowCard(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('This rewrites all your amounts', style: t.titleMedium),
          const SizedBox(height: 6),
          Text('${c?.total ?? 0} saved amounts will be multiplied by the rate and your currency becomes ${widget.to}. '
              'It syncs to your other devices like any edit. You can undo it for 24 hours; amounts you edit afterwards are not undone.'),
          if (p != null && p.samples.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('${p.samples.first.title}: ${_fmt(p.samples.first.before, _fromC)} → ${_fmt(p.samples.first.after, _toC)}',
                style: const TextStyle(fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis),
          ],
        ]),
      ),
      const SizedBox(height: 14),
      if (_busy) ...[
        LinearProgressIndicator(value: _progress == 0 ? null : _progress),
        const SizedBox(height: 8),
        Text('Converting… ${(_progress * 100).round()}%. Keep the app open.'),
      ] else ...[
        OutlinedButton.icon(onPressed: widget.onBackup == null ? null : _backup, icon: const Icon(Icons.ios_share), label: const Text('Export a backup first')),
        const SizedBox(height: 8),
        FilledButton(onPressed: _run, child: const Text('Convert')),
        TextButton(onPressed: () => setState(() => _confirm = false), child: const Text('Back')),
      ],
    ];
  }
}
