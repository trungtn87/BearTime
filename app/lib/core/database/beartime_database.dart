import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// Cơ sở dữ liệu SQLite cục bộ của BearTime (Phase 3).
///
/// Gồm đúng 6 bảng: `units`, `learning_items`, `study_sessions`,
/// `wallet_ledger`, `review_state`, `app_config`. Không có `monitored_apps`.
class BearTimeDatabase {
  BearTimeDatabase._(this.db);

  static const databaseName = 'beartime.db';
  static const schemaVersion = 1;

  static const tableUnits = 'units';
  static const tableLearningItems = 'learning_items';
  static const tableStudySessions = 'study_sessions';
  static const tableWalletLedger = 'wallet_ledger';
  static const tableReviewState = 'review_state';
  static const tableAppConfig = 'app_config';

  final Database db;

  static Future<BearTimeDatabase> open({
    String? path,
    DatabaseFactory? factory,
  }) async {
    final dbFactory = factory ?? databaseFactory;
    final resolvedPath =
        path ?? p.join(await dbFactory.getDatabasesPath(), databaseName);
    final database = await dbFactory.openDatabase(
      resolvedPath,
      options: OpenDatabaseOptions(
        version: schemaVersion,
        singleInstance: resolvedPath != inMemoryDatabasePath,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON');
        },
        onCreate: _createSchema,
      ),
    );
    return BearTimeDatabase._(database);
  }

  static Future<void> _createSchema(Database db, int version) async {
    await db.execute('''
      CREATE TABLE $tableUnits (
        id TEXT PRIMARY KEY,
        grade INTEGER NOT NULL,
        book_name TEXT NOT NULL,
        unit_number INTEGER NOT NULL,
        title TEXT NOT NULL,
        sort_order INTEGER NOT NULL,
        package_id TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE $tableLearningItems (
        id TEXT PRIMARY KEY,
        unit_id TEXT NOT NULL,
        grade INTEGER NOT NULL,
        item_type TEXT NOT NULL,
        en_text TEXT NOT NULL,
        vi_meaning TEXT NOT NULL,
        audio_file TEXT NOT NULL,
        audio_path TEXT,
        lesson_number INTEGER,
        phonetic TEXT,
        example_en TEXT,
        example_vi TEXT,
        blank_word TEXT,
        sort_order INTEGER NOT NULL,
        FOREIGN KEY (unit_id) REFERENCES $tableUnits(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE INDEX idx_learning_items_unit_order
      ON $tableLearningItems (unit_id, sort_order)
    ''');

    await db.execute('''
      CREATE INDEX idx_learning_items_grade
      ON $tableLearningItems (grade)
    ''');

    await db.execute('''
      CREATE TABLE $tableStudySessions (
        id TEXT PRIMARY KEY,
        lesson_id TEXT NOT NULL,
        grade INTEGER NOT NULL,
        guard_day TEXT NOT NULL,
        started_at_ms INTEGER NOT NULL,
        completed_at_ms INTEGER NOT NULL,
        total_questions INTEGER NOT NULL,
        first_try_correct INTEGER NOT NULL,
        fast_guess_count INTEGER NOT NULL,
        passed INTEGER NOT NULL,
        reward_seconds_awarded INTEGER NOT NULL,
        reward_reason TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE INDEX idx_study_sessions_lesson_day
      ON $tableStudySessions (lesson_id, guard_day, passed)
    ''');

    await db.execute('''
      CREATE TABLE $tableWalletLedger (
        session_id TEXT PRIMARY KEY,
        lesson_id TEXT NOT NULL,
        guard_day TEXT NOT NULL,
        seconds INTEGER NOT NULL,
        status TEXT NOT NULL,
        created_at_ms INTEGER NOT NULL,
        note TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE $tableReviewState (
        item_id TEXT PRIMARY KEY,
        repetitions INTEGER NOT NULL DEFAULT 0,
        interval_days INTEGER NOT NULL DEFAULT 0,
        ease_factor REAL NOT NULL DEFAULT 2.5,
        due_at_ms INTEGER NOT NULL DEFAULT 0,
        last_reviewed_at_ms INTEGER,
        in_wrong_book INTEGER NOT NULL DEFAULT 0,
        wrong_consecutive_first_try_correct INTEGER NOT NULL DEFAULT 0,
        total_wrong_count INTEGER NOT NULL DEFAULT 0,
        total_correct_count INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE INDEX idx_review_state_wrong_due
      ON $tableReviewState (in_wrong_book, due_at_ms)
    ''');

    await db.execute('''
      CREATE TABLE $tableAppConfig (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL,
        updated_at_ms INTEGER NOT NULL
      )
    ''');
  }

  Future<String?> getConfig(String key) async {
    final rows = await db.query(
      tableAppConfig,
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  Future<void> setConfig(String key, String value, {int? updatedAtMs}) async {
    await db.insert(tableAppConfig, {
      'key': key,
      'value': value,
      'updated_at_ms': updatedAtMs ?? DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> close() => db.close();
}
