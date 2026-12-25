import 'dart:async';
import 'dart:io';
import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:sqflite/sqflite.dart';
import '../sync/outbox.dart';
import 'currency_conversion.dart' show createCurrencySnapshotTables;
import 'entity_specs.dart';
import 'tx_history.dart' show createTxHistoryTable;

class DBProvider {
  static final DBProvider _instance = DBProvider._internal();
  factory DBProvider() => _instance;
  DBProvider._internal();

  static Database? _database;

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDB('flowance.db');
    return _database!;
  }

  /// Tests inject their own (e.g. in-memory sqflite_common_ffi) database here.
  @visibleForTesting
  static Future<Database> Function()? opener;

  /// Schema version; [onCreate]/[onUpgrade] are public so tests can open a database the same way.
  static const schemaVersion = 10;

  Future<Database> _initDB(String fileName) async {
    if (opener != null) return opener!();
    final String path = await dbPath(fileName);
    await _adoptLegacyDb(path, fileName);

    return await openDatabase(
      path,
      version: schemaVersion,
      onCreate: onCreate,
      onUpgrade: onUpgrade,
    );
  }

  /// App-private, non-backed-up folder. iOS: Application Support/secure is created in AppDelegate with
  /// NSFileProtectionComplete and excluded from backup. Android: files dir (backups disabled).
  static Future<String> dbPath(String fileName) async {
    final dir = Directory(join((await getApplicationSupportDirectory()).path, 'secure'));
    await dir.create(recursive: true);
    return join(dir.path, fileName);
  }

  /// Older versions kept the DB in Documents (iOS: included in iCloud/iTunes backups). Move it once.
  Future<void> _adoptLegacyDb(String path, String fileName) async {
    try {
      final old = File(join((await getApplicationDocumentsDirectory()).path, fileName));
      if (await old.exists() && !await File(path).exists()) {
        await old.rename(path);
      } else if (await old.exists()) {
        await old.delete();
      }
    } catch (_) {}
  }

  /// Closes and deletes the database files (logout / account deletion).
  Future<void> deleteFiles() async {
    await close();
    final path = await dbPath('flowance.db');
    for (final suffix in ['', '-wal', '-shm', '-journal']) {
      final f = File('$path$suffix');
      if (await f.exists()) await f.delete();
    }
  }

  static FutureOr<void> onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE expenses (
        id TEXT PRIMARY KEY,
        amount REAL NOT NULL,
        description TEXT NOT NULL,
        category TEXT NOT NULL,
        date TEXT NOT NULL,
        tags TEXT,
        paymentMethod TEXT,
        note TEXT,
        accountId TEXT,
        createdAt TEXT NOT NULL,
        updatedAt TEXT NOT NULL,
        synced INTEGER NOT NULL DEFAULT 0,
        deleted INTEGER NOT NULL DEFAULT 0
      )
    ''');
    // Create budgets table
    await db.execute('''
      CREATE TABLE budgets (
        id TEXT PRIMARY KEY,
        amount REAL NOT NULL,
        category TEXT NOT NULL,
        month INTEGER NOT NULL,
        year INTEGER NOT NULL,
        createdAt TEXT NOT NULL,
        updatedAt TEXT NOT NULL,
        synced INTEGER NOT NULL DEFAULT 0,
        deleted INTEGER NOT NULL DEFAULT 0
      )
    ''');

    // Create saving goals table
    await db.execute('''
      CREATE TABLE saving_goals (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        targetAmount REAL NOT NULL,
        currentAmount REAL NOT NULL,
        targetDate TEXT NOT NULL,
        description TEXT,
        iconName TEXT,
        createdAt TEXT NOT NULL,
        updatedAt TEXT NOT NULL,
        synced INTEGER NOT NULL DEFAULT 0,
        deleted INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await _createV5Tables(db);
    await _addV6(db);
    await _addV7(db);
    await createCurrencySnapshotTables(db);
    await _addV9(db);
    await createTxHistoryTable(db); // v10
  }

  /// v9: voice notes recorded offline (docs/decisions/phase6-voice-queue-history.md). `path` is the full path of the recording
  /// while it exists (null once parsed); times are UTC ISO strings; `resultJson` holds the parsed drafts (not transactions).
  static Future<void> _addV9(DatabaseExecutor db) async {
    await db.execute('CREATE TABLE IF NOT EXISTS voice_notes (id TEXT PRIMARY KEY, path TEXT, recordedAt TEXT NOT NULL, '
        "durationMs INTEGER NOT NULL DEFAULT 0, status TEXT NOT NULL DEFAULT 'queued', attempts INTEGER NOT NULL DEFAULT 0, "
        'lastError TEXT, readyAt TEXT, resultJson TEXT, expiresAt TEXT)');
  }

  /// v7: bill/image attachments. `localPath` is the FILE NAME inside <app support>/attachments (the container path
  /// changes between iOS updates); '' = bytes not on this device yet (downloaded = 0).
  static Future<void> _addV7(DatabaseExecutor db) async {
    await db.execute('CREATE TABLE IF NOT EXISTS attachments (id TEXT PRIMARY KEY, ownerType TEXT NOT NULL, ownerId TEXT NOT NULL, '
        "localPath TEXT NOT NULL DEFAULT '', mime TEXT NOT NULL, size INTEGER NOT NULL, sha256 TEXT NOT NULL, "
        "uploadState TEXT NOT NULL DEFAULT 'pending', downloaded INTEGER NOT NULL DEFAULT 0, createdAt TEXT NOT NULL)");
    await db.execute('CREATE INDEX IF NOT EXISTS attachments_owner ON attachments (ownerType, ownerId)');
  }

  /// v6: category order (user-chosen position; 0 = never ordered, so old rows keep working).
  static Future<void> _addV6(DatabaseExecutor db) async {
    final cols = await db.rawQuery('PRAGMA table_info(categories)');
    if (!cols.any((c) => c['name'] == 'sortOrder')) {
      await db.execute('ALTER TABLE categories ADD COLUMN sortOrder INTEGER NOT NULL DEFAULT 0');
    }
  }

  /// v5: offline-first tables. The old per-row `synced`/`deleted` columns stay but are unused.
  static Future<void> _createV5Tables(DatabaseExecutor db) async {
    const stamps = 'createdAt TEXT NOT NULL, updatedAt TEXT NOT NULL';
    await db.execute('CREATE TABLE IF NOT EXISTS income (id TEXT PRIMARY KEY, amount REAL NOT NULL, description TEXT NOT NULL, '
        'category TEXT NOT NULL, date TEXT NOT NULL, receivingMethod TEXT, note TEXT, tags TEXT, accountId TEXT, $stamps)');
    await db.execute('CREATE TABLE IF NOT EXISTS transfers (id TEXT PRIMARY KEY, fromAccountId TEXT NOT NULL, toAccountId TEXT NOT NULL, '
        'amount REAL NOT NULL, date TEXT NOT NULL, note TEXT, $stamps)');
    await db.execute('CREATE TABLE IF NOT EXISTS accounts (id TEXT PRIMARY KEY, name TEXT NOT NULL, type TEXT NOT NULL, '
        'openingBalance REAL NOT NULL DEFAULT 0, archived INTEGER NOT NULL DEFAULT 0, $stamps)');
    await db.execute('CREATE TABLE IF NOT EXISTS categories (id TEXT PRIMARY KEY, name TEXT NOT NULL, type TEXT NOT NULL, createdAt TEXT NOT NULL)');
    await db.execute('CREATE TABLE IF NOT EXISTS payment_methods (id TEXT PRIMARY KEY, name TEXT NOT NULL, createdAt TEXT NOT NULL)');
    await db.execute('CREATE TABLE IF NOT EXISTS outbox (seq INTEGER PRIMARY KEY AUTOINCREMENT, opId TEXT NOT NULL UNIQUE, '
        'entity TEXT NOT NULL, entityId TEXT NOT NULL, op TEXT NOT NULL, payload TEXT, attempts INTEGER NOT NULL DEFAULT 0, '
        "status TEXT NOT NULL DEFAULT 'pending', lastError TEXT, createdAt TEXT NOT NULL)");
    await db.execute('CREATE INDEX IF NOT EXISTS outbox_row ON outbox (entity, entityId)');
    await db.execute('CREATE TABLE IF NOT EXISTS sync_state (key TEXT PRIMARY KEY, value TEXT)');
  }

  /// Old unsynced rows become outbox ops; old soft-deleted rows become delete ops and are removed.
  static Future<void> _migrateLegacyFlags(DatabaseExecutor db) async {
    for (final spec in [specExpense, specBudget, specGoal]) {
      for (final r in await db.query(spec.table, where: 'deleted = 1', orderBy: 'updatedAt')) {
        await Outbox.append(db, entity: spec.entity, id: r['id'] as String, op: 'delete');
      }
      await db.delete(spec.table, where: 'deleted = 1');
      for (final r in await db.query(spec.table, where: 'synced = 0', orderBy: 'updatedAt')) {
        await Outbox.append(db, entity: spec.entity, id: r['id'] as String, op: 'update', payload: spec.toData(r));
      }
    }
  }

  static FutureOr<void> onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      // Add budgets table
      await db.execute('''
        CREATE TABLE IF NOT EXISTS budgets (
          id TEXT PRIMARY KEY,
          amount REAL NOT NULL,
          category TEXT NOT NULL,
          month INTEGER NOT NULL,
          year INTEGER NOT NULL,
          createdAt TEXT NOT NULL,
          updatedAt TEXT NOT NULL,
          synced INTEGER NOT NULL DEFAULT 0,
          deleted INTEGER NOT NULL DEFAULT 0
        )
      ''');

      // Add saving goals table
      await db.execute('''
        CREATE TABLE IF NOT EXISTS saving_goals (
          id TEXT PRIMARY KEY,
          name TEXT NOT NULL,
          targetAmount REAL NOT NULL,
          currentAmount REAL NOT NULL,
          targetDate TEXT NOT NULL,
          description TEXT,
          iconName TEXT,
          createdAt TEXT NOT NULL,
          updatedAt TEXT NOT NULL,
          synced INTEGER NOT NULL DEFAULT 0,
          deleted INTEGER NOT NULL DEFAULT 0
        )
      ''');
    }
    if (oldVersion < 3) {
      await db.execute('ALTER TABLE expenses ADD COLUMN paymentMethod TEXT');
      await db.execute('ALTER TABLE expenses ADD COLUMN note TEXT');
    }
    if (oldVersion < 4) {
      await db.execute('ALTER TABLE expenses ADD COLUMN accountId TEXT');
    }
    if (oldVersion < 5) {
      await _createV5Tables(db);
      await _migrateLegacyFlags(db);
    }
    if (oldVersion < 6) {
      await _addV6(db);
    }
    if (oldVersion < 7) {
      await _addV7(db);
    }
    if (oldVersion < 8) {
      await createCurrencySnapshotTables(db); // v8: undo snapshot for currency conversion
    }
    if (oldVersion < 9) {
      await _addV9(db);
    }
    if (oldVersion < 10) {
      await createTxHistoryTable(db); // v10: local change history (v9 = voice_notes, added separately)
    }
  }

  Future<void> close() async {
    if (_database != null) {
      await _database!.close();
      _database = null;
    }
  }
}
