import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:beartime/core/backup/progress_backup.dart';
import 'package:beartime/core/content/lesson_package_importer.dart';
import 'package:beartime/core/database/beartime_database.dart';
import 'package:beartime/core/guard/guard_state.dart';
import 'package:beartime/core/learning/learning_repository.dart';
import 'package:beartime/core/learning/quiz_models.dart';
import 'package:beartime/features/parent/parent_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fake_guard_bridge.dart';
import 'fake_parent_bridge.dart';
import 'test_learning_fixtures.dart';

/// Một "máy": kho dữ liệu riêng, cùng gói bài học.
class _Phone {
  _Phone(this.repo, this.db, this.dir);

  final LearningRepository repo;
  final BearTimeDatabase db;
  final Directory dir;
  final guard = FakeGuardBridge(
    initialState: const GuardState(
      remainingSeconds: 0,
      earnedTodaySeconds: 0,
      usedTodaySeconds: 0,
      isForceLocked: false,
      lastResetDate: '2027-01-04',
    ),
  );
  static var clock = DateTime(2027, 1, 4, 9);

  static Future<_Phone> open() async {
    final dir = Directory.systemTemp.createTempSync('beartime_backup_');
    final db = await BearTimeDatabase.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfiNoIsolate,
    );
    final repo = LearningRepository(
      database: db,
      importer: LessonPackageImporter(
        database: db,
        assetSource: InMemoryLessonAssetSource({
          'gs1': buildFakeLessonZip(sampleGrade1UnitsJson()),
        }),
        storageRoot: Directory('${dir.path}/lessons'),
      ),
      now: () => clock,
    );
    await repo.initialize();
    return _Phone(repo, db, dir);
  }

  /// Học bài duy nhất của lớp 1, sai [wrong] từ đầu.
  Future<void> study(String sessionId, {int wrong = 0}) async {
    final lesson =
        (await repo.loadCatalogSnapshot()).currentGradeLessons.single;
    await repo.settleCompletedSession(
      sessionId: sessionId,
      lesson: lesson,
      attempts: [
        for (var i = 0; i < lesson.items.length; i++)
          QuestionAttempt(
            itemId: lesson.items[i].id,
            type: QuestionType.listenAndChoose,
            firstTryCorrect: i >= wrong,
            tooFast: false,
            answerDuration: const Duration(seconds: 3),
          ),
      ],
      startedAt: clock,
      guard: guard,
    );
  }

  Future<Map<String, Object?>> progress() async {
    final s = await repo.loadCatalogSnapshot();
    return {
      'stars': s.bestStars,
      'today': s.todayCompletionCounts,
      'trouble': [for (final w in s.troubleWords) (w.item.id, w.wrongCount)],
      'weeks': [for (final w in s.weeks) (w.passed, w.studyDays)],
      'reviews': await db.db.query('review_state', orderBy: 'item_id'),
    };
  }

  Future<void> close() async {
    guard.dispose();
    await repo.close();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  }
}

