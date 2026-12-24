import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart' show sha256;
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import '../../models/attachment_model.dart';
import '../repositories/attachment_files.dart';
import '../sync/attachment_transport.dart';
import '../sync/outbox.dart';
import 'db_provider.dart';
import 'entity_specs.dart';

/// Attachments: one SQLite row (+ outbox op) and one private file per image. Files are copied into the app's
/// private attachments directory only; nothing is ever written to shared storage.
class LocalAttachmentRepository {
  final DBProvider dbProvider;
  static const _uuid = Uuid();
  LocalAttachmentRepository({DBProvider? provider}) : dbProvider = provider ?? DBProvider();

  /// Strips metadata, enforces the 5 MB limit and stores the file. No DB row yet: the caller keeps the draft and
  /// either [commit]s it or [discardDrafts]. A crash in between leaves only a file, removed by [sweep].
  Future<Attachment> saveDraft(Uint8List raw) async {
    final clean = sanitizeImage(raw);
    if (clean.bytes.length > maxAttachmentBytes) throw AttachmentException('This photo is too large (max 5 MB).');
    final id = _uuid.v4();
    final name = '$id.${clean.mime == 'image/png' ? 'png' : 'jpg'}';
    await File(p.join((await attachmentsDir()).path, name)).writeAsBytes(clean.bytes, flush: true);
    return Attachment(
      id: id,
      localPath: name,
      mime: clean.mime,
      size: clean.bytes.length,
      sha256: sha256.convert(clean.bytes).toString(),
      createdAt: DateTime.now(),
    );
  }

  Future<void> discardDrafts(Iterable<Attachment> drafts) async {
    for (final a in drafts) {
      await _deleteFile(a.localPath);
    }
  }

  /// Saves [add] and deletes [removeIds] for one transaction in ONE SQLite transaction, with their outbox ops
  /// (a create for a never-synced attachment that is removed again cancels out). Max 5 per transaction.
  Future<void> commit(String ownerType, String ownerId, {List<Attachment> add = const [], List<String> removeIds = const []}) async {
    if (add.isEmpty && removeIds.isEmpty) return;
    final d = await dbProvider.database;
    final gone = <String>[];
    await d.transaction((t) async {
      final existing = await t.query('attachments', where: 'ownerType = ? AND ownerId = ?', whereArgs: [ownerType, ownerId]);
      final removing = existing.where((r) => removeIds.contains(r['id'])).toList();
      if (existing.length - removing.length + add.length > maxAttachmentsPerTransaction) {
        throw AttachmentException('You can attach up to $maxAttachmentsPerTransaction photos.');
      }
      for (final r in removing) {
        await t.delete('attachments', where: 'id = ?', whereArgs: [r['id']]);
        await Outbox.append(t, entity: 'attachment', id: r['id'] as String, op: 'delete');
        gone.add(r['localPath'] as String? ?? '');
      }
      for (final a in add) {
        final row = a.withOwner(ownerType, ownerId).toRow()..['uploadState'] = 'pending'..['downloaded'] = 1;
        await t.insert('attachments', row, conflictAlgorithm: ConflictAlgorithm.replace);
        await Outbox.append(t, entity: 'attachment', id: a.id, op: 'create', payload: specAttachment.toData(row));
      }
    });
    for (final f in gone) {
      await _deleteFile(f);
    }
    Outbox.notifyChanged();
  }

  Future<List<Attachment>> forOwner(String ownerType, String ownerId) async {
    final d = await dbProvider.database;
    final rows = await d.query('attachments', where: 'ownerType = ? AND ownerId = ?', whereArgs: [ownerType, ownerId], orderBy: 'createdAt, id');
    return rows.map(Attachment.fromRow).toList();
  }

  /// Every attachment on this phone (profile stats).
  Future<int> count() async => Sqflite.firstIntValue(await (await dbProvider.database).rawQuery('SELECT COUNT(*) FROM attachments')) ?? 0;

