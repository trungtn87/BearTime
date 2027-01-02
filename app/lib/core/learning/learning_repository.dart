import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../backup/progress_backup.dart';
import '../content/learning_unit.dart';
import '../content/lesson_package_importer.dart';
import '../content/lesson_planner.dart';
import '../database/beartime_database.dart';
import '../guard/guard_bridge.dart';
import '../guard/guard_state.dart';
import '../policy/reward_policy.dart';
import '../policy/week_policy.dart';
import 'quiz_models.dart';
import 'sm2.dart';

/// Lỗi cấu hình bật/tắt Unit khi một lớp chỉ còn 1–5 từ đang bật.
class UnitToggleValidationException implements Exception {
  const UnitToggleValidationException({
    required this.grade,
    required this.enabledItemCount,
    required this.message,
  });

  final int grade;
  final int enabledItemCount;
  final String message;

  @override
  String toString() => message;
}

/// Từ bé cần ôn: đang trong sổ câu sai, hoặc hay sai và đã đến hạn ôn lại.
class TroubleWord {
  const TroubleWord({required this.item, required this.wrongCount});

  final LearningItem item;
  final int wrongCount;
}

/// Tiến độ của một tuần học.
class WeekProgress {
  const WeekProgress({
    required this.week,
    required this.passed,
    required this.unlocked,
    required this.studiedLessonIds,
    required this.studyDays,
    required this.requiredStudyDays,
    this.bestPassedScore,
  });

  final StudyWeek week;
  final bool passed;
  final bool unlocked;

  /// Các bài bé từng học xong (có ít nhất một câu đúng).
  final Set<String> studiedLessonIds;
  final int studyDays;
  final int requiredStudyDays;
  final ({int correct, int total})? bestPassedScore;

  bool get allLessonsStudied =>
      week.lessons.every((l) => studiedLessonIds.contains(l.id));

  bool get testOpen =>
      passed ||
      (unlocked && allLessonsStudied && studyDays >= requiredStudyDays);

  /// Bài đã học từ trước luôn học lại được, kể cả khi tuần còn khóa.
  bool isLessonOpen(StudyLesson lesson) =>
      unlocked || studiedLessonIds.contains(lesson.id);
}

/// Ảnh chụp trạng thái để hiển thị màn hình chọn lớp và chọn bài.
class LessonCatalogSnapshot {
  const LessonCatalogSnapshot({
    required this.hasLessons,
    this.hasAnyUnitsInDb = false,
    required this.selectedGrade,
    required this.availableGrades,
    required this.lessonsByGrade,
    required this.todayCompletionCounts,
    this.bestStars = const {},
    this.weeks = const [],
    this.troubleWords = const [],
    required this.wrongBookCountInGrade,
    required this.dueReviewCountInGrade,
    required this.guardDay,
  });

  final bool hasLessons;
  final bool hasAnyUnitsInDb;
  final int selectedGrade;
  final List<int> availableGrades;
  final Map<int, List<StudyLesson>> lessonsByGrade;
  final Map<String, int> todayCompletionCounts;

  /// Số sao cao nhất (1–3) bé từng đạt ở mỗi bài, tính trên mọi ngày.
  final Map<String, int> bestStars;

  /// Các tuần của lớp đang chọn.
  final List<WeekProgress> weeks;

  /// Từ cần ôn của lớp đang chọn, sai nhiều nhất đứng trước.
  final List<TroubleWord> troubleWords;
  final int wrongBookCountInGrade;
  final int dueReviewCountInGrade;
  final String guardDay;

  List<StudyLesson> get currentGradeLessons =>
      lessonsByGrade[selectedGrade] ?? const [];
}

/// Kết quả hoàn tất phiên học và cộng phút (đảm bảo mỗi phiên chỉ cộng tối đa một lần).
class SessionSettlementResult {
  const SessionSettlementResult({
    required this.sessionId,
    required this.decision,
    required this.creditedSeconds,
    required this.alreadySettled,
    required this.walletError,
    this.canRetryCredit = false,
    this.walletErrorMessage,
    this.updatedGuardState,
  });

  final String sessionId;
  final RewardDecision decision;
  final int creditedSeconds;
  final bool alreadySettled;
  final bool walletError;
  final bool canRetryCredit;
  final String? walletErrorMessage;
  final GuardState? updatedGuardState;
}

