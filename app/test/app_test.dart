import 'dart:io';
import 'dart:math';

import 'package:beartime/app.dart';
import 'package:beartime/core/content/lesson_package_importer.dart';
import 'package:beartime/core/database/beartime_database.dart';
import 'package:beartime/core/learning/learning_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fake_guard_bridge.dart';
import 'fake_parent_bridge.dart';
import 'test_learning_fixtures.dart';

void main() {
  sqfliteFfiInit();

  testWidgets('màn hình chính hiện số phút và mở được các màn hình khác', (
    tester,
  ) async {
    final guard = FakeGuardBridge();
    final emptyEnv = (await tester.runAsync(() async {
      final tempDir = Directory.systemTemp.createTempSync(
        'beartime_app_empty_',
      );
      final db = await BearTimeDatabase.open(
        path: inMemoryDatabasePath,
        factory: databaseFactoryFfiNoIsolate,
      );
      final importer = LessonPackageImporter(
        database: db,
        assetSource: InMemoryLessonAssetSource(const {}),
        storageRoot: Directory('${tempDir.path}/lessons'),
      );
      final repo = LearningRepository(database: db, importer: importer);
      await repo.initialize();
      return (repo: repo, tempDir: tempDir);
    }))!;
    addTearDown(() async {
      guard.dispose();
      await emptyEnv.repo.close();
      if (emptyEnv.tempDir.existsSync()) {
        emptyEnv.tempDir.deleteSync(recursive: true);
      }
    });

    await tester.pumpWidget(
      BearTimeApp(
        guard: guard,
        parent: FakeParentBridge(initialPin: null),
        learningRepository: emptyEnv.repo,
        audioPlayer: FakeLessonAudioPlayer(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('02:00'), findsOneWidget);

    for (final (open, expectedText) in [
      (find.text('Học ngay'), 'Chưa có gói bài học'),
      (find.byTooltip('Cấp quyền'), '4 quyền cần cấp'),
      (find.byTooltip('Phụ huynh'), 'Tạo mã PIN'),
    ]) {
      await tester.tap(open);
      await tester.pumpAndSettle();
      expect(find.textContaining(expectedText), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
    }

    // Khi overlay gọi mở thẳng /quiz trong lúc app đang chạy sẵn.
    guard.emitNavigation(Routes.quiz);
    await tester.pumpAndSettle();
    expect(find.textContaining('Chưa có gói bài học'), findsOneWidget);
  });

  testWidgets(
    'dùng chung repository cấp app, không đóng nhầm DB singleInstance và bỏ qua openRoute /quiz khi đang học',
    (tester) async {
      var clock = DateTime(2027, 1, 1, 9, 0, 0);
      final guard = FakeGuardBridge();
      final audio = FakeLessonAudioPlayer();

      // Chuẩn bị DB file thật (singleInstance: true) ngoài FakeAsync để không chặn I/O đĩa.
      final prepared = (await tester.runAsync(() async {
        final tempDir = Directory.systemTemp.createTempSync(
          'beartime_app_shared_',
        );
        final dbPath = '${tempDir.path}/shared_beartime.db';
        final db = await BearTimeDatabase.open(
          path: dbPath,
          factory: databaseFactoryFfiNoIsolate,
        );
        final importer = LessonPackageImporter(
          database: db,
          assetSource: InMemoryLessonAssetSource({
            'gs1': buildFakeLessonZip(sampleGrade1UnitsJson()),
          }),
          storageRoot: Directory('${tempDir.path}/lessons'),
          now: () => clock,
        );
        final repo = LearningRepository(
          database: db,
          importer: importer,
          now: () => clock,
        );
        await repo.initialize();
        return (tempDir: tempDir, db: db, repo: repo);
      }))!;

      var loaderCalls = 0;

      addTearDown(() async {
        guard.dispose();
        await prepared.repo.close();
        if (prepared.tempDir.existsSync()) {
          prepared.tempDir.deleteSync(recursive: true);
        }
      });

      Future<LearningRepository> loadRepo() async {
        loaderCalls += 1;
        return prepared.repo;
      }

      await tester.pumpWidget(
        BearTimeApp(
          guard: guard,
          parent: FakeParentBridge(initialPin: '1234'),
          repositoryLoader: loadRepo,
          audioPlayer: audio,
          now: () => clock,
          random: Random(42),
        ),
      );
      await tester.pumpAndSettle();

      // Mở /quiz từ màn hình chính.
      await tester.tap(find.text('Học ngay'));
      await tester.pumpAndSettle();
      expect(find.text('Lớp 1'), findsOneWidget);
      expect(loaderCalls, 1);

      // Mở một bài học và làm xong câu 1 -> sang Câu 2.
      final lessonCard = find.byKey(
        const Key('lesson_card_g1_gs1_u01_01_ss1_u01_01'),
      );
      await tester.ensureVisible(lessonCard);
      await tester.tap(lessonCard);
      await tester.pumpAndSettle();
      expect(find.textContaining('Câu 1 /'), findsOneWidget);

      clock = clock.add(const Duration(seconds: 2));
      if (find.byKey(const Key('quiz_choice_0')).evaluate().isNotEmpty) {
        await tester.ensureVisible(find.byKey(const Key('quiz_choice_0')));
        await tester.tap(find.byKey(const Key('quiz_choice_0')));
        await tester.pumpAndSettle();
      } else {
        // Nếu câu 1 là ghép chữ, chọn lần lượt các thẻ rồi bấm Kiểm tra.
        for (var id = 0; id < 20; id++) {
          final tile = find.byKey(Key('scramble_tile_$id'));
          if (tile.evaluate().isEmpty) break;
          await tester.ensureVisible(tile);
          await tester.tap(tile);
          await tester.pump();
        }
        final submit = find.byKey(const Key('scramble_submit_button'));
        await tester.ensureVisible(submit);
        await tester.tap(submit);
        await tester.pumpAndSettle();
      }
      final nextBtn = find.byKey(const Key('quiz_next_button'));
      await tester.ensureVisible(nextBtn);
      await tester.tap(nextBtn);
      await tester.pumpAndSettle();
      expect(find.textContaining('Câu 2 /'), findsOneWidget);

      // Overlay gửi openRoute /quiz khi đang làm bài -> phải bỏ qua, không mất phiên, không mở lại/đóng DB.
      guard.emitNavigation(Routes.quiz);
      await tester.pumpAndSettle();
      expect(find.textContaining('Câu 2 /'), findsOneWidget);
      expect(loaderCalls, 1);
      expect(prepared.db.db.isOpen, isTrue);

      // Thoát phiên về /quiz, rồi về Home, sau đó mở lại /quiz -> vẫn dùng chung repository cấp app & DB còn mở.
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Thoát'));
      await tester.pumpAndSettle();
      expect(find.text('Lớp 1'), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Học ngay'), findsOneWidget);

      await tester.tap(find.text('Học ngay'));
      await tester.pumpAndSettle();
      expect(find.text('Lớp 1'), findsOneWidget);
      expect(loaderCalls, 1);
      expect(prepared.db.db.isOpen, isTrue);
    },
  );
}
