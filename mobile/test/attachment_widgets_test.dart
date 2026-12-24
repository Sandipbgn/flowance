import 'dart:io';
import 'package:flowance/core/constants/app_theme.dart';
import 'package:flowance/core/local/db_provider.dart';
import 'package:flowance/core/local/local_attachment_repository.dart';
import 'package:flowance/core/repositories/attachment_files.dart';
import 'package:flowance/models/attachment_model.dart';
import 'package:flowance/screens/attachments/attachment_viewer.dart';
import 'package:flowance/widgets/attachment_strip.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Uint8List jpeg(int pad) => Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0, 4, 0, 0, 0xFF, 0xDA, 0, 2, ...List.filled(10 + pad, 1), 0xFF, 0xD9]);

/// Real file IO completes outside the fake clock: alternate real waiting and frames until the async chain is done.
Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 12; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pump();
  }
}

void main() {
  sqfliteFfiInit();
  late Directory tmp;
  late AttachmentController c;
  var n = 0;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('att_w');
    attachmentDirOverride = () async => Directory('${tmp.path}/attachments');
    DBProvider.opener = () => databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
        options: OpenDatabaseOptions(version: DBProvider.schemaVersion, onCreate: DBProvider.onCreate, singleInstance: false));
    await DBProvider().close();
    c = AttachmentController();
  });
  tearDown(() async {
    await DBProvider().close();
    attachmentDirOverride = null;
    await tmp.delete(recursive: true);
  });

  Widget host(Widget child, {double scale = 1}) => MaterialApp(
        theme: AppTheme.lightTheme,
        builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: w!),
        home: Scaffold(body: Padding(padding: const EdgeInsets.all(16), child: child)),
      );

  testWidgets('empty state invites an action; add via gallery shows a thumbnail, up to 5, then no add tile', (t) async {
    await t.pumpWidget(host(AttachmentField(controller: c, picker: (_) async => jpeg(n++)), scale: 1.5));
    expect(find.text('+ Add photo'), findsOneWidget);
    for (var i = 0; i < 5; i++) {
      await t.tap(find.byKey(const ValueKey('attachment_add')));
      await t.pumpAndSettle();
      expect(find.text('Take photo'), findsOneWidget);
      expect(find.text('Choose from gallery'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('pick_gallery')));
      await t.pumpAndSettle();
      await settle(t);
    }
    expect(c.drafts.length, 5);
    expect(find.byKey(const ValueKey('thumb_remove')), findsNWidgets(5));
    expect(find.byKey(const ValueKey('attachment_add')), findsNothing);
    await t.runAsync(c.discard);
  });

  testWidgets('remove asks first; Keep keeps, Remove deletes the draft file', (t) async {
    await t.pumpWidget(host(AttachmentField(controller: c, picker: (_) async => jpeg(1))));
    await t.runAsync(() => c.addBytes(jpeg(2)));
    await t.pump();
    final name = c.drafts.single.localPath;
    await t.tap(find.byKey(const ValueKey('thumb_remove')));
    await t.pumpAndSettle();
    expect(find.text('Remove this photo?'), findsOneWidget);
    await t.tap(find.text('Keep'));
    await t.pumpAndSettle();
    expect(c.items.length, 1);
    await t.tap(find.byKey(const ValueKey('thumb_remove')));
    await t.pumpAndSettle();
    await t.tap(find.text('Remove'));
    await settle(t);
    expect(c.items, isEmpty);
    expect(File('${tmp.path}/attachments/$name').existsSync(), isFalse);
  });

  testWidgets('camera not available: friendly message, nothing added', (t) async {
    await t.pumpWidget(host(AttachmentField(controller: c, picker: (s) async => throw PlatformException(code: 'no_available_camera'))));
    await t.tap(find.byKey(const ValueKey('attachment_add')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('pick_camera')));
    await t.pumpAndSettle();
    expect(find.textContaining("camera isn't available"), findsOneWidget);
    expect(c.items, isEmpty);
  });

  testWidgets('an unsupported file (GIF) is refused with a message', (t) async {
    await t.pumpWidget(host(AttachmentField(controller: c, picker: (_) async => Uint8List.fromList('GIF89a....'.codeUnits))));
    await t.tap(find.byKey(const ValueKey('attachment_add')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('pick_gallery')));
    await t.pumpAndSettle();
    expect(find.text('Only JPEG or PNG photos can be attached.'), findsOneWidget);
  });

  testWidgets('cancelling the picker changes nothing', (t) async {
    await t.pumpWidget(host(AttachmentField(controller: c, picker: (_) async => null)));
    await t.tap(find.byKey(const ValueKey('attachment_add')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('pick_gallery')));
    await t.pumpAndSettle();
    expect(c.items, isEmpty);
  });

  testWidgets('commit / discard through the controller: drafts leave no orphan files', (t) async {
    await t.runAsync(() async {
      await c.addBytes(jpeg(3));
      await c.addBytes(jpeg(4));
      expect(Directory('${tmp.path}/attachments').listSync().length, 2);
      await c.discard();
      expect(Directory('${tmp.path}/attachments').listSync(), isEmpty);
      await c.addBytes(jpeg(5));
      await c.commit('expense', 'e1');
      expect(c.items.length, 1);
      expect(c.drafts, isEmpty);
      final c2 = AttachmentController();
      await c2.load('expense', 'e1');
      expect(c2.items.single.ownerId, 'e1');
      await c2.remove(c2.items.single); // marked, not applied until commit
      expect(c2.dirty, isTrue);
      expect((await c.repository.forOwner('expense', 'e1')).length, 1);
      await c2.commit('expense', 'e1');
      expect(await c.repository.forOwner('expense', 'e1'), isEmpty);
    });
  });

  testWidgets('viewer: pager, failed download shows Try again and then the photo', (t) async {
    final repo = LocalAttachmentRepository();
    late Attachment local;
    await t.runAsync(() async {
      local = await repo.saveDraft(jpeg(6));
    });
    final remote = Attachment(id: 'r1', ownerType: 'expense', ownerId: 'e', mime: 'image/jpeg', size: 1, sha256: 'a' * 64, uploadState: 'uploaded', downloaded: false, createdAt: DateTime.now());
    await t.pumpWidget(MaterialApp(home: AttachmentViewer(items: [remote, local], repository: repo)));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pump();
    expect(find.text('Photo 1 of 2'), findsOneWidget);
    expect(find.text('Connect to the internet to view this photo.'), findsOneWidget);
    expect(find.byKey(const ValueKey('viewer_retry')), findsOneWidget);
    expect(find.byTooltip('Close'), findsOneWidget);
    expect(find.byKey(const ValueKey('viewer_delete')), findsNothing); // no onDelete = read-only
  });
}