/// Kho dữ liệu học tập cục bộ: nạp gói zip, chia bài, SM-2, sổ câu sai và sổ cái thưởng.
class LearningRepository {
  LearningRepository({
    required this._database,
    required this._importer,
    this.rewardPolicy = const RewardPolicy(),
    this.weekPolicy = const WeekPolicy(),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  static const _configSelectedGrade = 'selected_grade';
  static const configDisabledUnitIds = 'disabled_unit_ids';

  /// Id các bài thuộc những tuần đã qua kiểm tra. Lưu theo bài chứ không theo tuần
  /// để tiến độ không mất khi phụ huynh bật/tắt Unit làm đổi cách chia tuần.
  static const configPassedLessonIds = 'week_test_passed_lesson_ids';

  final BearTimeDatabase _database;
  final LessonPackageImporter _importer;
  final RewardPolicy rewardPolicy;
  final WeekPolicy weekPolicy;
  final DateTime Function() _now;

  final _inFlightSettlements = <String, Future<SessionSettlementResult>>{};
  Future<LessonImportReport>? _inFlightInit;
  bool _initialized = false;
  List<LearningUnit> _units = const [];
  List<LearningItem> _allItems = const [];
  Set<String> _disabledUnitIds = const {};
  List<LearningItem> _enabledItems = const [];
  Map<String, LearningItem> _enabledItemById = const {};
  Map<int, List<StudyLesson>> _lessonsByGrade = const {};
  Map<int, List<StudyWeek>> _weeksByGrade = const {};

  bool get isInitialized => _initialized;

  /// Tạo repository mặc định cho app thật (dùng `sqflite`, `path_provider`, `rootBundle`).
  static Future<LearningRepository> openDefault({
    RewardPolicy rewardPolicy = const RewardPolicy(),
    DateTime Function()? now,
  }) async {
    final db = await BearTimeDatabase.open();
    final supportDir = await getApplicationSupportDirectory();
    final lessonsDir = Directory(p.join(supportDir.path, 'lessons'));
    final importer = LessonPackageImporter(
      database: db,
      assetSource: BundleLessonAssetSource(),
      storageRoot: lessonsDir,
      now: now,
    );
    return LearningRepository(
      database: db,
      importer: importer,
      rewardPolicy: rewardPolicy,
      now: now,
    );
  }

  /// Giải nén các gói bài học (nếu chưa nạp hoặc lần trước dở dang) và đọc danh mục từ SQLite.
  Future<LessonImportReport> initialize() {
    final existing = _inFlightInit;
    if (existing != null) return existing;
    final future = _initializeInternal();
    _inFlightInit = future;
    return future;
  }

  Future<LessonImportReport> _initializeInternal() async {
    try {
      final report = await _importer.importAllIfNeeded();
      await _reloadCatalogFromDb();
      _initialized = true;
      return report;
    } finally {
      _inFlightInit = null;
    }
  }

  Future<void> _ensureInitialized() async {
    if (!_initialized) {
      await initialize();
    }
  }

  Future<void> _reloadCatalogFromDb() async {
    final unitRows = await _database.db.query(
      BearTimeDatabase.tableUnits,
      orderBy: 'grade ASC, sort_order ASC, id ASC',
    );
    final itemRows = await _database.db.query(
      BearTimeDatabase.tableLearningItems,
      orderBy: 'unit_id ASC, sort_order ASC, id ASC',
    );

    final itemsByUnit = <String, List<LearningItem>>{};
    final allItems = <LearningItem>[];
    for (final row in itemRows) {
      final item = LearningItem(
        id: row['id']! as String,
        unitId: row['unit_id']! as String,
        grade: row['grade']! as int,
        itemType: row['item_type']! as String,
        enText: row['en_text']! as String,
        viMeaning: row['vi_meaning']! as String,
        audioFile: row['audio_file']! as String,
        audioPath: row['audio_path'] as String?,
        lessonNumber: row['lesson_number'] as int?,
        phonetic: row['phonetic'] as String?,
        exampleEn: row['example_en'] as String?,
        exampleVi: row['example_vi'] as String?,
        blankWord: row['blank_word'] as String?,
      );
      itemsByUnit.putIfAbsent(item.unitId!, () => <LearningItem>[]).add(item);
      allItems.add(item);
    }

    final units = <LearningUnit>[];
    for (final row in unitRows) {
      final unitId = row['id']! as String;
      final items = itemsByUnit[unitId] ?? const <LearningItem>[];
      if (items.isEmpty) continue;
      units.add(
        LearningUnit(
          id: unitId,
          grade: row['grade']! as int,
          bookName: row['book_name']! as String,
          unitNumber: row['unit_number']! as int,
          title: row['title']! as String,
          items: List.unmodifiable(items),
        ),
      );
    }

    _units = List.unmodifiable(units);
    _allItems = List.unmodifiable(allItems);
    _disabledUnitIds = await _readDisabledUnitIdsFromDb();

    final enabledUnits = [
      for (final unit in _units)
        if (!_disabledUnitIds.contains(unit.id)) unit,
    ];
    final enabledItems = [for (final unit in enabledUnits) ...unit.items];
    _enabledItems = List.unmodifiable(enabledItems);
    _enabledItemById = Map.unmodifiable({
      for (final item in enabledItems) item.id: item,
    });
    _lessonsByGrade = LessonPlanner.buildLessonsByGrade(enabledUnits);
    final wordsPerWeek = weekPolicy.wordsPerWeek(
      rewardPolicy.secondsPerCorrect,
    );
    _weeksByGrade = {
      for (final entry in _lessonsByGrade.entries)
        entry.key: LessonPlanner.buildWeeks(
          entry.value,
          wordsPerWeek: wordsPerWeek,
        ),
    };
  }

  Future<Set<String>> _readDisabledUnitIdsFromDb() async =>
      _decodeIdSet(await _database.getConfig(configDisabledUnitIds));

  static Set<String> _decodeIdSet(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List<Object?>) {
        return Set.unmodifiable({
          for (final entry in decoded)
            if (entry is String && entry.isNotEmpty) entry,
        });
      }
    } catch (_) {
      // Bỏ qua JSON lỗi: coi như chưa lưu gì.
    }
    return const {};
  }

  /// Nạp lại danh mục Unit, cấu hình bật/tắt và danh sách bài học từ SQLite.
  Future<void> reloadCatalog() async {
    await _reloadCatalogFromDb();
    _initialized = true;
  }

  Directory get lessonsStorageRoot => _importer.storageRoot;

  Future<ManualImportPreview> previewManualZipFile(
    String filePath, {
    bool runInIsolate = true,
  }) async {
    await _ensureInitialized();
    return _importer.previewManualZipFile(filePath, runInIsolate: runInIsolate);
  }

  Future<ManualImportResult> commitManualImport(
    ManualImportPreview preview, {
    void Function(double progress, String status)? onProgress,
    bool runInIsolate = true,
  }) async {
    await _ensureInitialized();
    final result = await _importer.commitManualImport(
      preview,
      onProgress: onProgress,
      runInIsolate: runInIsolate,
    );
    await _reloadCatalogFromDb();
    return result;
  }

  List<LearningUnit> get allUnits => _units;

  List<LearningItem> get allItems => _allItems;

  Set<String> get disabledUnitIds => _disabledUnitIds;

  Future<Set<String>> getDisabledUnitIds() async {
    await _ensureInitialized();
    return _disabledUnitIds;
  }

