/// Type-safe readers for server JSON: a wrong-typed or missing field becomes a default
/// instead of throwing, so an odd or hostile response cannot crash the app.
typedef Json = Map<String, dynamic>;

String jStr(Object? v, [String d = '']) => v is String ? v : (v is num || v is bool ? '$v' : d);
String? jStrOrNull(Object? v) => v is String ? v : (v is num ? '$v' : null);
double jNum(Object? v, [double d = 0]) {
  final n = v is num ? v.toDouble() : double.tryParse('$v') ?? d;
  return n.isFinite ? n : d;
}

int jInt(Object? v, [int d = 0]) => v is int ? v : (v is num ? v.toInt() : int.tryParse('$v') ?? d);
DateTime jDate(Object? v) => DateTime.tryParse('$v') ?? DateTime.now();

/// The object at [v], or null when it is not a JSON object.
Json? jObj(Object? v) => v is Map ? Map<String, dynamic>.from(v) : null;

/// The objects in [v]; anything that is not a list of objects is dropped.
List<Json> jList(Object? v) => [if (v is List) for (final e in v) if (e is Map) Map<String, dynamic>.from(e)];
