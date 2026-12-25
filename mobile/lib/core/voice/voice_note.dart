import 'dart:convert';
import 'package:sqflite/sqflite.dart';
import '../local/db_provider.dart';
import 'voice_models.dart';

enum VoiceNoteStatus { queued, processing, ready, saved, dismissed, failed }

/// One row of `voice_notes`. All times are kept in UTC and read back in local time.
/// [expiresAt] depends on the status: queued/failed = when the recording is thrown away (7 days after recording),
/// ready = when it is saved automatically (24 hours after [readyAt]), saved/dismissed = when the row is purged (30 days).
class VoiceNote {
  final String id;
  final String? path;
  final DateTime recordedAt;
  final int durationMs, attempts;
  final VoiceNoteStatus status;
  final String? lastError, resultJson;
  final DateTime? readyAt, expiresAt;
  const VoiceNote({
    required this.id,
    this.path,
    required this.recordedAt,
    this.durationMs = 0,
    this.status = VoiceNoteStatus.queued,
    this.attempts = 0,
    this.lastError,
    this.readyAt,
    this.resultJson,
    this.expiresAt,
  });

  VoiceNote copyWith({
    VoiceNoteStatus? status,
    int? attempts,
    DateTime? readyAt,
    DateTime? expiresAt,
    String? resultJson,
    bool clearPath = false,
    bool clearError = false,
    String? lastError,
  }) =>
      VoiceNote(
        id: id,
        path: clearPath ? null : path,
        recordedAt: recordedAt,
        durationMs: durationMs,
        status: status ?? this.status,
        attempts: attempts ?? this.attempts,
        lastError: clearError ? null : (lastError ?? this.lastError),
        readyAt: readyAt ?? this.readyAt,
        resultJson: resultJson ?? this.resultJson,
        expiresAt: expiresAt ?? this.expiresAt,
      );

  bool get waiting => status == VoiceNoteStatus.queued || status == VoiceNoteStatus.processing || status == VoiceNoteStatus.failed;

  /// The drafts of a ready note; empty when there are none or the JSON is unreadable.
  VoiceResult? get result {
    try {
      final j = jsonDecode(resultJson ?? '');
      return j is Map ? VoiceResult.fromJson(Map<String, dynamic>.from(j)) : null;
    } catch (_) {
      return null;
    }
  }

  Map<String, Object?> toRow() => {
        'id': id,
        'path': path,
        'recordedAt': recordedAt.toUtc().toIso8601String(),
        'durationMs': durationMs,
        'status': status.name,
        'attempts': attempts,
        'lastError': lastError,
        'readyAt': readyAt?.toUtc().toIso8601String(),
        'resultJson': resultJson,
        'expiresAt': expiresAt?.toUtc().toIso8601String(),
      };

  static VoiceNote? fromRow(Map<String, Object?> r) {
    final rec = DateTime.tryParse('${r['recordedAt']}');
    if (rec == null) return null;
    DateTime? t(Object? v) => v == null ? null : DateTime.tryParse('$v')?.toLocal();
    return VoiceNote(
      id: '${r['id']}',
      path: r['path'] as String?,
      recordedAt: rec.toLocal(),
      durationMs: (r['durationMs'] as num?)?.toInt() ?? 0,
      status: VoiceNoteStatus.values.asNameMap()['${r['status']}'] ?? VoiceNoteStatus.failed,
      attempts: (r['attempts'] as num?)?.toInt() ?? 0,
      lastError: r['lastError'] as String?,
      readyAt: t(r['readyAt']),
      resultJson: r['resultJson'] as String?,
      expiresAt: t(r['expiresAt']),
    );
  }
}

/// Storage for [VoiceNote]s. Deliberately tiny: the queue does the thinking, this only keeps rows.
abstract class VoiceNoteRepository {
  Future<List<VoiceNote>> all(); // oldest recording first
  Future<void> put(VoiceNote n); // insert or replace
  Future<void> delete(String id);
  Future<void> clear();
}

class LocalVoiceNoteRepository implements VoiceNoteRepository {
  Future<Database> get _db => DBProvider().database;

  @override
  Future<List<VoiceNote>> all() async => [
        for (final r in await (await _db).query('voice_notes', orderBy: 'recordedAt'))
          if (VoiceNote.fromRow(r) case final n?) n
      ];

  @override
  Future<void> put(VoiceNote n) async => (await _db).insert('voice_notes', n.toRow(), conflictAlgorithm: ConflictAlgorithm.replace);

  @override
  Future<void> delete(String id) async => (await _db).delete('voice_notes', where: 'id = ?', whereArgs: [id]);

  @override
  Future<void> clear() async => (await _db).delete('voice_notes');
}