  /// Kiểm tra luật >= 6 từ mỗi lớp đang bật (0 từ = tắt cả lớp là hợp lệ),
  /// lưu `disabled_unit_ids` vào `app_config` và nạp lại danh mục ngay.
  Future<void> setDisabledUnitIds(Set<String> disabledIds) async {
    await _ensureInitialized();
    _validateDisabledUnitIds(disabledIds);

    final sorted = disabledIds.toList()..sort();
    await _database.setConfig(
      configDisabledUnitIds,
      jsonEncode(sorted),
      updatedAtMs: _now().millisecondsSinceEpoch,
    );
    await _reloadCatalogFromDb();
  }

  void _validateDisabledUnitIds(Set<String> disabledIds) {
    final unitsByGrade = <int, List<LearningUnit>>{};
    for (final unit in _units) {
      unitsByGrade.putIfAbsent(unit.grade, () => <LearningUnit>[]).add(unit);
    }

    final grades = unitsByGrade.keys.toList()..sort();
    for (final grade in grades) {
      var enabledWordCount = 0;
      for (final unit in unitsByGrade[grade]!) {
        if (!disabledIds.contains(unit.id)) {
          enabledWordCount += unit.items.length;
        }
      }
      if (enabledWordCount > 0 &&
          enabledWordCount < LessonPlanner.minLessonSize) {
        throw UnitToggleValidationException(
          grade: grade,
          enabledItemCount: enabledWordCount,
          message:
              'Lớp $grade: Cần ít nhất ${LessonPlanner.minLessonSize} từ '
              '(hiện chỉ còn $enabledWordCount từ đang bật).',
        );
      }
    }
  }

  Future<int> getSelectedGrade() async {
    await _ensureInitialized();
    final available = _lessonsByGrade.keys.toList()..sort();
    if (available.isEmpty) return 1;
    final stored = await _database.getConfig(_configSelectedGrade);
    final parsed = stored == null ? null : int.tryParse(stored);
    if (parsed != null && available.contains(parsed)) {
      return parsed;
    }
    return available.first;
  }

  Future<void> setSelectedGrade(int grade) async {
    await _database.setConfig(
      _configSelectedGrade,
      grade.toString(),
      updatedAtMs: _now().millisecondsSinceEpoch,
    );
  }

  Future<LessonCatalogSnapshot> loadCatalogSnapshot({
    int? gradeOverride,
    String? guardDayOverride,
  }) async {
    await _ensureInitialized();
    final available = _lessonsByGrade.keys.toList()..sort();
    final selectedGrade =
        gradeOverride != null && available.contains(gradeOverride)
        ? gradeOverride
        : await getSelectedGrade();
    final guardDay = (guardDayOverride != null && guardDayOverride.isNotEmpty)
        ? guardDayOverride
        : RewardPolicy.guardDayFor(_now());

    final completionCounts = await getTodayCompletionCounts(guardDay);
    final bestStars = await getBestStars(selectedGrade);
    final wrongItems = await getWrongBookItems(grade: selectedGrade);
    final weeks = await getWeekProgress(selectedGrade);
    final troubleWords = await getTroubleWords(selectedGrade);
    final dueCount = await getDueReviewCount(grade: selectedGrade);

    return LessonCatalogSnapshot(
      hasLessons: available.isNotEmpty && _enabledItems.isNotEmpty,
      hasAnyUnitsInDb: _units.isNotEmpty && _allItems.isNotEmpty,
      selectedGrade: selectedGrade,
      availableGrades: available,
      lessonsByGrade: _lessonsByGrade,
      todayCompletionCounts: completionCounts,
      bestStars: bestStars,
      weeks: weeks,
      troubleWords: troubleWords,
      wrongBookCountInGrade: wrongItems.length,
      dueReviewCountInGrade: dueCount,
      guardDay: guardDay,
    );
  }

  /// Số sao cao nhất của từng bài trong [grade], đọc từ lịch sử phiên học sẵn có.
  Future<Map<String, int>> getBestStars(int grade) async {
    final rows = await _database.db.query(
      BearTimeDatabase.tableStudySessions,
      columns: ['lesson_id', 'total_questions', 'first_try_correct'],
      where: 'grade = ?',
      whereArgs: [grade],
    );
    final result = <String, int>{};
    for (final row in rows) {
      final lessonId = row['lesson_id']! as String;
      final stars = rewardPolicy.starsFor(
        firstTryCorrect: (row['first_try_correct']! as num).toInt(),
        totalQuestions: (row['total_questions']! as num).toInt(),
      );
      if (stars > (result[lessonId] ?? 0)) result[lessonId] = stars;
    }
    return result;
  }

  /// Tiến độ từng tuần của [grade], tính từ lịch sử phiên học sẵn có.
  Future<List<WeekProgress>> getWeekProgress(int grade) async {
    await _ensureInitialized();
    final weeks = _weeksByGrade[grade] ?? const <StudyWeek>[];
    if (weeks.isEmpty) return const [];

    final passedIds = _decodeIdSet(
      await _database.getConfig(configPassedLessonIds),
    );
    final rows = await _database.db.query(
      BearTimeDatabase.tableStudySessions,
      columns: [
        'lesson_id',
        'guard_day',
        'total_questions',
        'first_try_correct',
        'passed',
      ],
      where: 'grade = ? AND first_try_correct > 0',
      whereArgs: [grade],
    );
    final daysByLesson = <String, Set<String>>{};
    final bestScores = <String, ({int correct, int total})>{};
    for (final row in rows) {
      final lessonId = row['lesson_id']! as String;
      daysByLesson
          .putIfAbsent(lessonId, () => <String>{})
          .add(row['guard_day']! as String);
      if (row['passed'] != 1) continue;
      final score = (
        correct: (row['first_try_correct']! as num).toInt(),
        total: (row['total_questions']! as num).toInt(),
      );
      if (score.correct > (bestScores[lessonId]?.correct ?? 0)) {
        bestScores[lessonId] = score;
      }
    }

    final result = <WeekProgress>[];
    for (final week in weeks) {
      final passed = week.lessons.every((l) => passedIds.contains(l.id));
      result.add(
        WeekProgress(
          week: week,
          passed: passed,
          unlocked: passed || result.isEmpty || result.last.passed,
          studiedLessonIds: {
            for (final l in week.lessons)
              if (daysByLesson.containsKey(l.id)) l.id,
          },
          studyDays: {for (final l in week.lessons) ...?daysByLesson[l.id]}
              .length,
          requiredStudyDays: weekPolicy.studyDaysBeforeTest,
          bestPassedScore: bestScores[week.id],
        ),
      );
    }
    return result;
  }

