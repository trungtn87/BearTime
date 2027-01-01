import 'dart:convert';
import 'dart:io';

import 'package:beartime/core/content/lesson_package_importer.dart';
import 'package:beartime/core/database/beartime_database.dart';
import 'package:beartime/core/guard/guard_state.dart';
import 'package:beartime/core/learning/learning_repository.dart';
import 'package:beartime/core/learning/quiz_generator.dart';
import 'package:beartime/core/learning/quiz_models.dart';
import 'package:beartime/features/parent/parent_screen.dart';
import 'package:beartime/features/quiz/quiz_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fake_guard_bridge.dart';
import 'fake_parent_bridge.dart';
import 'test_learning_fixtures.dart';

List<Map<String, Object?>> _buildGradeUnitsJson({
  required int grade,
  required List<int> unitSizes,
}) {
  return [
    for (var u = 0; u < unitSizes.length; u++)
      {
        'id': 'gs${grade}_u${(u + 1).toString().padLeft(2, '0')}',
        'grade': grade,
        'book_name': 'Global Success $grade',
        'unit_number': u + 1,
        'title': 'Unit ${u + 1}',
        'items': [
          for (var i = 0; i < unitSizes[u]; i++)
            {
              'id':
                  'gs${grade}_u${(u + 1).toString().padLeft(2, '0')}_${(i + 1).toString().padLeft(2, '0')}',
              'item_type': 'vocab',
              'en_text': 'g${grade}u${u + 1}word${i + 1}',
              'vi_meaning': 'nghĩa lớp $grade u${u + 1} từ ${i + 1}',
              'audio_file':
                  'gs${grade}_u${(u + 1).toString().padLeft(2, '0')}_${(i + 1).toString().padLeft(2, '0')}.mp3',
            },
        ],
      },
  ];
}

