import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'secure_http.dart';

/// A from→to exchange rate. [stale] = could not be refreshed, this is the last good one from [asOf].
class ExchangeRate {
  final double value;
  final DateTime asOf;
  final String source;
  final bool stale;
  const ExchangeRate(this.value, this.asOf, this.source, {this.stale = false});
}

typedef _Table = ({Map<String, num> rates, DateTime asOf});

class _Source {
  final String name;
  final Uri Function(String base) url;
  final _Table Function(Object? json, String base) parse;
  const _Source(this.name, this.url, this.parse);
}

num? _num(Object? v) => v is num && v.isFinite && v > 0 ? v : null;

/// Public rate tables only: the request reveals the two currency codes (in the URL) and the device IP to the provider,
/// nothing else (decisions/phase4-currency.md, Amendment: live rate). Primary, then fallback, then the cached last good rate.
final _sources = [
  _Source(
    'Exchange Rate API',
    (b) => Uri.https('open.er-api.com', '/v6/latest/$b'),
    (j, b) {
      if (j is! Map || j['result'] != 'success' || j['rates'] is! Map) throw const FormatException();
      final t = (j['time_last_update_unix'] as num?)?.toInt();
      return (
        rates: {for (final e in (j['rates'] as Map).entries) if (_num(e.value) != null) '${e.key}'.toUpperCase(): e.value as num},
        asOf: t == null ? DateTime.now() : DateTime.fromMillisecondsSinceEpoch(t * 1000, isUtc: true).toLocal(),
      );
    },
  ),
  _Source(
    'fawazahmed0 currency-api',
    (b) => Uri.https('cdn.jsdelivr.net', '/npm/@fawazahmed0/currency-api@latest/v1/currencies/${b.toLowerCase()}.json'),
    (j, b) {
      final t = j is Map ? j[b.toLowerCase()] : null;
      if (j is! Map || t is! Map) throw const FormatException();
      return (
        rates: {for (final e in t.entries) if (_num(e.value) != null) '${e.key}'.toUpperCase(): e.value as num},
        asOf: DateTime.tryParse('${j['date']}')?.toLocal() ?? DateTime.now(),
      );
    },
  ),
];

class ExchangeRateService {
  ExchangeRateService({SecureHttp? http, SharedPreferences? prefs}) : _http = http ?? SecureHttp(), _prefs = prefs;
  final SecureHttp _http;
  final SharedPreferences? _prefs;

  static String _key(String f, String t) => 'fx.rate.$f.$t';
  static final _code = RegExp(r'^[A-Z]{3}$');

  /// Live rate (1 [from] = value [to]), else the cached last good one flagged stale, else null. Never throws on network problems.
  Future<ExchangeRate?> fetch(String from, String to) async {
    from = from.toUpperCase();
    to = to.toUpperCase();
    if (!_code.hasMatch(from) || !_code.hasMatch(to)) throw ArgumentError('Invalid currency code');
    if (from == to) throw ArgumentError('Same currency');
    for (final s in _sources) {
      try {
        final r = await _from(s, from, to);
        if (r == null) continue;
        await _save(from, to, r);
        return r;
      } catch (_) {} // try the next source
    }
    return _cached(from, to);
  }

  Future<ExchangeRate?> _from(_Source s, String from, String to) async {
    Future<_Table> table(String base) async => s.parse(await _http.getPublicJson(s.url(base)), base);
    final direct = await table(from);
    double? v = direct.rates[to]?.toDouble();
    var asOf = direct.asOf;
    if (v == null) {
      // Source lacks this pair directly: cross through USD (1 from = usd[to] / usd[from] to).
      final usd = await table('USD');
      final a = from == 'USD' ? 1 : usd.rates[from], b = to == 'USD' ? 1 : usd.rates[to];
      if (a == null || b == null) return null;
      v = b / a;
      asOf = usd.asOf;
    }
    if (!v.isFinite || v < 1e-6 || v > 1e6) return null; // implausible: treat as a failed source
    return ExchangeRate(v, asOf, s.name);
  }

  Future<void> _save(String f, String t, ExchangeRate r) async {
    final p = _prefs ?? await SharedPreferences.getInstance();
    await p.setString(_key(f, t), jsonEncode({'v': r.value, 't': r.asOf.millisecondsSinceEpoch, 's': r.source}));
  }

  Future<ExchangeRate?> _cached(String f, String t) async {
    try {
      final p = _prefs ?? await SharedPreferences.getInstance();
      final raw = p.getString(_key(f, t));
      if (raw == null) return null;
      final m = jsonDecode(raw) as Map;
      final v = (m['v'] as num).toDouble();
      if (!v.isFinite || v < 1e-6 || v > 1e6) return null;
      return ExchangeRate(v, DateTime.fromMillisecondsSinceEpoch((m['t'] as num).toInt()), '${m['s']}', stale: true);
    } catch (_) {
      return null;
    }
  }
}