  /// Ra đề kiểm tra cuối tuần, hoặc `null` khi chưa đủ điều kiện mở.
  ///
  /// Tối đa nửa đề là từ bé đang sai hoặc hay sai, phần còn lại rải đều các bài.
  Future<StudyLesson?> buildWeeklyTest(
    WeekProgress progress, {
    Random? random,
  }) async {
    if (!progress.testOpen) return null;
    final rng = random ?? Random();
    final week = progress.week;
    final pools = [
      for (final lesson in week.lessons) [...lesson.items]..shuffle(rng),
    ];
    final wordById = {
      for (final pool in pools)
        for (final item in pool) item.id: item,
    };
    final size = min(weekPolicy.testQuestionCount, wordById.length);
    final reviews = await getReviewRecordsByItemIds(wordById.keys);
    final trouble = [
      for (final r in reviews.values)
        if (r.inWrongBook || r.totalWrongCount >= weekPolicy.oftenWrongCount) r,
    ]..sort((a, b) => b.totalWrongCount.compareTo(a.totalWrongCount));

    final chosen = <String>{for (final r in trouble.take(size ~/ 2)) r.itemId};
    for (var turn = 0; chosen.length < size; turn++) {
      final pool = pools[turn % pools.length];
      while (pool.isNotEmpty && !chosen.add(pool.removeLast().id)) {}
    }

    return StudyLesson(
      id: week.id,
      grade: week.grade,
      indexInGrade: 0,
      title: 'Kiểm tra Tuần ${week.number} (Lớp ${week.grade})',
      subtitle: '$size câu',
      unitIds: const [],
      items: List.unmodifiable(
        [for (final id in chosen) wordById[id]!]..shuffle(rng),
      ),
      testedLessonIds: [for (final l in week.lessons) l.id],
    );
  }

  Future<Map<String, int>> getTodayCompletionCounts(String guardDay) async {
    final rows = await _database.db.rawQuery(
      '''
      SELECT s.lesson_id, COUNT(*) AS completion_count
      FROM ${BearTimeDatabase.tableStudySessions} s
      WHERE s.guard_day = ? AND s.first_try_correct > 0
        AND (
          s.reward_reason != 'wallet_error'
          OR EXISTS (
            SELECT 1 FROM ${BearTimeDatabase.tableWalletLedger} wl
            WHERE wl.session_id = s.id AND wl.status IN ('credited', 'pending')
          )
        )
      GROUP BY s.lesson_id
      ''',
      [guardDay],
    );
    return {
      for (final row in rows)
        row['lesson_id']! as String: (row['completion_count']! as num).toInt(),
    };
  }

  Future<Map<String, ReviewRecord>> getReviewRecordsByItemIds(
    Iterable<String> itemIds,
  ) async {
    final ids = itemIds.toSet().toList();
    if (ids.isEmpty) return const {};
    final placeholders = List.filled(ids.length, '?').join(',');
    final rows = await _database.db.query(
      BearTimeDatabase.tableReviewState,
      where: 'item_id IN ($placeholders)',
      whereArgs: ids,
    );
    return {
      for (final row in rows)
        row['item_id']! as String: ReviewRecord.fromDbMap(row),
    };
  }

  /// Danh sách từ đang nằm trong Sổ câu sai (chỉ gồm từ thuộc Unit đang bật).
  Future<List<LearningItem>> getWrongBookItems({int? grade}) async {
    await _ensureInitialized();
    final rows = await _database.db.rawQuery('''
      SELECT li.id
      FROM ${BearTimeDatabase.tableReviewState} rs
      INNER JOIN ${BearTimeDatabase.tableLearningItems} li ON li.id = rs.item_id
      WHERE rs.in_wrong_book = 1 ${grade != null ? 'AND li.grade = ?' : ''}
      ORDER BY rs.total_wrong_count DESC, rs.due_at_ms ASC, li.id ASC
      ''', grade != null ? [grade] : const []);
    return [
      for (final row in rows)
        if (_enabledItemById[row['id']! as String] != null)
          _enabledItemById[row['id']! as String]!,
    ];
  }

  /// Từ cần ôn của [grade]: mọi từ trong sổ câu sai, rồi tới từ đã ra khỏi sổ
  /// nhưng từng sai nhiều lần và đã đến hạn ôn theo SM-2.
  Future<List<TroubleWord>> getTroubleWords(int grade) async {
    await _ensureInitialized();
    final rows = await _database.db.rawQuery(
      '''
      SELECT li.id, rs.total_wrong_count
      FROM ${BearTimeDatabase.tableReviewState} rs
      INNER JOIN ${BearTimeDatabase.tableLearningItems} li ON li.id = rs.item_id
      WHERE li.grade = ?
        AND (rs.in_wrong_book = 1
          OR (rs.total_wrong_count >= ? AND rs.due_at_ms <= ?))
      ORDER BY rs.in_wrong_book DESC, rs.total_wrong_count DESC,
        rs.due_at_ms ASC, li.id ASC
      ''',
      [grade, weekPolicy.oftenWrongCount, _now().millisecondsSinceEpoch],
    );
    return [
      for (final row in rows)
        if (_enabledItemById[row['id']! as String] case final item?)
          TroubleWord(
            item: item,
            wrongCount: (row['total_wrong_count']! as num).toInt(),
          ),
    ];
  }

  Future<int> getDueReviewCount({int? grade}) async {
    await _ensureInitialized();
    final nowMs = _now().millisecondsSinceEpoch;
    final rows = await _database.db.rawQuery('''
      SELECT li.id
      FROM ${BearTimeDatabase.tableReviewState} rs
      INNER JOIN ${BearTimeDatabase.tableLearningItems} li ON li.id = rs.item_id
      WHERE rs.last_reviewed_at_ms IS NOT NULL
        AND rs.due_at_ms <= ?
        ${grade != null ? 'AND li.grade = ?' : ''}
      ''', grade != null ? [nowMs, grade] : [nowMs]);
    var count = 0;
    for (final row in rows) {
      if (_enabledItemById.containsKey(row['id']! as String)) {
        count += 1;
      }
    }
    return count;
  }