void main() {
  sqfliteFfiInit();

  Future<({BearTimeDatabase db, LearningRepository repo, Directory tempDir})>
  createRepo(
    Map<String, List<Map<String, Object?>>> packagesJson, {
    DateTime Function()? now,
  }) async {
    final tempDir = Directory.systemTemp.createTempSync('beartime_units_');
    final db = await BearTimeDatabase.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfiNoIsolate,
    );
    final zipMap = {
      for (final e in packagesJson.entries) e.key: buildFakeLessonZip(e.value),
    };
    final importer = LessonPackageImporter(
      database: db,
      assetSource: InMemoryLessonAssetSource(zipMap),
      storageRoot: Directory('${tempDir.path}/lessons'),
      now: now,
    );
    final repo = LearningRepository(database: db, importer: importer, now: now);
    await repo.initialize();
    return (db: db, repo: repo, tempDir: tempDir);
  }

  test('lọc Unit tắt khỏi bài học, sổ câu sai, số từ đến hạn nhưng giữ review_state và đáp án nhiễu', () async {
    var clock = DateTime(2027, 1, 1, 9, 0);
    final env = await createRepo({
      'gs1': _buildGradeUnitsJson(grade: 1, unitSizes: [6, 6]),
    }, now: () => clock);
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
      if (env.tempDir.existsSync()) env.tempDir.deleteSync(recursive: true);
    });

    final initialCatalog = await env.repo.loadCatalogSnapshot();
    expect(initialCatalog.currentGradeLessons, hasLength(2));

    // Làm sai 1 từ ở gs1_u01 để tạo review_state + sổ câu sai.
    final firstLesson = initialCatalog.currentGradeLessons.first;
    final wrongItemId = firstLesson.items.first.id;
    await env.repo.settleCompletedSession(
      sessionId: 'sess_u1_wrong',
      lesson: firstLesson,
      attempts: [
        for (final item in firstLesson.items)
          QuestionAttempt(
            itemId: item.id,
            type: QuestionType.listenAndChoose,
            firstTryCorrect: item.id != wrongItemId,
            tooFast: false,
            answerDuration: const Duration(seconds: 3),
          ),
      ],
      startedAt: clock.subtract(const Duration(minutes: 1)),
      guard: guard,
    );

    // Cho thời gian trôi qua hạn SM-2 để có dueReviewCount > 0.
    clock = clock.add(const Duration(days: 2));
    expect((await env.repo.getWrongBookItems(grade: 1)).length, 1);
    expect(await env.repo.getDueReviewCount(grade: 1), greaterThan(0));

    // Tắt Unit 1 (gs1_u01); lớp 1 vẫn còn Unit 2 (6 từ) -> hợp lệ.
    await env.repo.setDisabledUnitIds({'gs1_u01'});

    // Kiểm tra lưu đúng app_config khóa disabled_unit_ids.
    final rawConfig = await env.db.getConfig(
      LearningRepository.configDisabledUnitIds,
    );
    expect(jsonDecode(rawConfig!), ['gs1_u01']);

    final afterDisable = await env.repo.loadCatalogSnapshot();
    expect(afterDisable.currentGradeLessons, hasLength(1));
    expect(
      afterDisable.currentGradeLessons.single.items.every(
        (i) => i.unitId == 'gs1_u02',
      ),
      isTrue,
    );
    // Từ của Unit 1 không còn xuất hiện trong sổ câu sai và số từ đến hạn.
    expect(await env.repo.getWrongBookItems(grade: 1), isEmpty);
    expect(await env.repo.getDueReviewCount(grade: 1), 0);
    // Nhưng vẫn còn trong allItems để dùng làm đáp án nhiễu.
    expect(env.repo.allItems.any((i) => i.unitId == 'gs1_u01'), isTrue);
    final gen = QuizGenerator();
    final questions = gen.generateSession(
      sessionItems: afterDisable.currentGradeLessons.single.items,
      distractorPool: env.repo.allItems,
    );
    expect(questions, hasLength(6));

    // Bật lại Unit 1 -> review_state và sổ câu sai còn nguyên!
    await env.repo.setDisabledUnitIds(const {});
    expect(
      (await env.repo.getWrongBookItems(grade: 1)).map((i) => i.id).toList(),
      [wrongItemId],
    );
    expect(await env.repo.getDueReviewCount(grade: 1), greaterThan(0));
  });

  test('không cho lưu lớp còn 1–5 từ đang bật và repository tự ẩn lớp có dưới 6 từ', () async {
    final env = await createRepo({
      'gs1': _buildGradeUnitsJson(grade: 1, unitSizes: [5, 4]),
      'gs2': _buildGradeUnitsJson(grade: 2, unitSizes: [6]),
    });
    addTearDown(() async {
      await env.repo.close();
      if (env.tempDir.existsSync()) env.tempDir.deleteSync(recursive: true);
    });

    // Tắt gs1_u02 -> lớp 1 còn 5 từ -> phải báo lỗi "Cần ít nhất 6 từ".
    await expectLater(
      env.repo.setDisabledUnitIds({'gs1_u02'}),
      throwsA(
        isA<UnitToggleValidationException>().having(
          (e) => e.message,
          'message',
          contains('Cần ít nhất 6 từ'),
        ),
      ),
    );

    // Ghi trực tiếp vào DB để kiểm tra lớp phòng vệ của repository: lớp 1 chỉ còn 5 từ -> bị ẩn.
    await env.db.setConfig(
      LearningRepository.configDisabledUnitIds,
      jsonEncode(['gs1_u02']),
    );
    await env.repo.reloadCatalog();
    final snap = await env.repo.loadCatalogSnapshot();
    expect(snap.availableGrades, [2]);
    expect(snap.lessonsByGrade.containsKey(1), isFalse);
  });

  testWidgets(
    'UI bật/tắt Unit: chặn lưu khi còn 1–5 từ, hỏi xác nhận khi tắt hết mọi lớp và QuizScreen hiện đúng thông báo',
    (tester) async {
      final env = (await tester.runAsync(
        () => createRepo({
          'gs1': _buildGradeUnitsJson(grade: 1, unitSizes: [5, 4]),
        }),
      ))!;
      final guard = FakeGuardBridge();
      final parent = FakeParentBridge(initialPin: '1234');
      addTearDown(() async {
        guard.dispose();
        await env.repo.close();
        if (env.tempDir.existsSync()) env.tempDir.deleteSync(recursive: true);
      });

      await tester.pumpWidget(
        MaterialApp(
          home: ParentScreen(
            guard: guard,
            parent: parent,
            repository: env.repo,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('pin_verify_input')), '1234');
      await tester.tap(find.byKey(const Key('pin_verify_submit')));
      await tester.pumpAndSettle();

      // Mở danh sách Unit lớp 1.
      final gradeTile = find.byKey(const Key('parent_grade_tile_1'));
      await tester.scrollUntilVisible(
        gradeTile,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(gradeTile);
      await tester.pumpAndSettle();

      // Tắt gs1_u02 (4 từ) -> còn 5 từ -> bấm Lưu phải báo "Cần ít nhất 6 từ" và không lưu.
      final unit2Switch = find.byKey(const Key('unit_switch_gs1_u02'));
      await tester.scrollUntilVisible(
        unit2Switch,
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(unit2Switch);
      await tester.pumpAndSettle();

      final saveBtn = find.byKey(const Key('unit_toggles_save_btn'));
      await tester.scrollUntilVisible(
        saveBtn,
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      expect(find.textContaining('Cần ít nhất 6 từ'), findsWidgets);
      expect(env.repo.disabledUnitIds, isEmpty);

      // Bấm "Tắt tất cả" cho lớp 1 -> bấm Lưu -> hỏi xác nhận tắt hết mọi lớp.
      final disableAllBtn = find.byKey(const Key('grade_1_disable_all'));
      await tester.ensureVisible(disableAllBtn);
      await tester.pumpAndSettle();
      await tester.tap(disableAllBtn);
      await tester.pumpAndSettle();

      await tester.ensureVisible(saveBtn);
      await tester.pumpAndSettle();
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.byKey(const Key('confirm_disable_all_units_btn')));
      await tester.pumpAndSettle();

      expect(env.repo.disabledUnitIds, {'gs1_u01', 'gs1_u02'});

      // Mở QuizScreen khi tất cả Unit đều tắt -> hiện "Phụ huynh chưa bật Unit nào", KHÔNG hiện "Chưa có gói bài học".
      await tester.pumpWidget(
        MaterialApp(
          home: QuizScreen(
            guard: guard,
            repository: env.repo,
            audioPlayer: FakeLessonAudioPlayer(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Phụ huynh chưa bật Unit nào'), findsOneWidget);
      expect(find.text('Chưa có gói bài học'), findsNothing);
    },
  );
}
