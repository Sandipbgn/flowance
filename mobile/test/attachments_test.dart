import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart' show sha256;
import 'package:flowance/core/local/db_provider.dart';
import 'package:flowance/core/local/local_attachment_repository.dart';
import 'package:flowance/core/local/local_expense_repository.dart';
import 'package:flowance/core/repositories/attachment_files.dart';
import 'package:flowance/core/sync/outbox.dart';
import 'package:flowance/core/sync/sync_engine.dart';
import 'package:flowance/models/attachment_model.dart';
import 'package:flowance/models/expense_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'support/fake_sync_server.dart';

/// Minimal JPEG: SOI, JFIF (APP0), EXIF with fake GPS (APP1), XMP-ish APP1, a comment, ICC (APP2), scan, EOI.
Uint8List jpegWithExif([int pad = 0]) {
  List<int> seg(int marker, List<int> body) => [0xFF, marker, (body.length + 2) >> 8, (body.length + 2) & 0xFF, ...body];
  return Uint8List.fromList([
    0xFF, 0xD8,
    ...seg(0xE0, 'JFIF\x00'.codeUnits),
    ...seg(0xE1, 'Exif\x00\x00GPSLatitude=27.7,85.3'.codeUnits),
    ...seg(0xE1, 'http://ns.adobe.com/xap/1.0/\x00<x:xmpmeta/>'.codeUnits),
    ...seg(0xFE, 'taken at home'.codeUnits),
    ...seg(0xE2, 'ICC_PROFILE\x00'.codeUnits),
    ...seg(0xDB, List.filled(65, 1)),
    0xFF, 0xDA, 0x00, 0x02, ...List.filled(20 + pad, 0x11), 0xFF, 0xD9,
  ]);
}

Uint8List pngWithText() {
  List<int> chunk(String type, List<int> data) =>
      [(data.length >> 24) & 255, (data.length >> 16) & 255, (data.length >> 8) & 255, data.length & 255, ...type.codeUnits, ...data, 0, 0, 0, 0];
  return Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, ...chunk('IHDR', List.filled(13, 0)), ...chunk('tEXt', 'GPS\x0027.7'.codeUnits), ...chunk('eXIf', [1, 2, 3]), ...chunk('IDAT', [9, 9]), ...chunk('IEND', [])]);
}

bool contains(Uint8List b, String needle) => String.fromCharCodes(b).contains(needle);