  /// Tạo một bài "Ôn từ hay sai" gồm 6–8 từ cho lớp [grade] (chỉ từ thuộc Unit đang bật).
  Future<StudyLesson?> buildWrongBookLesson(int grade) async {
    await _ensureInitialized();
    final wrongItems = [
      for (final word in await getTroubleWords(grade)) word.item,
    ];
    if (wrongItems.isEmpty) return null;

    final chosen = <LearningItem>[];
    final seenIds = <String>{};

    for (final item in wrongItems) {
      if (chosen.length >= LessonPlanner.maxLessonSize) break;
      if (seenIds.add(item.id)) {
        chosen.add(item);
      }
    }

    if (chosen.length < LessonPlanner.minLessonSize) {
      // Chỉ bù bằng từ ở những bài bé được phép học, không lấy từ tuần còn khóa.
      final gradeItems = {
        for (final progress in await getWeekProgress(grade))
          for (final lesson in progress.week.lessons)
            if (progress.isLessonOpen(lesson))
              for (final item in lesson.items) item.id: item,
      }.values.toList();
      final reviews = await getReviewRecordsByItemIds(
        gradeItems.map((i) => i.id),
      );
      final now = _now();
      gradeItems.sort((a, b) {
        final ra = reviews[a.id];
        final rb = reviews[b.id];
        final dueA = ra != null && ra.isDueAt(now) ? 0 : 1;
        final dueB = rb != null && rb.isDueAt(now) ? 0 : 1;
        if (dueA != dueB) return dueA.compareTo(dueB);
        return a.id.compareTo(b.id);
      });
      for (final item in gradeItems) {
        if (chosen.length >= LessonPlanner.minLessonSize) break;
        if (seenIds.add(item.id)) {
          chosen.add(item);
        }
      }
    }

    if (chosen.length < LessonPlanner.minLessonSize) {
      return null;
    }

    return StudyLesson(
      id: 'review_wrong_g$grade',
      grade: grade,
      indexInGrade: 0,
      title: 'Ôn từ hay sai (Lớp $grade)',
      subtitle:
          '${wrongItems.length} từ cần nhớ lại • phiên ${chosen.length} câu',
      unitIds: const [],
      items: List.unmodifiable(chosen),
      isWrongBookReview: true,
    );
  }

  /// Chọn và sắp xếp 6–8 từ cho một phiên học, ưu tiên từ trong Sổ câu sai và đến hạn SM-2.
  Future<List<LearningItem>> prepareSessionItems(StudyLesson lesson) async {
    await _ensureInitialized();
    if (lesson.isWeeklyTest) return lesson.items;
    final now = _now();
    final baseItems = [...lesson.items];
    final baseIds = {for (final item in baseItems) item.id};

    final reviews = await getReviewRecordsByItemIds(baseIds);

    // Ưu tiên từ trong sổ câu sai -> từ đến hạn SM-2 -> từ mới -> từ đã thuộc.
    int priorityOf(LearningItem item) {
      final rec = reviews[item.id];
      if (rec == null) return 2;
      if (rec.inWrongBook) return 0;
      if (rec.isDueAt(now)) return 1;
      return 3;
    }

    baseItems.sort((a, b) {
      final pa = priorityOf(a);
      final pb = priorityOf(b);
      if (pa != pb) return pa.compareTo(pb);
      return a.id.compareTo(b.id);
    });

    if (lesson.isWrongBookReview) {
      return List.unmodifiable(baseItems);
    }

    // Với bài học thường, ưu tiên chèn thêm tối đa 2 từ trong Sổ câu sai cùng lớp
    // (không trùng với từ trong bài) nhưng vẫn giữ tổng số câu trong khoảng 6–8.
    final extraWrong = (await getWrongBookItems(grade: lesson.grade))
        .where((item) => !baseIds.contains(item.id))
        .take(2)
        .toList();

    if (extraWrong.isEmpty) {
      return List.unmodifiable(baseItems);
    }

    final result = [...baseItems];
    for (final wrongItem in extraWrong) {
      if (result.length < LessonPlanner.maxLessonSize) {
        result.insert(0, wrongItem);
      } else {
        // Thay từ ở cuối danh sách nếu từ đó không thuộc sổ câu sai và chưa đến hạn.
        final last = result.last;
        if (priorityOf(last) >= 2) {
          result.removeLast();
          result.insert(0, wrongItem);
        }
      }
    }

    return List.unmodifiable(result);
  }

  /// Tạo id phiên học duy nhất cho `study_sessions` và `wallet_ledger`.
  String generateSessionId(String lessonId, {Random? random}) {
    final rng = random ?? Random();
    final ts = _now().millisecondsSinceEpoch;
    final suffix = rng.nextInt(0x1000000).toRadixString(16).padLeft(6, '0');
    return '${lessonId}_${ts}_$suffix';
  }

  /// Lưu kết quả học, cập nhật SM-2 + Sổ câu sai và cộng phút qua Kotlin một lần duy nhất.
  ///
  /// - Nếu `sessionId` đã có trong `wallet_ledger` (`status = 'credited'`), KHÔNG cộng lại.
  /// - Nếu gọi `guard.addRewardSeconds` lỗi, KHÔNG ghi `wallet_ledger` và trả `walletError = true`
  ///   để UI báo cho bé và cho phép thử cộng lại an toàn.
  Future<SessionSettlementResult> settleCompletedSession({
    required String sessionId,
    required StudyLesson lesson,
    required List<QuestionAttempt> attempts,
    required DateTime startedAt,
    required GuardBridge guard,
  }) {
    final existing = _inFlightSettlements[sessionId];
    if (existing != null) return existing;

    final future = _runInFlightSettlement(
      sessionId: sessionId,
      lesson: lesson,
      attempts: attempts,
      startedAt: startedAt,
      guard: guard,
    );
    _inFlightSettlements[sessionId] = future;
    return future;
  }

