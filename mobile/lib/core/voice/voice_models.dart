import '../json_safe.dart';

enum VoiceKind { expense, income, transfer }

/// What `GET /voice/status` said (docs/decisions/phase5-voice.md).
class VoiceStatus {
  final bool enabled;
  final int maxSeconds, maxBytes;
  const VoiceStatus({required this.enabled, this.maxSeconds = 180, this.maxBytes = 6 * 1024 * 1024});

  factory VoiceStatus.fromJson(Json j) => VoiceStatus(
        enabled: j['enabled'] == true,
        maxSeconds: jInt(j['maxSeconds'], 180).clamp(10, 600),
        maxBytes: jInt(j['maxBytes'], 6 * 1024 * 1024),
      );
}

/// One transaction the server thinks it heard. Untrusted: every field is parsed defensively; the review screen is the gate.
class VoiceDraft {
  final String ref;
  final VoiceKind kind;
  final double amount;
  final String? currencyMentioned, category, suggestedNewCategory, account, toAccount;
  final DateTime? date;
  final String? dateText, dateCalendar, dateBs, note;
  final double confidence;
  final Set<String> warnings;
  const VoiceDraft({
    required this.ref,
    required this.kind,
    required this.amount,
    this.currencyMentioned,
    this.category,
    this.suggestedNewCategory,
    this.account,
    this.toAccount,
    this.date,
    this.dateText,
    this.dateCalendar,
    this.dateBs,
    this.note,
    this.confidence = 0,
    this.warnings = const {},
  });

  /// What [tryParse] reads back (a queued note keeps its drafts as JSON until the user reviews it).
  Json toJson() => {
        'ref': ref,
        'kind': kind.name,
        'amount': amount,
        'currencyMentioned': currencyMentioned,
        'category': category,
        'suggestedNewCategory': suggestedNewCategory,
        'account': account,
        'toAccount': toAccount,
        'date': date == null ? null : '${date!.year.toString().padLeft(4, '0')}-${date!.month.toString().padLeft(2, '0')}-${date!.day.toString().padLeft(2, '0')}',
        'dateText': dateText,
        'dateCalendar': dateCalendar,
        'dateBs': dateBs,
        'note': note,
        'confidence': confidence,
        'warnings': warnings.toList(),
      };

  /// Null when the object is not usable at all (unknown kind). Strings are capped; the amount must be finite and positive
  /// or it is dropped to 0 and flagged AMOUNT_UNCLEAR so the user has to fix it.
  static VoiceDraft? tryParse(Json j, int index) {
    final kind = switch (jStr(j['kind']).toLowerCase()) {
      'expense' => VoiceKind.expense,
      'income' => VoiceKind.income,
      'transfer' => VoiceKind.transfer,
      _ => null,
    };
    if (kind == null) return null;
    String? s(Object? v, int max) {
      final t = jStrOrNull(v)?.trim();
      return t == null || t.isEmpty ? null : (t.length > max ? t.substring(0, max) : t);
    }

    var amount = jNum(j['amount']);
    final warnings = <String>{
      for (final w in (j['warnings'] is List ? j['warnings'] as List : const [])) if (w is String) w,
    };
    if (!amount.isFinite || amount <= 0 || amount > 1e9) {
      amount = 0;
      warnings.add('AMOUNT_UNCLEAR');
    }
    final d = DateTime.tryParse(jStr(j['date']));
    return VoiceDraft(
      ref: s(j['ref'], 20) ?? 'd${index + 1}',
      kind: kind,
      amount: amount,
      currencyMentioned: s(j['currencyMentioned'], 10),
      category: s(j['category'], 60),
      suggestedNewCategory: s(j['suggestedNewCategory'], 40),
      account: s(j['account'], 60),
      toAccount: s(j['toAccount'], 60),
      date: d == null ? null : DateTime(d.year, d.month, d.day),
      dateText: s(j['dateText'], 60),
      dateCalendar: s(j['dateCalendar'], 2)?.toUpperCase(),
      dateBs: s(j['dateBs'], 10),
      note: s(j['note'], 200),
      confidence: jNum(j['confidence']).clamp(0, 1).toDouble(),
      warnings: warnings,
    );
  }
}

/// `POST /voice/parse` answer. The transcript is private: never logged, kept only in memory while the review screen is open.
class VoiceResult {
  final String transcript;
  final List<String> languages, warnings;
  final List<VoiceDraft> drafts;
  const VoiceResult({required this.transcript, this.languages = const [], this.warnings = const [], this.drafts = const []});

  Json toJson() => {'transcript': transcript, 'languages': languages, 'warnings': warnings, 'drafts': [for (final d in drafts) d.toJson()]};

  factory VoiceResult.fromJson(Json j) {
    final raw = j['drafts'] is List ? j['drafts'] as List : const [];
    final drafts = <VoiceDraft>[];
    for (var i = 0; i < raw.length && drafts.length < 20; i++) {
      final e = raw[i];
      final d = e is Map ? VoiceDraft.tryParse(Map<String, dynamic>.from(e), i) : null;
      if (d != null) drafts.add(d);
    }
    List<String> strings(Object? v) => [if (v is List) for (final e in v) if (e is String) e];
    return VoiceResult(
      transcript: jStr(j['transcript']),
      languages: strings(j['languages']),
      warnings: strings(j['warnings']),
      drafts: drafts,
    );
  }
}
