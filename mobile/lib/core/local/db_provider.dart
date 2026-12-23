import 'dart:async';
import 'dart:io';
import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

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

  Future<Database> _initDB(String fileName) async {
    final String path = await dbPath(fileName);
    await _adoptLegacyDb(path, fileName);

    return await openDatabase(
      path,
      version: 4,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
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

  FutureOr<void> _onCreate(Database db, int version) async {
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
  }

  FutureOr<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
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
  }

  Future<void> close() async {
    if (_database != null) {
      await _database!.close();
      _database = null;
    }
  }
}