void main() {
  sqfliteFfiInit();
  late Directory tmp;
  late FakeSyncServer server;
  late SyncEngine engine;
  late LocalAttachmentRepository repo;
  late LocalExpenseRepository expenses;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('att_test');
    attachmentDirOverride = () async => Directory('${tmp.path}/attachments');
    DBProvider.opener = () => databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
        options: OpenDatabaseOptions(version: DBProvider.schemaVersion, onCreate: DBProvider.onCreate, onUpgrade: DBProvider.onUpgrade, singleInstance: false));
    await DBProvider().close();
    server = FakeSyncServer();
    engine = SyncEngine(db: DBProvider(), transport: server, isAuthenticated: () => true, observeLifecycle: false, debounce: const Duration(hours: 1));
    repo = LocalAttachmentRepository();
    expenses = LocalExpenseRepository();
  });

  tearDown(() async {
    engine.stop();
    await DBProvider().close();
    attachmentDirOverride = null;
    await tmp.delete(recursive: true);
  });

  Future<String> newExpense() async => (await expenses.createExpense(Expense(
          id: '', amount: 5, description: 'x', category: ExpenseCategory.food, date: DateTime(2025, 3, 1), createdAt: DateTime.now(), updatedAt: DateTime.now())))!
      .id;
  Future<List<Map<String, Object?>>> q(String sql) async => (await DBProvider().database).rawQuery(sql);
  Future<List<String>> files() async {
    final d = Directory('${tmp.path}/attachments');
    return await d.exists() ? (await d.list().toList()).map((e) => e.path.split('/').last).toList() : [];
  }

  group('privacy: metadata stripping', () {
    test('JPEG: EXIF/GPS, XMP and comments go; JFIF, ICC, tables and image data stay', () {
      final out = sanitizeImage(jpegWithExif()).bytes;
      expect(contains(out, 'GPSLatitude'), isFalse);
      expect(contains(out, 'Exif'), isFalse);
      expect(contains(out, 'xmpmeta'), isFalse);
      expect(contains(out, 'taken at home'), isFalse);
      expect(contains(out, 'JFIF'), isTrue);
      expect(contains(out, 'ICC_PROFILE'), isTrue);
      expect(out.sublist(out.length - 2), [0xFF, 0xD9]);
      expect(out.length, lessThan(jpegWithExif().length));
    });
    test('PNG: text and EXIF chunks go', () {
      final r = sanitizeImage(pngWithText());
      expect(r.mime, 'image/png');
      expect(contains(r.bytes, 'tEXt'), isFalse);
      expect(contains(r.bytes, 'eXIf'), isFalse);
      expect(contains(r.bytes, 'IDAT'), isTrue);
      expect(contains(r.bytes, 'IEND'), isTrue);
    });
    test('unknown formats and damaged files are refused with a readable message', () {
      expect(() => sanitizeImage(Uint8List.fromList('GIF89a....'.codeUnits)), throwsA(isA<AttachmentException>()));
      expect(() => sanitizeImage(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE1, 0xFF, 0xFF, 0, 0])), throwsA(isA<AttachmentException>()));
    });
  });

  group('repository', () {
    test('saveDraft writes only inside the attachments dir, stripped, hashed', () async {
      final d = await repo.saveDraft(jpegWithExif());
      expect(await files(), [d.localPath]);
      expect(d.localPath, endsWith('.jpg'));
      final bytes = await File('${tmp.path}/attachments/${d.localPath}').readAsBytes();
      expect(contains(bytes, 'GPSLatitude'), isFalse);
      expect(d.size, bytes.length);
      expect(d.sha256, sha256.convert(bytes).toString());
      expect(await q('SELECT * FROM attachments'), isEmpty); // a draft is not a row
    });

    test('too large is refused', () async {
      await expectLater(repo.saveDraft(jpegWithExif(maxAttachmentBytes)), throwsA(isA<AttachmentException>()));
      expect(await files(), isEmpty);
    });

    test('commit stores row + outbox create in one go; remove of a never-synced photo cancels out and deletes the file', () async {
      final e = await newExpense();
      final d = await repo.saveDraft(jpegWithExif());
      await repo.commit('expense', e, add: [d]);
      expect((await repo.forOwner('expense', e)).single.uploadState, 'pending');
      final ops = (await q("SELECT * FROM outbox WHERE entity = 'attachment'")).map(OutboxOp.fromRow).toList();
      expect(ops.single.op, 'create');
      expect(ops.single.payload, {'ownerType': 'expense', 'ownerId': e, 'mime': 'image/jpeg', 'size': d.size, 'sha256': d.sha256});
      await repo.commit('expense', e, removeIds: [d.id]);
      expect(await repo.forOwner('expense', e), isEmpty);
      expect(await q("SELECT * FROM outbox WHERE entity = 'attachment'"), isEmpty);
      expect(await files(), isEmpty);
    });

    test('max 5 per transaction (and nothing is half-saved)', () async {
      final e = await newExpense();
      final six = [for (var i = 0; i < 6; i++) await repo.saveDraft(jpegWithExif(i))];
      await expectLater(repo.commit('expense', e, add: six), throwsA(isA<AttachmentException>()));
      expect(await repo.forOwner('expense', e), isEmpty);
      await repo.commit('expense', e, add: six.take(5).toList());
      await expectLater(repo.commit('expense', e, add: [six.last]), throwsA(isA<AttachmentException>()));
      // swapping one for another is fine
      await repo.commit('expense', e, add: [six.last], removeIds: [six.first.id]);
      expect((await repo.forOwner('expense', e)).length, 5);
    });

    test('discardDrafts leaves no files', () async {
      final d = [await repo.saveDraft(jpegWithExif()), await repo.saveDraft(jpegWithExif(1))];
      await repo.discardDrafts(d);
      expect(await files(), isEmpty);
    });

    test('sweep: orphan files go (after the grace), young drafts and referenced files stay; rows of a deleted owner go with their op', () async {
      final e = await newExpense();
      final keep = await repo.saveDraft(jpegWithExif());
      await repo.commit('expense', e, add: [keep]);
      final stray = await repo.saveDraft(jpegWithExif(2));
      expect(await repo.sweep(), 0); // stray is young: maybe a draft being edited
      expect(await repo.sweep(grace: Duration.zero), 1);
      expect(await files(), [keep.localPath]);
      expect(stray.localPath, isNot(keep.localPath));
      await expenses.deleteExpense(e);
      await repo.sweep(grace: Duration.zero);
      expect(await q('SELECT * FROM attachments'), isEmpty);
      expect(await q("SELECT * FROM outbox WHERE entity = 'attachment'"), isEmpty);
      expect(await files(), isEmpty);
    });
  });

  group('sync: metadata + upload queue', () {
    Future<Attachment> attach(String e, [int pad = 0]) async {
      final d = await repo.saveDraft(jpegWithExif(pad));
      await repo.commit('expense', e, add: [d]);
      return d;
    }

    test('push sends the metadata, then the bytes; state becomes uploaded and the badge count drops', () async {
      final e = await newExpense();
      final a = await attach(e);
      await engine.syncNow();
      expect(server.rows.containsKey('attachment/${a.id}'), isTrue);
      expect(server.blobs[a.id], isNotNull);
      expect(sha256.convert(server.blobs[a.id]!).toString(), a.sha256);
      expect((await repo.byId(a.id))!.uploadState, 'uploaded');
      expect(engine.status.value.pendingUploads, 0);
      await engine.syncNow();
      expect(server.uploadLog, [a.id]); // never uploaded twice
    });

    test('offline: stays pending (counted), uploads when the network is back; survives an engine restart', () async {
      final e = await newExpense();
      final a = await attach(e);
      server.failUploadStatus = 0;
      await engine.syncNow();
      expect((await repo.byId(a.id))!.uploadState, 'pending');
      expect(engine.status.value.pendingUploads, 1);
      engine.stop();
      engine = SyncEngine(db: DBProvider(), transport: server, isAuthenticated: () => true, observeLifecycle: false, backoffBase: Duration.zero);
      server.failUploadStatus = null;
      await engine.syncNow();
      expect((await repo.byId(a.id))!.uploadState, 'uploaded');
      expect(engine.status.value.pendingUploads, 0);
    });

    test('a refused photo (415) becomes failed and is not retried until the user taps Retry', () async {
      final e = await newExpense();
      final a = await attach(e);
      server.failUploadStatus = 415;
      await engine.syncNow();
      expect((await repo.byId(a.id))!.uploadState, 'failed');
      await engine.syncNow();
      expect(server.uploadLog.length, 1);
      server.failUploadStatus = null;
      await repo.retryUpload(a.id);
      await engine.syncNow();
      expect((await repo.byId(a.id))!.uploadState, 'uploaded');
    });

    test('removing an uploaded photo sends a delete; the file goes', () async {
      final e = await newExpense();
      final a = await attach(e);
      await engine.syncNow();
      await repo.commit('expense', e, removeIds: [a.id]);
      expect(await files(), isEmpty);
      await engine.syncNow();
      expect(server.rows.containsKey('attachment/${a.id}'), isFalse);
    });

    test('another device: metadata arrives without the file, the viewer path downloads it lazily, verified', () async {
      final e = await newExpense();
      final a = await attach(e);
      await engine.syncNow();
      // second device = wipe local rows + files, pull again
      engine.stop();
      final d = await DBProvider().database;
      await d.delete('attachments');
      await d.delete('sync_state');
      await Directory('${tmp.path}/attachments').delete(recursive: true);
      engine = SyncEngine(db: DBProvider(), transport: server, isAuthenticated: () => true, observeLifecycle: false);
      await engine.syncNow();
      final remote = (await repo.byId(a.id))!;
      expect(remote.downloaded, isFalse);
      expect(remote.uploadState, 'uploaded');
      expect(await repo.fileOf(remote), isNull);
      expect(await files(), isEmpty);
      // offline first: friendly error, then success
      server.failDownload = const SocketException('offline');
      await expectLater(repo.open(remote, engine.blobs), throwsA(isA<AttachmentException>()));
      server.failDownload = null;
      final f = await repo.open(remote, engine.blobs);
      expect(sha256.convert(await f.readAsBytes()).toString(), a.sha256);
      expect((await repo.byId(a.id))!.downloaded, isTrue);
      // a tampered download is rejected and not kept
      await d.update('attachments', {'localPath': '', 'downloaded': 0});
      await f.delete();
      server.blobs[a.id] = jpegWithExif(7);
      await expectLater(repo.open((await repo.byId(a.id))!, engine.blobs), throwsA(isA<AttachmentException>()));
      expect(await files(), isEmpty);
    });

    test('a server-side delete (cascade or other device) removes the row; the sweep removes the file', () async {
      final e = await newExpense();
      final a = await attach(e);
      await engine.syncNow();
      server.remove('attachment', a.id);
      await engine.syncNow();
      expect(await repo.byId(a.id), isNull);
      await repo.sweep(grace: Duration.zero);
      expect(await files(), isEmpty);
    });

    test('resetRequired keeps photos that were never uploaded', () async {
      final e = await newExpense();
      final a = await attach(e);
      server.failUploadStatus = 0;
      await engine.syncNow();
      server.purgeHorizon = 1000;
      await (await DBProvider().database).insert('sync_state', {'key': 'cursor', 'value': '5'}, conflictAlgorithm: ConflictAlgorithm.replace);
      server.failUploadStatus = null;
      await engine.syncNow();
      expect((await repo.byId(a.id)), isNotNull);
      expect((await repo.byId(a.id))!.uploadState, 'uploaded');
    });
  });
}