Uint8List _zip(String name, Object? json) {
  final data = utf8.encode(jsonEncode(json));
  final archive = Archive()..addFile(ArchiveFile(name, data.length, data));
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  sqfliteFfiInit();
  setUp(() => _Phone.clock = DateTime(2027, 1, 4, 9));

  test('đổi máy: máy mới có đủ sao, tuần đã qua, từ sai nhưng không được cộng phút', () async {
    final oldPhone = await _Phone.open();
    final newPhone = await _Phone.open();
    addTearDown(oldPhone.close);
    addTearDown(newPhone.close);

    await oldPhone.study('s1', wrong: 2);
    final lessonId = (await oldPhone.repo.loadCatalogSnapshot())
        .currentGradeLessons
        .single
        .id;
    await oldPhone.db.setConfig(
      LearningRepository.configPassedLessonIds,
      jsonEncode([lessonId]),
    );

    final bytes = (await oldPhone.repo.exportProgress()).toBytes();
    final result = await newPhone.repo.restoreProgress(
      ProgressBackup.parse(bytes),
    );

    expect(result.addedSessions, 1);
    expect(result.addedPassedLessons, 1);
    final restored = await newPhone.progress();
    expect(restored, await oldPhone.progress());
    expect(restored['weeks'], [(true, 1)]);
    expect(restored['trouble'], hasLength(2));
    expect(await newPhone.db.db.query('wallet_ledger'), isEmpty);
    expect((await newPhone.guard.getState()).remainingSeconds, 0);
  });

  test(
    'khôi phục bản cũ hoặc khôi phục hai lần không làm lùi tiến độ',
    () async {
      final phone = await _Phone.open();
      addTearDown(phone.close);
      await phone.study('s1', wrong: 3);
      final older = ProgressBackup.parse(
        (await phone.repo.exportProgress()).toBytes(),
      );

      _Phone.clock = DateTime(2027, 1, 5, 9);
      await phone.study('s2');
      final before = await phone.progress();

      for (var i = 0; i < 2; i++) {
        final result = await phone.repo.restoreProgress(older);
        expect(result.changedNothing, isTrue);
      }
      expect(await phone.progress(), before);
    },
  );

  test('máy mới lấy Unit đã tắt của máy cũ; máy đang học thì giữ lựa chọn của mình', () async {
    final oldPhone = await _Phone.open();
    final newPhone = await _Phone.open();
    addTearDown(oldPhone.close);
    addTearDown(newPhone.close);
    await oldPhone.repo.setDisabledUnitIds({'ss1_u01'});
    await oldPhone.study('s1');
    final backup = await oldPhone.repo.exportProgress();

    await newPhone.repo.restoreProgress(backup);
    expect(newPhone.repo.disabledUnitIds, {'ss1_u01'});

    await newPhone.repo.setDisabledUnitIds({});
    await newPhone.repo.restoreProgress(backup);
    expect(newPhone.repo.disabledUnitIds, isEmpty);
  });

  test('từ chối file không phải bản sao lưu', () {
    Matcher fails(String text) => throwsA(
      isA<ProgressBackupException>().having(
        (e) => e.message,
        'message',
        contains(text),
      ),
    );
    final valid = {
      'format': ProgressBackup.format,
      'version': 1,
      'created_at_ms': 1,
      'sessions': <Object?>[],
      'reviews': <Object?>[],
      'passed_lesson_ids': <Object?>[],
      'disabled_unit_ids': <Object?>[],
      'selected_grade': 1,
    };
    const entry = 'beartime-backup.json';
    expect(ProgressBackup.parse(_zip(entry, valid)).selectedGrade, 1);

    final bytes = _zip(entry, valid);
    for (final bad in [
      Uint8List(0),
      Uint8List.fromList(utf8.encode('xin chào')),
      Uint8List.sublistView(bytes, 0, bytes.length ~/ 2),
      _zip(entry, {...valid, 'format': 'khác'}),
      _zip(entry, {
        ...valid,
        'sessions': [
          {'id': 's1'},
        ],
      }),
    ]) {
      expect(() => ProgressBackup.parse(bad), fails('không phải bản sao lưu'));
    }
    expect(
      () => ProgressBackup.parse(_zip(entry, {...valid, 'version': 2})),
      fails('mới hơn'),
    );
    expect(
      () => ProgressBackup.parse(buildFakeLessonZip(sampleGrade1UnitsJson())),
      fails('gói bài học'),
    );
  });

  testWidgets('phụ huynh lưu file rồi khôi phục sang máy mới', (tester) async {
    tester.view.physicalSize = const Size(1080, 9000);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    final phones = (await tester.runAsync(() async {
      final oldPhone = await _Phone.open();
      await oldPhone.study('s1', wrong: 2);
      return (oldPhone, await _Phone.open());
    }))!;
    final (oldPhone, newPhone) = phones;
    addTearDown(oldPhone.close);
    addTearDown(newPhone.close);

    Future<FakeParentBridge> openParentArea(_Phone phone) async {
      final parent = FakeParentBridge(initialPin: '1234');
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: ParentScreen(
            guard: phone.guard,
            parent: parent,
            repository: phone.repo,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('pin_verify_input')), '1234');
      await tester.tap(find.byKey(const Key('pin_verify_submit')));
      await tester.pumpAndSettle();
      return parent;
    }

    final oldParent = await openParentArea(oldPhone);
    await tester.tap(find.byKey(const Key('backup_save_btn')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Đã lưu file BearTime-sao-luu-2027-01-04'),
      findsOne,
    );
    expect(oldParent.beginFilePickCalls, 1);
    await tester.tap(find.byKey(const Key('backup_telegram_btn')));
    await tester.pumpAndSettle();
    expect(oldParent.telegramBackups, hasLength(1));

    final file = File('${newPhone.dir.path}/picked.zip')
      ..writeAsBytesSync(oldParent.savedBackups.single);
    final newParent = await openParentArea(newPhone);
    newParent.nextPickedZipPath = file.path;
    await tester.tap(find.byKey(const Key('backup_pick_btn')));
    await tester.pumpAndSettle();
    expect(find.textContaining('1 buổi học, 7 từ đã học'), findsOne);
    expect(file.existsSync(), isFalse);
    // Xem trước chưa được ghi gì.
    expect((await newPhone.repo.exportProgress()).sessions, isEmpty);

    await tester.tap(find.byKey(const Key('backup_restore_btn')));
    await tester.pumpAndSettle();
    expect(find.textContaining('thêm 1 buổi học và 7 từ'), findsOne);
    expect(await newPhone.progress(), await oldPhone.progress());
  });
}
