import 'dart:io';
import 'dart:math';

import 'package:beartime/core/content/lesson_package_importer.dart';
import 'package:beartime/core/database/beartime_database.dart';
import 'package:beartime/core/guard/guard_state.dart';
import 'package:beartime/core/learning/learning_repository.dart';
import 'package:beartime/features/parent/parent_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fake_guard_bridge.dart';
import 'fake_parent_bridge.dart';
import 'test_learning_fixtures.dart';

void main() {
  sqfliteFfiInit();

  Future<({BearTimeDatabase db, LearningRepository repo, Directory tempDir})>
  createRepo(DateTime Function() now) async {
    final tempDir = Directory.systemTemp.createTempSync(
      'beartime_parent_dash_',
    );
    final db = await BearTimeDatabase.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfiNoIsolate,
    );
    final importer = LessonPackageImporter(
      database: db,
      assetSource: InMemoryLessonAssetSource(const {}),
      storageRoot: Directory('${tempDir.path}/lessons'),
      now: now,
    );
    final repo = LearningRepository(database: db, importer: importer, now: now);
    await repo.initialize();
    return (db: db, repo: repo, tempDir: tempDir);
  }

  Future<void> unlockParent(WidgetTester tester, String pin) async {
    await tester.enterText(find.byKey(const Key('pin_verify_input')), pin);
    await tester.tap(find.byKey(const Key('pin_verify_submit')));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'bảng điều khiển nhanh: -10 phút khi còn dưới 10 phút, giữ nguyên earnedToday, ghi wallet_ledger, chạm liên tiếp nhanh và khóa/mở khóa',
    (tester) async {
      final clock = DateTime(2027, 1, 1, 10, 0);
      final env = (await tester.runAsync(() => createRepo(() => clock)))!;
      final guard = FakeGuardBridge(
        initialState: const GuardState(
          remainingSeconds: 240,
          earnedTodaySeconds: 900,
          usedTodaySeconds: 660,
          isForceLocked: false,
          lastResetDate: '2027-01-01',
        ),
      );
      final parent = FakeParentBridge(initialPin: '1234');

      addTearDown(() async {
        guard.dispose();
        await env.repo.close();
        if (env.tempDir.existsSync()) {
          env.tempDir.deleteSync(recursive: true);
        }
      });

      await tester.pumpWidget(
        MaterialApp(
          home: ParentScreen(
            guard: guard,
            parent: parent,
            repository: env.repo,
            now: () => clock,
            random: Random(7),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await unlockParent(tester, '1234');

      expect(find.text('04:00'), findsOneWidget);
      expect(find.textContaining('15 phút'), findsOneWidget);
      expect(find.textContaining('11 phút'), findsOneWidget);

      // -10 phút khi ví còn 4 phút (240s) -> kẹp về 0, appliedSeconds = -240, earnedTodaySeconds vẫn 900.
      await tester.tap(find.byKey(const Key('parent_sub_10_btn')));
      await tester.pumpAndSettle();

      expect(guard.adjustCalls, [-600]);
      expect(find.text('00:00'), findsOneWidget);
      final stateAfterSub = await guard.getState();
      expect(stateAfterSub.remainingSeconds, 0);
      expect(stateAfterSub.earnedTodaySeconds, 900);

      // Chạm liên tiếp nhanh 3 lần vào +10 phút -> tính đúng 3 lần (+1800s).
      await tester.tap(find.byKey(const Key('parent_add_10_btn')));
      await tester.tap(find.byKey(const Key('parent_add_10_btn')));
      await tester.tap(find.byKey(const Key('parent_add_10_btn')));
      await tester.pumpAndSettle();

      expect(guard.adjustCalls, [-600, 600, 600, 600]);
      final stateAfterAdd = await guard.getState();
      expect(stateAfterAdd.remainingSeconds, 1800);
      expect(stateAfterAdd.earnedTodaySeconds, 900);
      expect(find.text('30:00'), findsOneWidget);

      // Kiểm tra wallet_ledger có đủ 4 dòng với session_id parent_*, lesson_id = parent_adjust, status = parent.
      final rows = (await tester.runAsync(
        () => env.db.db.query(
          BearTimeDatabase.tableWalletLedger,
          orderBy: 'rowid ASC',
        ),
      ))!;
      expect(rows, hasLength(4));
      expect(rows[0]['lesson_id'], 'parent_adjust');
      expect(rows[0]['status'], 'parent');
      expect(rows[0]['seconds'], -240);
      expect(rows[0]['session_id'].toString(), startsWith('parent_'));
      expect(rows[1]['seconds'], 600);
      expect(rows[2]['seconds'], 600);
      expect(rows[3]['seconds'], 600);
      expect(rows.map((r) => r['session_id']).toSet().length, 4);

      // Khóa máy ngay -> hiện rõ trạng thái đang khóa -> Mở khóa.
      await tester.tap(find.byKey(const Key('parent_force_lock_btn')));
      await tester.pumpAndSettle();
      expect(guard.forceLockCalls, [true]);
      expect(find.textContaining('Đang khóa máy'), findsOneWidget);
      expect(find.text('Mở khóa'), findsOneWidget);

      await tester.tap(find.byKey(const Key('parent_force_lock_btn')));
      await tester.pumpAndSettle();
      expect(guard.forceLockCalls, [true, false]);
      expect(find.text('Khóa máy ngay'), findsOneWidget);
    },
  );

  testWidgets(
    'ghi wallet_ledger lỗi vẫn giữ kết quả ví, không cộng lại, và không tràn trên 320x568',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final clock = DateTime(2027, 1, 1, 10, 0);
      final env = (await tester.runAsync(() => createRepo(() => clock)))!;
      await tester.runAsync(() async {
        await env.db.db.execute('''
          CREATE TRIGGER fail_parent_ledger
          BEFORE INSERT ON ${BearTimeDatabase.tableWalletLedger}
          BEGIN
            SELECT RAISE(ABORT, 'ledger_insert_failed');
          END;
        ''');
      });

      final guard = FakeGuardBridge(
        initialState: const GuardState(
          remainingSeconds: 600,
          earnedTodaySeconds: 300,
          usedTodaySeconds: 0,
          isForceLocked: false,
          lastResetDate: '2027-01-01',
        ),
      );
      final parent = FakeParentBridge(initialPin: '1234');

      addTearDown(() async {
        guard.dispose();
        await env.repo.close();
        if (env.tempDir.existsSync()) {
          env.tempDir.deleteSync(recursive: true);
        }
      });

      await tester.pumpWidget(
        MaterialApp(
          home: ParentScreen(
            guard: guard,
            parent: parent,
            repository: env.repo,
            now: () => clock,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await unlockParent(tester, '1234');

      await tester.tap(find.byKey(const Key('parent_add_10_btn')));
      await tester.pumpAndSettle();

      // Ví vẫn tăng đúng 1 lần (+600s), không gọi lại dù ghi ledger lỗi.
      expect(guard.adjustCalls, [600]);
      expect((await guard.getState()).remainingSeconds, 1200);
      expect(tester.takeException(), isNull);
    },
  );
}