  Future<Attachment?> byId(String id) async {
    final d = await dbProvider.database;
    final rows = await d.query('attachments', where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : Attachment.fromRow(rows.first);
  }

  /// The file if the bytes are on this device, else null.
  Future<File?> fileOf(Attachment a) async {
    if (a.localPath.isEmpty) return null;
    final f = File(p.join((await attachmentsDir()).path, p.basename(a.localPath)));
    return await f.exists() ? f : null;
  }

  /// Local-first: the file when present, otherwise downloads it (verified against the metadata) and keeps it.
  /// Throws [AttachmentException] with a retry-friendly message.
  Future<File> open(Attachment a, AttachmentTransport? blobs) async {
    final local = await fileOf(a);
    if (local != null) return local;
    if (blobs == null) throw AttachmentException('Connect to the internet to view this photo.');
    final Uint8List bytes;
    try {
      bytes = await blobs.download(a.id);
    } catch (e) {
      throw AttachmentException('Could not load this photo. Check your connection and try again.');
    }
    if (bytes.length != a.size || sha256.convert(bytes).toString() != a.sha256) {
      throw AttachmentException('This photo could not be verified. Try again later.');
    }
    final name = '${a.id}.${a.mime == 'image/png' ? 'png' : 'jpg'}';
    final f = File(p.join((await attachmentsDir()).path, name));
    await f.writeAsBytes(bytes, flush: true);
    final d = await dbProvider.database;
    await d.update('attachments', {'localPath': name, 'downloaded': 1}, where: 'id = ?', whereArgs: [a.id]);
    return f;
  }

  // ---- upload queue (driven by the SyncEngine) ----

  /// Rows whose bytes are here, not uploaded yet, and whose metadata already reached the server (no queued op).
  Future<List<Attachment>> uploadable() async {
    final d = await dbProvider.database;
    final rows = await d.rawQuery("SELECT * FROM attachments WHERE uploadState = 'pending' AND downloaded = 1 "
        "AND id NOT IN (SELECT entityId FROM outbox WHERE entity = 'attachment') ORDER BY createdAt");
    return rows.map(Attachment.fromRow).toList();
  }

  /// Everything that still has to be uploaded (including rows whose metadata is not pushed yet).
  static Future<int> pendingUploads(DatabaseExecutor x) async =>
      Sqflite.firstIntValue(await x.rawQuery("SELECT COUNT(*) FROM attachments WHERE uploadState = 'pending' AND downloaded = 1")) ?? 0;

  Future<void> setUploadState(String id, String state) async {
    final d = await dbProvider.database;
    await d.update('attachments', {'uploadState': state}, where: 'id = ?', whereArgs: [id]);
  }

  /// Failed uploads go back in the queue (the "Retry" badge).
  Future<void> retryUpload(String id) async {
    final d = await dbProvider.database;
    await d.update('attachments', {'uploadState': 'pending'}, where: "id = ? AND uploadState = 'failed'", whereArgs: [id]);
    Outbox.notifyChanged();
  }

  Future<Uint8List> bytesOf(Attachment a) async => (await fileOf(a))!.readAsBytes();

  // ---- cleanup ----

  /// Removes (1) rows whose expense/income no longer exists, with their queued ops, and (2) files no row points to
  /// (older than [grace], so a draft being edited right now is safe). Returns the number of files deleted.
  Future<int> sweep({Duration grace = const Duration(hours: 1)}) async {
    final d = await dbProvider.database;
    await d.transaction((t) async {
      for (final r in await t.rawQuery(
          "SELECT id FROM attachments WHERE (ownerType = 'expense' AND ownerId NOT IN (SELECT id FROM expenses)) "
          "OR (ownerType = 'income' AND ownerId NOT IN (SELECT id FROM income))")) {
        await t.delete('attachments', where: 'id = ?', whereArgs: [r['id']]);
        await t.delete('outbox', where: "entity = 'attachment' AND entityId = ? AND op = 'create'", whereArgs: [r['id']]);
      }
    });
    final keep = {for (final r in await d.query('attachments', columns: ['localPath'])) r['localPath'] as String? ?? ''};
    var n = 0;
    final dir = await attachmentsDir();
    final cutoff = DateTime.now().subtract(grace);
    await for (final e in dir.list()) {
      if (e is! File || keep.contains(p.basename(e.path))) continue;
      if ((await e.stat()).modified.isAfter(cutoff)) continue;
      await e.delete();
      n++;
    }
    return n;
  }

  Future<void> _deleteFile(String name) async {
    if (name.isEmpty) return;
    final f = File(p.join((await attachmentsDir()).path, p.basename(name)));
    if (await f.exists()) await f.delete();
  }
}
