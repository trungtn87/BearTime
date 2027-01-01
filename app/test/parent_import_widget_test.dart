import 'dart:async';
import 'dart:io';

import 'package:beartime/core/content/lesson_package_importer.dart';
import 'package:beartime/core/database/beartime_database.dart';
import 'package:beartime/core/learning/learning_repository.dart';
import 'package:beartime/features/parent/parent_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fake_guard_bridge.dart';
import 'fake_parent_bridge.dart';
import 'test_learning_fixtures.dart';

void main() {
  sqfliteFfiInit();

  testWidgets(
    'chọn file zip gọi beginFilePick/endFilePick, không khóa khi xuống nền lúc chọn file, xem trước rồi nhập và nạp lại repository',
    (tester) async {
      final prepared = (await tester.runAsync(() async {
        final tempDir = Directory.systemTemp.createTempSync('beartime_imp_ui_');
        final db = await BearTimeDatabase.open(
          path: inMemoryDatabasePath,
          factory: databaseFactoryFfiNoIsolate,
        );
        final importer = LessonPackageImporter(
          database: db,
          assetSource: InMemoryLessonAssetSource(const {}),
          storageRoot: Directory(p.join(tempDir.path, 'lessons')),
        );
        final repo = LearningRepository(database: db, importer: importer);
        await repo.initialize();

        final zipFile = File(p.join(tempDir.path, 'gs1.zip'));
        await zipFile.writeAsBytes(buildFakeLessonZip(sampleGrade1UnitsJson()));
        return (tempDir: tempDir, repo: repo, zipPath: zipFile.path);
      }))!;

      final guard = FakeGuardBridge();
      final parent = FakeParentBridge(initialPin: '1234')
        ..nextPickedZipPath = prepared.zipPath
        ..onPickFile = () {
          // Mô phỏng hệ thống chuyển sang app Files (app xuống nền rồi quay lại) trong lúc đang chọn file.
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.hidden,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.paused,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.hidden,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        };

      addTearDown(() async {
        guard.dispose();
        await prepared.repo.close();
        if (prepared.tempDir.existsSync()) {
          prepared.tempDir.deleteSync(recursive: true);
        }
      });

      await tester.pumpWidget(
        MaterialApp(
          home: ParentScreen(
            guard: guard,
            parent: parent,
            repository: prepared.repo,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Mở khóa PIN.
      await tester.enterText(find.byKey(const Key('pin_verify_input')), '1234');
      await tester.tap(find.byKey(const Key('pin_verify_submit')));
      await tester.pumpAndSettle();

      // Bấm chọn file zip từ bộ nhớ máy.
      final pickBtn = find.byKey(const Key('zip_pick_file_btn'));
      await tester.scrollUntilVisible(
        pickBtn,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(pickBtn);
      for (var i = 0; i < 60; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        if (find
            .byKey(const Key('zip_preview_summary'))
            .evaluate()
            .isNotEmpty) {
          break;
        }
      }
      await tester.pumpAndSettle();

      // Đã gọi beginFilePick & endFilePick, KHÔNG bị khóa PIN khi xuống nền lúc chọn file.
      expect(parent.beginFilePickCalls, 1);
      expect(parent.endFilePickCalls, 1);
      expect(find.byKey(const Key('pin_verify_input')), findsNothing);
      expect(
        find.textContaining('Lớp 1: thêm 2 Unit, cập nhật 0 Unit, 7 từ'),
        findsOneWidget,
      );

      // Bấm Nhập -> lưu SQLite và nạp lại danh mục repository ngay.
      final confirmBtn = find.byKey(const Key('zip_confirm_import_btn'));
      await tester.ensureVisible(confirmBtn);
      await tester.pumpAndSettle();
      await tester.tap(confirmBtn);
      for (var i = 0; i < 60; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        if (find.textContaining('Đã nhập gói bài học').evaluate().isNotEmpty) {
          break;
        }
      }
      await tester.pumpAndSettle();

      expect(prepared.repo.allUnits, hasLength(2));
      expect(find.textContaining('Đã nhập gói bài học'), findsOneWidget);
    },
  );

  testWidgets(
    'đóng màn hình khi đang nhập không gây lỗi setState sau dispose',
    (tester) async {
      final prepared = (await tester.runAsync(() async {
        final tempDir = Directory.systemTemp.createTempSync(
          'beartime_imp_disp_',
        );
        final db = await BearTimeDatabase.open(
          path: inMemoryDatabasePath,
          factory: databaseFactoryFfiNoIsolate,
        );
        final importer = LessonPackageImporter(
          database: db,
          assetSource: InMemoryLessonAssetSource(const {}),
          storageRoot: Directory(p.join(tempDir.path, 'lessons')),
        );
        final repo = LearningRepository(database: db, importer: importer);
        await repo.initialize();

        final zipFile = File(p.join(tempDir.path, 'gs1.zip'));
        await zipFile.writeAsBytes(buildFakeLessonZip(sampleGrade1UnitsJson()));
        return (tempDir: tempDir, repo: repo, zipPath: zipFile.path);
      }))!;

      final guard = FakeGuardBridge();
      final parent = FakeParentBridge(initialPin: '1234')
        ..nextPickedZipPath = prepared.zipPath;

      addTearDown(() async {
        guard.dispose();
        await prepared.repo.close();
        if (prepared.tempDir.existsSync()) {
          prepared.tempDir.deleteSync(recursive: true);
        }
      });

      await tester.pumpWidget(
        MaterialApp(
          home: ParentScreen(
            guard: guard,
            parent: parent,
            repository: prepared.repo,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('pin_verify_input')), '1234');
      await tester.tap(find.byKey(const Key('pin_verify_submit')));
      await tester.pumpAndSettle();

      final pickBtn = find.byKey(const Key('zip_pick_file_btn'));
      await tester.scrollUntilVisible(
        pickBtn,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(pickBtn);
      await tester.pump();

      // Đóng ParentScreen ngay giữa lúc đang giải nén/kiểm tra ngoài luồng UI.
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: Text('Quiz'))),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'hết hạn miễn trừ 3 phút khi chọn file thì khóa khu vực phụ huynh',
    (tester) async {
      final guard = FakeGuardBridge();
      final parent = FakeParentBridge(initialPin: '1234')
        ..nextEndFilePickExpired = true
        ..nextPickedZipPath = null;
      addTearDown(guard.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: ParentScreen(guard: guard, parent: parent),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('pin_verify_input')), '1234');
      await tester.tap(find.byKey(const Key('pin_verify_submit')));
      await tester.pumpAndSettle();

      final pickBtn = find.byKey(const Key('zip_pick_file_btn'));
      await tester.scrollUntilVisible(
        pickBtn,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(pickBtn);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('pin_verify_input')), findsOneWidget);
    },
  );

  testWidgets(
    'Android trả onActivityResult trước onResume (paused->hidden->inactive->resumed) không bị khóa lại và tự xóa file tạm beartime_pick_*.zip',
    (tester) async {
      final prepared = (await tester.runAsync(() async {
        final tempDir = Directory.systemTemp.createTempSync(
          'beartime_pick_bug1_',
        );
        final db = await BearTimeDatabase.open(
          path: inMemoryDatabasePath,
          factory: databaseFactoryFfiNoIsolate,
        );
        final importer = LessonPackageImporter(
          database: db,
          assetSource: InMemoryLessonAssetSource(const {}),
          storageRoot: Directory(p.join(tempDir.path, 'lessons')),
        );
        final repo = LearningRepository(database: db, importer: importer);
        await repo.initialize();

        final pickedZip = File(p.join(tempDir.path, 'beartime_pick_12345.zip'));
        await pickedZip.writeAsBytes(
          buildFakeLessonZip(sampleGrade1UnitsJson()),
        );
        return (tempDir: tempDir, repo: repo, pickedZip: pickedZip);
      }))!;

      final pickCompleter = Completer<String?>();
      final guard = FakeGuardBridge();
      final parent = FakeParentBridge(initialPin: '1234')
        ..pickZipOverride = () => pickCompleter.future;

      addTearDown(() async {
        guard.dispose();
        await prepared.repo.close();
        if (prepared.tempDir.existsSync()) {
          prepared.tempDir.deleteSync(recursive: true);
        }
      });

      await tester.pumpWidget(
        MaterialApp(
          home: ParentScreen(
            guard: guard,
            parent: parent,
            repository: prepared.repo,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('pin_verify_input')), '1234');
      await tester.tap(find.byKey(const Key('pin_verify_submit')));
      await tester.pumpAndSettle();

      final pickBtn = find.byKey(const Key('zip_pick_file_btn'));
      await tester.scrollUntilVisible(
        pickBtn,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(pickBtn);
      await tester.pump();

      // 1. App đi xuống nền khi hệ thống mở app Files.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();

      // 2. Android trả onActivityResult TRƯỚC onResume -> _isPickingFile trở về false.
      pickCompleter.complete(prepared.pickedZip.path);
      for (var i = 0; i < 60; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        if (!prepared.pickedZip.existsSync()) break;
      }

      // 3. Sau đó Android mới gọi onResume: Flutter sinh paused -> hidden -> inactive -> resumed.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      // Phải VẪN MỞ KHÓA, giữ bản xem trước và file tạm beartime_pick_*.zip đã được xóa!
      expect(find.byKey(const Key('pin_verify_input')), findsNothing);
      expect(
        find.textContaining('Lớp 1: thêm 2 Unit, cập nhật 0 Unit, 7 từ'),
        findsOneWidget,
      );
      expect(prepared.pickedZip.existsSync(), isFalse);
    },
  );

  testWidgets('file tạm beartime_pick_*.zip cũng được xóa khi gói zip lỗi', (
    tester,
  ) async {
    final prepared = (await tester.runAsync(() async {
      final tempDir = Directory.systemTemp.createTempSync('beartime_pick_err_');
      final db = await BearTimeDatabase.open(
        path: inMemoryDatabasePath,
        factory: databaseFactoryFfiNoIsolate,
      );
      final importer = LessonPackageImporter(
        database: db,
        assetSource: InMemoryLessonAssetSource(const {}),
        storageRoot: Directory(p.join(tempDir.path, 'lessons')),
      );
      final repo = LearningRepository(database: db, importer: importer);
      await repo.initialize();

      final badZip = File(p.join(tempDir.path, 'beartime_pick_bad.zip'));
      await badZip.writeAsBytes([1, 2, 3, 4, 5]);
      return (tempDir: tempDir, repo: repo, badZip: badZip);
    }))!;

    final guard = FakeGuardBridge();
    final parent = FakeParentBridge(initialPin: '1234')
      ..nextPickedZipPath = prepared.badZip.path;

    addTearDown(() async {
      guard.dispose();
      await prepared.repo.close();
      if (prepared.tempDir.existsSync()) {
        prepared.tempDir.deleteSync(recursive: true);
      }
    });

    await tester.pumpWidget(
      MaterialApp(
        home: ParentScreen(
          guard: guard,
          parent: parent,
          repository: prepared.repo,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('pin_verify_input')), '1234');
    await tester.tap(find.byKey(const Key('pin_verify_submit')));
    await tester.pumpAndSettle();

    final pickBtn = find.byKey(const Key('zip_pick_file_btn'));
    await tester.scrollUntilVisible(
      pickBtn,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(pickBtn);
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      if (!prepared.badZip.existsSync()) break;
    }
    await tester.pumpAndSettle();

    expect(prepared.badZip.existsSync(), isFalse);
  });
}