  Future<SessionSettlementResult> _runInFlightSettlement({
    required String sessionId,
    required StudyLesson lesson,
    required List<QuestionAttempt> attempts,
    required DateTime startedAt,
    required GuardBridge guard,
  }) async {
    try {
      return await _settleCompletedSessionInternal(
        sessionId: sessionId,
        lesson: lesson,
        attempts: attempts,
        startedAt: startedAt,
        guard: guard,
      );
    } finally {
      _inFlightSettlements.remove(sessionId);
    }
  }

  Future<SessionSettlementResult> _settleCompletedSessionInternal({
    required String sessionId,
    required StudyLesson lesson,
    required List<QuestionAttempt> attempts,
    required DateTime startedAt,
    required GuardBridge guard,
  }) async {
    final now = _now();
    final totalQuestions = attempts.length;
    final firstTryCorrect = attempts.where((a) => a.firstTryCorrect).length;
    final fastGuessCount = attempts.where((a) => a.tooFast).length;

    // 1. Kiểm tra sổ cái: nếu phiên này đã ở trạng thái 'credited' hoặc 'pending'
    //    -> trả lại ngay, TUYỆT ĐỐI không gọi addRewardSeconds lần nữa để tránh cộng trùng.
    final ledgerRows = await _database.db.query(
      BearTimeDatabase.tableWalletLedger,
      where: 'session_id = ?',
      whereArgs: [sessionId],
      limit: 1,
    );
    if (ledgerRows.isNotEmpty) {
      final row = ledgerRows.first;
      final status = row['status']! as String;
      if (status == 'credited' || status == 'pending') {
        final creditedSeconds = (row['seconds']! as num).toInt();
        final guardDay = row['guard_day']! as String;
        final priorCompletions = await _countPriorCompletions(
          lessonId: lesson.id,
          guardDay: guardDay,
          excludeSessionId: sessionId,
        );
        final cachedDecision = rewardPolicy.evaluate(
          totalQuestions: totalQuestions,
          firstTryCorrect: firstTryCorrect,
          priorCompletionsToday: priorCompletions,
        );
        final isPending = status == 'pending';
        return SessionSettlementResult(
          sessionId: sessionId,
          decision: RewardDecision(
            passed: cachedDecision.passed,
            totalQuestions: totalQuestions,
            firstTryCorrect: firstTryCorrect,
            secondsPerCorrect: cachedDecision.secondsPerCorrect,
            awardedSeconds: creditedSeconds,
            reason: cachedDecision.reason,
          ),
          creditedSeconds: creditedSeconds,
          alreadySettled: true,
          walletError: isPending,
          canRetryCredit: false,
          walletErrorMessage: isPending
              ? 'Phiên học đã gửi cộng phút trước đó nhưng chưa lưu xong sổ cái cục bộ. Không cộng lại để tránh trùng.'
              : null,
        );
      }
    }

    // 2. Lấy trạng thái ví hiện tại từ Kotlin để biết ngày logic.
    late final GuardState guardState;
    try {
      guardState = await guard.getState();
    } catch (error) {
      final fallbackGuardDay = RewardPolicy.guardDayFor(now);
      final priorCompletions = await _countPriorCompletions(
        lessonId: lesson.id,
        guardDay: fallbackGuardDay,
        excludeSessionId: sessionId,
      );
      final tentative = rewardPolicy.evaluate(
        totalQuestions: totalQuestions,
        firstTryCorrect: firstTryCorrect,
        priorCompletionsToday: priorCompletions,
      );
      await _recordSessionAndReviewsOnce(
        sessionId: sessionId,
        lesson: lesson,
        attempts: attempts,
        startedAt: startedAt,
        completedAt: now,
        guardDay: fallbackGuardDay,
        fastGuessCount: fastGuessCount,
        decision: tentative,
        rewardSecondsAwarded: 0,
        rewardReasonOverride: 'wallet_error',
      );
      return SessionSettlementResult(
        sessionId: sessionId,
        decision: tentative,
        creditedSeconds: 0,
        alreadySettled: false,
        walletError: true,
        canRetryCredit: true,
        walletErrorMessage: 'Không đọc được ví phút từ hệ thống ($error).',
      );
    }

    final guardDay = guardState.lastResetDate.isNotEmpty
        ? guardState.lastResetDate
        : RewardPolicy.guardDayFor(now);

    final priorCompletionsToday = await _countPriorCompletions(
      lessonId: lesson.id,
      guardDay: guardDay,
      excludeSessionId: sessionId,
    );

    final decision = rewardPolicy.evaluate(
      totalQuestions: totalQuestions,
      firstTryCorrect: firstTryCorrect,
      priorCompletionsToday: priorCompletionsToday,
    );

    // 3. Ghi study_sessions và cập nhật SM-2 + Sổ câu sai đúng một lần cho sessionId này.
    await _recordSessionAndReviewsOnce(
      sessionId: sessionId,
      lesson: lesson,
      attempts: attempts,
      startedAt: startedAt,
      completedAt: now,
      guardDay: guardDay,
      fastGuessCount: fastGuessCount,
      decision: decision,
      rewardSecondsAwarded: 0,
      rewardReasonOverride: decision.awardedSeconds > 0
          ? 'wallet_error'
          : decision.reason.name,
    );

    if (decision.awardedSeconds <= 0) {
      return SessionSettlementResult(
        sessionId: sessionId,
        decision: decision,
        creditedSeconds: 0,
        alreadySettled: false,
        walletError: false,
        canRetryCredit: false,
        updatedGuardState: guardState,
      );
    }

    // 4. Ghi ledger 'pending' TRƯỚC khi gọi Kotlin để chặn tuyệt đối cộng trùng nếu bước lưu sau cộng gặp lỗi.
    await _database.db.insert(BearTimeDatabase.tableWalletLedger, {
      'session_id': sessionId,
      'lesson_id': lesson.id,
      'guard_day': guardDay,
      'seconds': decision.awardedSeconds,
      'status': 'pending',
      'created_at_ms': now.millisecondsSinceEpoch,
      'note': decision.reason.name,
    }, conflictAlgorithm: ConflictAlgorithm.abort);

    // 5. Cộng phút qua Kotlin (nơi duy nhất giữ ví). Chỉ lỗi từ Kotlin mới gỡ 'pending' và cho thử lại.
    late final GuardState updatedState;
    try {
      updatedState = await guard.addRewardSeconds(decision.awardedSeconds);
    } catch (error) {
      try {
        await _database.db.delete(
          BearTimeDatabase.tableWalletLedger,
          where: 'session_id = ? AND status = ?',
          whereArgs: [sessionId, 'pending'],
        );
      } catch (_) {
        // Nếu DB cũng lỗi khi dọn 'pending', giữ nguyên để fail-closed (không cộng trùng).
      }
      return SessionSettlementResult(
        sessionId: sessionId,
        decision: decision,
        creditedSeconds: 0,
        alreadySettled: false,
        walletError: true,
        canRetryCredit: true,
        walletErrorMessage: 'Không cộng được phút vào ví ($error).',
        updatedGuardState: guardState,
      );
    }

    // 6. Kotlin đã cộng thành công -> chốt 'credited' và cập nhật study_sessions.
    //    Nếu bước ghi DB này lỗi thì giữ nguyên 'pending' và KHÔNG cho cộng lại nữa.
    try {
      await _database.db.transaction((txn) async {
        await txn.update(
          BearTimeDatabase.tableWalletLedger,
          {'status': 'credited', 'note': decision.reason.name},
          where: 'session_id = ?',
          whereArgs: [sessionId],
        );
        await txn.update(
          BearTimeDatabase.tableStudySessions,
          {
            'reward_seconds_awarded': decision.awardedSeconds,
            'reward_reason': decision.reason.name,
          },
          where: 'id = ?',
          whereArgs: [sessionId],
        );
      });

      return SessionSettlementResult(
        sessionId: sessionId,
        decision: decision,
        creditedSeconds: decision.awardedSeconds,
        alreadySettled: false,
        walletError: false,
        canRetryCredit: false,
        updatedGuardState: updatedState,
      );
    } catch (error) {
      return SessionSettlementResult(
        sessionId: sessionId,
        decision: decision,
        creditedSeconds: decision.awardedSeconds,
        alreadySettled: false,
        walletError: true,
        canRetryCredit: false,
        walletErrorMessage:
            'Ví đã được cộng phút nhưng không lưu được sổ cái cục bộ ($error). Không cộng lại để tránh trùng.',
        updatedGuardState: updatedState,
      );
    }
  }

