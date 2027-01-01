import 'dart:io';

import 'package:beartime/core/content/lesson_package_importer.dart';
import 'package:beartime/core/database/beartime_database.dart';
import 'package:beartime/core/guard/guard_state.dart';
import 'package:beartime/core/learning/learning_repository.dart';
import 'package:beartime/core/learning/quiz_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fake_guard_bridge.dart';
import 'test_learning_fixtures.dart';

void main() {
  sqfliteFfiInit();

  Future<({BearTimeDatabase db, LearningRepository repo, Directory tempDir})>
  createRepo({
    required Map<String, List<Map<String, Object?>>> packagesJson,
    DateTime Function()? now,
  }) async {
    final tempDir = await Directory.systemTemp.createTemp('beartime_test_');
    final db = await BearTimeDatabase.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfiNoIsolate,
    );
    final zipMap = {
      for (final entry in packagesJson.entries)
        entry.key: buildFakeLessonZip(entry.value),
    };
    final importer = LessonPackageImporter(
      database: db,
      assetSource: InMemoryLessonAssetSource(zipMap),
      storageRoot: Directory('${tempDir.path}/lessons'),
      now: now,
    );
    final repo = LearningRepository(database: db, importer: importer, now: now);
    return (db: db, repo: repo, tempDir: tempDir);
  }

  test('tạo đúng 6 bảng SQLite và không có bảng monitored_apps', () async {
    final env = await createRepo(packagesJson: const {});
    addTearDown(() async {
      await env.repo.close();
      await env.tempDir.delete(recursive: true);
    });

    final rows = await env.db.db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table'",
    );
    final tables = rows.map((r) => r['name']! as String).toSet();
    expect(
      tables,
      containsAll([
        'units',
        'learning_items',
        'study_sessions',
        'wallet_ledger',
        'review_state',
        'app_config',
      ]),
    );
    expect(tables, isNot(contains('monitored_apps')));
  });

  test('không có gói zip vẫn khởi tạo sạch và báo chưa có bài học', () async {
    final env = await createRepo(packagesJson: const {});
    addTearDown(() async {
      await env.repo.close();
      await env.tempDir.delete(recursive: true);
    });

    final report = await env.repo.initialize();
    expect(report.packagesFound, 0);
    expect(report.hasLessons, isFalse);

    final snapshot = await env.repo.loadCatalogSnapshot();
    expect(snapshot.hasLessons, isFalse);
    expect(snapshot.currentGradeLessons, isEmpty);
  });

  test(
    'giải nén zip, nạp SQLite, nạp lại được khi dở dang và không nạp trùng',
    () async {
      final env = await createRepo(
        packagesJson: {'gs1': sampleGrade1UnitsJson()},
      );
      addTearDown(() async {
        await env.repo.close();
        await env.tempDir.delete(recursive: true);
      });

      // Giả lập lần nạp trước bị tắt giữa chừng: mới ghi dở 1 Unit, chưa có dấu hoàn tất ở app_config.
      await env.db.db.insert(BearTimeDatabase.tableUnits, {
        'id': 'gs1_u01',
        'grade': 1,
        'book_name': 'Global Success 1',
        'unit_number': 1,
        'title': 'Half Imported',
        'sort_order': 0,
        'package_id': 'gs1',
      });

      // Lần mở tiếp theo phải nạp đủ lại không bị trùng.
      final firstReport = await env.repo.initialize();
      expect(firstReport.packagesImported, 1);
      expect(firstReport.packagesSkipped, 0);
      expect(firstReport.totalUnitsInDb, 2);
      expect(firstReport.totalItemsInDb, 7);

      // File mp3 đã được giải nén ra thư mục cục bộ.
      final firstItem = env.repo.allItems.first;
      expect(firstItem.audioPath, isNotNull);
      expect(File(firstItem.audioPath!).existsSync(), isTrue);

      // Mở lại lần nữa phải bỏ qua (không nạp trùng).
      final secondReport = await env.repo.initialize();
      expect(secondReport.packagesImported, 0);
      expect(secondReport.packagesSkipped, 1);
      expect(secondReport.totalUnitsInDb, 2);
      expect(secondReport.totalItemsInDb, 7);
    },
  );

  test(
    'sổ câu sai ưu tiên từ sai và gỡ sau 2 phiên liên tiếp đúng ngay lần đầu',
    () async {
      var clock = DateTime(2027, 1, 1, 9, 0);
      final env = await createRepo(
        packagesJson: {'gs1': sampleGrade1UnitsJson()},
        now: () => clock,
      );
      final guard = FakeGuardBridge(
        initialState: const GuardState(
          remainingSeconds: 0,
          earnedTodaySeconds: 0,
          usedTodaySeconds: 0,
          isForceLocked: false,
          lastResetDate: '2027-01-01',
        ),
      );
      addTearDown(() async {
        guard.dispose();
        await env.repo.close();
        await env.tempDir.delete(recursive: true);
      });

      await env.repo.initialize();
      final catalog = await env.repo.loadCatalogSnapshot();
      final lesson = catalog.currentGradeLessons.single;
      final targetWrongId = lesson.items.last.id;

      // Phiên 1: làm sai đúng 1 từ cuối (`ss1_u01_01`).
      final attempts1 = [
        for (final item in lesson.items)
          QuestionAttempt(
            itemId: item.id,
            type: QuestionType.listenAndChoose,
            firstTryCorrect: item.id != targetWrongId,
            tooFast: false,
            answerDuration: const Duration(seconds: 3),
          ),
      ];
      await env.repo.settleCompletedSession(
        sessionId: 'sess_wrong_1',
        lesson: lesson,
        attempts: attempts1,
        startedAt: clock.subtract(const Duration(minutes: 2)),
        guard: guard,
      );

      final wrongItems1 = await env.repo.getWrongBookItems(grade: 1);
      expect(wrongItems1.map((i) => i.id).toList(), [targetWrongId]);

      // Phiên sau phải ưu tiên đưa từ trong sổ câu sai lên đầu danh sách.
      final nextPrepared = await env.repo.prepareSessionItems(lesson);
      expect(nextPrepared.first.id, targetWrongId);

      // Bài ôn sổ câu sai phải đủ 6–8 câu và chứa từ sai ở đầu.
      final wrongLesson = await env.repo.buildWrongBookLesson(1);
      expect(wrongLesson, isNotNull);
      expect(wrongLesson!.items.length, inInclusiveRange(6, 8));
      expect(wrongLesson.items.first.id, targetWrongId);

      // Phiên 2: đúng ngay lần đầu lần thứ 1 -> vẫn còn trong sổ câu sai.
      clock = clock.add(const Duration(hours: 1));
      await env.repo.settleCompletedSession(
        sessionId: 'sess_wrong_2',
        lesson: lesson,
        attempts: [
          for (final item in lesson.items)
            QuestionAttempt(
              itemId: item.id,
              type: QuestionType.listenAndChoose,
              firstTryCorrect: true,
              tooFast: false,
              answerDuration: const Duration(seconds: 3),
            ),
        ],
        startedAt: clock.subtract(const Duration(minutes: 2)),
        guard: guard,
      );
      expect((await env.repo.getWrongBookItems(grade: 1)).map((i) => i.id), [
        targetWrongId,
      ]);

      // Phiên 3: đúng ngay lần đầu lần thứ 2 liên tiếp -> ra khỏi sổ câu sai!
      clock = clock.add(const Duration(hours: 1));
      await env.repo.settleCompletedSession(
        sessionId: 'sess_wrong_3',
        lesson: lesson,
        attempts: [
          for (final item in lesson.items)
            QuestionAttempt(
              itemId: item.id,
              type: QuestionType.listenAndChoose,
              firstTryCorrect: true,
              tooFast: false,
              answerDuration: const Duration(seconds: 3),
            ),
        ],
        startedAt: clock.subtract(const Duration(minutes: 2)),
        guard: guard,
      );
      expect(await env.repo.getWrongBookItems(grade: 1), isEmpty);
    },
  );

  test('không cộng trùng theo sessionId, xử lý lỗi ví không ghi sổ cái, lặp bài 100%/30%/0% và trần ngày', () async {
    var clock = DateTime(2027, 1, 1, 10, 0);
    final env = await createRepo(
      packagesJson: {'gs1': sampleGrade1UnitsJson()},
      now: () => clock,
    );
    final guard = FakeGuardBridge(
      initialState: const GuardState(
        remainingSeconds: 0,
        earnedTodaySeconds: 0,
        usedTodaySeconds: 0,
        isForceLocked: false,
        lastResetDate: '2027-01-01',
      ),
    );
    addTearDown(() async {
      guard.dispose();
      await env.repo.close();
      await env.tempDir.delete(recursive: true);
    });

    await env.repo.initialize();
    final lesson =
        (await env.repo.loadCatalogSnapshot()).currentGradeLessons.single;
    final perfectAttempts = [
      for (final item in lesson.items)
        QuestionAttempt(
          itemId: item.id,
          type: QuestionType.listenAndChoose,
          firstTryCorrect: true,
          tooFast: false,
          answerDuration: const Duration(seconds: 3),
        ),
    ];

    // 1. Giả lập cộng lỗi Kotlin: không ghi wallet_ledger, báo lỗi để thử lại.
    guard.nextRewardError = StateError('channel disconnected');
    final failedCredit = await env.repo.settleCompletedSession(
      sessionId: 'sess_1',
      lesson: lesson,
      attempts: perfectAttempts,
      startedAt: clock.subtract(const Duration(minutes: 2)),
      guard: guard,
    );
    expect(failedCredit.walletError, isTrue);
    expect(failedCredit.canRetryCredit, isTrue);
    expect(failedCredit.creditedSeconds, 0);
    expect(guard.rewardCalls, isEmpty);
    expect(await env.db.db.query(BearTimeDatabase.tableWalletLedger), isEmpty);

    // 2. Thử cộng lại cùng sessionId -> thành công +900s và ghi wallet_ledger.
    final retried = await env.repo.settleCompletedSession(
      sessionId: 'sess_1',
      lesson: lesson,
      attempts: perfectAttempts,
      startedAt: clock.subtract(const Duration(minutes: 2)),
      guard: guard,
    );
    expect(retried.walletError, isFalse);
    expect(retried.creditedSeconds, 900);
    expect(guard.rewardCalls, [900]);

    // 3. Gọi lại lần nữa cùng sessionId (mở lại màn hình / bấm lại) -> KHÔNG cộng trùng!
    final duplicate = await env.repo.settleCompletedSession(
      sessionId: 'sess_1',
      lesson: lesson,
      attempts: perfectAttempts,
      startedAt: clock.subtract(const Duration(minutes: 2)),
      guard: guard,
    );
    expect(duplicate.alreadySettled, isTrue);
    expect(duplicate.creditedSeconds, 900);
    expect(guard.rewardCalls, [900]);

    // 4. Lần đạt thứ 2 cùng bài trong ngày -> 30% = 270s (4,5 phút).
    final pass2 = await env.repo.settleCompletedSession(
      sessionId: 'sess_2',
      lesson: lesson,
      attempts: perfectAttempts,
      startedAt: clock.subtract(const Duration(minutes: 2)),
      guard: guard,
    );
    expect(pass2.creditedSeconds, 270);
    expect(guard.rewardCalls, [900, 270]);

    // 5. Lần đạt thứ 3 cùng bài trong ngày -> 0s.
    final pass3 = await env.repo.settleCompletedSession(
      sessionId: 'sess_3',
      lesson: lesson,
      attempts: perfectAttempts,
      startedAt: clock.subtract(const Duration(minutes: 2)),
      guard: guard,
    );
    expect(pass3.creditedSeconds, 0);
    expect(guard.rewardCalls, [900, 270]);

    // 6. Qua mốc 05:00 sáng hôm sau + gần chạm trần Kotlin (đã kiếm 3000s) -> chỉ cộng phần còn lại 600s.
    clock = DateTime(2027, 1, 2, 5, 1);
    guard.emitState(
      const GuardState(
        remainingSeconds: 100,
        earnedTodaySeconds: 3000,
        usedTodaySeconds: 2900,
        isForceLocked: false,
        lastResetDate: '2027-01-02',
      ),
    );
    final nextDayCapped = await env.repo.settleCompletedSession(
      sessionId: 'sess_4',
      lesson: lesson,
      attempts: perfectAttempts,
      startedAt: clock.subtract(const Duration(minutes: 1)),
      guard: guard,
    );
    expect(nextDayCapped.creditedSeconds, 600);
    expect(guard.rewardCalls, [900, 270, 600]);
  });

  test('ghi ledger pending trước khi cộng: addRewardSeconds xong mà DB lỗi thì không cộng trùng khi gọi lại', () async {
    final clock = DateTime(2027, 1, 1, 10, 0);
    final env = await createRepo(
      packagesJson: {'gs1': sampleGrade1UnitsJson()},
      now: () => clock,
    );
    final guard = FakeGuardBridge(
      initialState: const GuardState(
        remainingSeconds: 0,
        earnedTodaySeconds: 0,
        usedTodaySeconds: 0,
        isForceLocked: false,
        lastResetDate: '2027-01-01',
      ),
    );
    addTearDown(() async {
      guard.dispose();
      await env.repo.close();
      await env.tempDir.delete(recursive: true);
    });

    await env.repo.initialize();
    final lesson =
        (await env.repo.loadCatalogSnapshot()).currentGradeLessons.single;
    final perfectAttempts = [
      for (final item in lesson.items)
        QuestionAttempt(
          itemId: item.id,
          type: QuestionType.listenAndChoose,
          firstTryCorrect: true,
          tooFast: false,
          answerDuration: const Duration(seconds: 3),
        ),
    ];

    // Cài trigger làm hỏng giao dịch cập nhật sau khi Kotlin addRewardSeconds đã thành công.
    await env.db.db.execute('''
        CREATE TRIGGER fail_post_credit_update
        BEFORE UPDATE ON ${BearTimeDatabase.tableStudySessions}
        BEGIN
          SELECT RAISE(ABORT, 'simulated_post_credit_db_failure');
        END;
      ''');

    final firstResult = await env.repo.settleCompletedSession(
      sessionId: 'sess_post_credit_db_fail',
      lesson: lesson,
      attempts: perfectAttempts,
      startedAt: clock.subtract(const Duration(minutes: 2)),
      guard: guard,
    );
    expect(guard.rewardCalls, [900]);
    expect(firstResult.walletError, isTrue);
    expect(firstResult.canRetryCredit, isFalse);

    final ledgerRows = await env.db.db.query(
      BearTimeDatabase.tableWalletLedger,
      where: 'session_id = ?',
      whereArgs: ['sess_post_credit_db_fail'],
    );
    expect(ledgerRows, hasLength(1));
    expect(ledgerRows.first['status'], 'pending');

    // Gỡ trigger (DB hồi phục) và thử gọi settle lại -> TUYỆT ĐỐI không được gọi addRewardSeconds lần 2.
    await env.db.db.execute('DROP TRIGGER fail_post_credit_update');

    final retryResult = await env.repo.settleCompletedSession(
      sessionId: 'sess_post_credit_db_fail',
      lesson: lesson,
      attempts: perfectAttempts,
      startedAt: clock.subtract(const Duration(minutes: 2)),
      guard: guard,
    );
    expect(guard.rewardCalls, [900]);
    expect(retryResult.alreadySettled, isTrue);
    expect(retryResult.canRetryCredit, isFalse);
  });
}