  Future<void> _recordSessionAndReviewsOnce({
    required String sessionId,
    required StudyLesson lesson,
    required List<QuestionAttempt> attempts,
    required DateTime startedAt,
    required DateTime completedAt,
    required String guardDay,
    required int fastGuessCount,
    required RewardDecision decision,
    required int rewardSecondsAwarded,
    String? rewardReasonOverride,
  }) async {
    await _database.db.transaction((txn) async {
      final existing = await txn.query(
        BearTimeDatabase.tableStudySessions,
        columns: ['id'],
        where: 'id = ?',
        whereArgs: [sessionId],
        limit: 1,
      );
      if (existing.isNotEmpty) {
        return;
      }

      await txn.insert(BearTimeDatabase.tableStudySessions, {
        'id': sessionId,
        'lesson_id': lesson.id,
        'grade': lesson.grade,
        'guard_day': guardDay,
        'started_at_ms': startedAt.millisecondsSinceEpoch,
        'completed_at_ms': completedAt.millisecondsSinceEpoch,
        'total_questions': decision.totalQuestions,
        'first_try_correct': decision.firstTryCorrect,
        'fast_guess_count': fastGuessCount,
        'passed': decision.passed ? 1 : 0,
        'reward_seconds_awarded': rewardSecondsAwarded,
        'reward_reason': rewardReasonOverride ?? decision.reason.name,
      }, conflictAlgorithm: ConflictAlgorithm.abort);

      if (lesson.isWeeklyTest && decision.passed) {
        final stored = await txn.query(
          BearTimeDatabase.tableAppConfig,
          columns: ['value'],
          where: 'key = ?',
          whereArgs: [configPassedLessonIds],
        );
        final passedIds = {
          if (stored.isNotEmpty)
            ..._decodeIdSet(stored.first['value'] as String),
          ...lesson.testedLessonIds,
        };
        await txn.insert(BearTimeDatabase.tableAppConfig, {
          'key': configPassedLessonIds,
          'value': jsonEncode(passedIds.toList()..sort()),
          'updated_at_ms': completedAt.millisecondsSinceEpoch,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }

      for (final attempt in attempts) {
        final rows = await txn.query(
          BearTimeDatabase.tableReviewState,
          where: 'item_id = ?',
          whereArgs: [attempt.itemId],
          limit: 1,
        );
        final current = rows.isEmpty
            ? ReviewRecord(itemId: attempt.itemId)
            : ReviewRecord.fromDbMap(rows.first);
        final updated = Sm2Scheduler.applySessionOutcome(
          current: current,
          answeredFirstTryCorrect: attempt.firstTryCorrect,
          now: completedAt,
        );
        await txn.insert(
          BearTimeDatabase.tableReviewState,
          updated.toDbMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }

  Future<int> _countPriorCompletions({
    required String lessonId,
    required String guardDay,
    required String excludeSessionId,
  }) async {
    final rows = await _database.db.rawQuery(
      '''
      SELECT COUNT(*) AS cnt
      FROM ${BearTimeDatabase.tableStudySessions} s
      WHERE s.lesson_id = ? AND s.guard_day = ? AND s.first_try_correct > 0
        AND s.id != ?
        AND (
          s.reward_reason != 'wallet_error'
          OR EXISTS (
            SELECT 1 FROM ${BearTimeDatabase.tableWalletLedger} wl
            WHERE wl.session_id = s.id AND wl.status IN ('credited', 'pending')
          )
        )
      ''',
      [lessonId, guardDay, excludeSessionId],
    );
    return ((rows.first['cnt'] as num?) ?? 0).toInt();
  }

  /// Ghi sổ cái `wallet_ledger` cho thao tác cộng/trừ phút của phụ huynh.
  Future<void> recordParentAdjustment({
    required int appliedSeconds,
    String guardDay = '',
    Random? random,
  }) async {
    final now = _now();
    final nowMs = now.millisecondsSinceEpoch;
    final rng = random ?? Random();
    final suffix = rng.nextInt(0x1000000).toRadixString(16).padLeft(6, '0');
    final sessionId = 'parent_${nowMs}_$suffix';
    final effectiveDay = guardDay.isNotEmpty
        ? guardDay
        : RewardPolicy.guardDayFor(now);

    await _database.db.insert(BearTimeDatabase.tableWalletLedger, {
      'session_id': sessionId,
      'lesson_id': 'parent_adjust',
      'guard_day': effectiveDay,
      'seconds': appliedSeconds,
      'status': 'parent',
      'created_at_ms': nowMs,
      'note': appliedSeconds >= 0 ? 'parent_add' : 'parent_subtract',
    }, conflictAlgorithm: ConflictAlgorithm.abort);
  }

  /// Chụp toàn bộ tiến độ học hiện tại để lưu ra file hoặc gửi Telegram.
  Future<ProgressBackup> exportProgress() async {
    await _ensureInitialized();
    return _database.db.transaction((txn) async {
      final config = await _readConfig(txn);
      return ProgressBackup(
        createdAtMs: _now().millisecondsSinceEpoch,
        sessions: await txn.query(
          BearTimeDatabase.tableStudySessions,
          orderBy: 'completed_at_ms ASC, id ASC',
        ),
        reviews: [
          for (final row in await txn.query(
            BearTimeDatabase.tableReviewState,
            orderBy: 'item_id ASC',
          ))
            ReviewRecord.fromDbMap(row),
        ],
        passedLessonIds: _decodeIdSet(config[configPassedLessonIds]),
        disabledUnitIds: _decodeIdSet(config[configDisabledUnitIds]),
        selectedGrade: int.tryParse(config[_configSelectedGrade] ?? ''),
      );
    });
  }

  /// Gộp [backup] vào dữ liệu trên máy, trong một giao dịch duy nhất.
  ///
  /// Chỉ thêm chứ không làm lùi tiến độ: buổi học trùng id được bỏ qua, mỗi từ giữ
  /// trạng thái ôn gần đây hơn. Nhờ vậy chọn nhầm bản cũ hay khôi phục hai lần đều
  /// vô hại. Không đụng tới ví phút hay `wallet_ledger`.
  Future<ProgressRestoreResult> restoreProgress(ProgressBackup backup) async {
    await _ensureInitialized();
    var canUseDisabledUnits = true;
    try {
      _validateDisabledUnitIds(backup.disabledUnitIds);
    } on UnitToggleValidationException {
      // Gói bài trên máy này khác máy cũ: giữ cấu hình Unit hiện tại.
      canUseDisabledUnits = false;
    }

    final result = await _database.db.transaction((txn) async {
      final config = await _readConfig(txn);
      final existingIds = {
        for (final row in await txn.query(
          BearTimeDatabase.tableStudySessions,
          columns: ['id'],
        ))
          row['id']! as String,
      };
      // Máy mới chưa học buổi nào thì lấy luôn lựa chọn lớp và Unit của máy cũ.
      final isFreshDevice = existingIds.isEmpty;

      final batch = txn.batch();
      var addedSessions = 0;
      for (final session in backup.sessions) {
        if (!existingIds.add(session['id']! as String)) continue;
        batch.insert(BearTimeDatabase.tableStudySessions, session);
        addedSessions += 1;
      }

      final lastReviewed = {
        for (final row in await txn.query(
          BearTimeDatabase.tableReviewState,
          columns: ['item_id', 'last_reviewed_at_ms'],
        ))
          row['item_id']! as String: (row['last_reviewed_at_ms'] as int?) ?? 0,
      };
      var updatedWords = 0;
      for (final review in backup.reviews) {
        final onDevice = lastReviewed[review.itemId];
        if (onDevice != null && onDevice >= (review.lastReviewedAtMs ?? 0)) {
          continue;
        }
        batch.insert(
          BearTimeDatabase.tableReviewState,
          review.toDbMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        updatedWords += 1;
      }

      void putConfig(String key, String value) =>
          batch.insert(BearTimeDatabase.tableAppConfig, {
            'key': key,
            'value': value,
            'updated_at_ms': _now().millisecondsSinceEpoch,
          }, conflictAlgorithm: ConflictAlgorithm.replace);

      final passedHere = _decodeIdSet(config[configPassedLessonIds]);
      final passedAll = {...passedHere, ...backup.passedLessonIds};
      if (passedAll.length > passedHere.length) {
        putConfig(
          configPassedLessonIds,
          jsonEncode(passedAll.toList()..sort()),
        );
      }
      if (isFreshDevice) {
        if (canUseDisabledUnits) {
          putConfig(
            configDisabledUnitIds,
            jsonEncode(backup.disabledUnitIds.toList()..sort()),
          );
        }
        if (backup.selectedGrade case final grade?) {
          putConfig(_configSelectedGrade, grade.toString());
        }
      }
      await batch.commit(noResult: true);

      return ProgressRestoreResult(
        addedSessions: addedSessions,
        updatedWords: updatedWords,
        addedPassedLessons: passedAll.length - passedHere.length,
      );
    });
    await _reloadCatalogFromDb();
    return result;
  }

  static Future<Map<String, String>> _readConfig(DatabaseExecutor db) async => {
    for (final row in await db.query(BearTimeDatabase.tableAppConfig))
      row['key']! as String: row['value']! as String,
  };

  Future<void> close() => _database.close();
}
