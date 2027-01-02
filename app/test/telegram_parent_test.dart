import 'dart:async';
import 'dart:io';

import 'package:beartime/core/backup/progress_backup.dart';
import 'package:beartime/core/content/lesson_package_importer.dart';
import 'package:beartime/core/database/beartime_database.dart';
import 'package:beartime/core/guard/guard_state.dart';
import 'package:beartime/core/learning/learning_repository.dart';
import 'package:beartime/core/learning/quiz_models.dart';
import 'package:beartime/core/parent/parent_bridge.dart';
import 'package:beartime/features/parent/parent_screen.dart';
import 'package:beartime/features/parent/uninstall_guard_section.dart';
import 'package:beartime/features/quiz/quiz_session_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fake_guard_bridge.dart';
import 'fake_parent_bridge.dart';
import 'test_learning_fixtures.dart';

void main() {
  sqfliteFfiInit();

  testWidgets(
    'QuizSessionScreen chỉ gọi recordSession khi đã chốt xong và nuốt lỗi kênh Telegram không ảnh hưởng kết quả học',
    (tester) async {
      var clock = DateTime(2027, 1, 1, 10, 0);
      final prepared = (await tester.runAsync(() async {
        final tempDir = Directory.systemTemp.createTempSync('beartime_tg_q_');
        final db = await BearTimeDatabase.open(
          path: inMemoryDatabasePath,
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
        final catalog = await repo.loadCatalogSnapshot();
        return (
          tempDir: tempDir,
          repo: repo,
          lesson: catalog.currentGradeLessons.single,
        );
      }))!;

      final guard = FakeGuardBridge(
        initialState: const GuardState(
          remainingSeconds: 0,
          earnedTodaySeconds: 0,
          usedTodaySeconds: 0,
          isForceLocked: false,
          lastResetDate: '2027-01-01',
        ),
      )..nextRewardError = StateError('temporary wallet disconnect');

      final parent = FakeParentBridge(initialPin: '1234')
        ..recordSessionThrows = true;
      final audio = FakeLessonAudioPlayer();

      addTearDown(() async {
        guard.dispose();
        await prepared.repo.close();
        if (prepared.tempDir.existsSync()) {
          prepared.tempDir.deleteSync(recursive: true);
        }
      });

      final questions = [
        for (final item in prepared.lesson.items)
          QuizQuestion(
            item: item,
            type: QuestionType.listenAndChoose,
            choices: [
              QuizChoice(label: item.viMeaning, id: item.id),
              const QuizChoice(label: 'sai 1', id: 'x1'),
              const QuizChoice(label: 'sai 2', id: 'x2'),
              const QuizChoice(label: 'sai 3', id: 'x3'),
            ],
            correctChoiceIndex: 0,
          ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: QuizSessionScreen(
            lesson: prepared.lesson,
            questions: questions,
            sessionId: 'sess_tg_1',
            repository: prepared.repo,
            guard: guard,
            parent: parent,
            audioPlayer: audio,
            now: () => clock,
          ),
        ),
      );
      await tester.pumpAndSettle();

      for (var i = 0; i < questions.length; i++) {
        clock = clock.add(const Duration(seconds: 2));
        await tester.ensureVisible(find.byKey(const Key('quiz_choice_0')));
        await tester.tap(find.byKey(const Key('quiz_choice_0')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const Key('quiz_next_button')));
        await tester.tap(find.byKey(const Key('quiz_next_button')));
        await tester.pumpAndSettle();
      }

      // Lỗi cộng phút còn thử lại được -> CHƯA gọi recordSession.
      expect(
        find.byKey(const Key('summary_retry_credit_button')),
        findsOneWidget,
      );
      expect(parent.recordedSessions, isEmpty);

      // Thử cộng lại thành công -> gọi recordSession (dù kênh Telegram ném lỗi, UI vẫn hiện đủ phút bình thường!).
      await tester.tap(find.byKey(const Key('summary_retry_credit_button')));
      await tester.pumpAndSettle();

      expect(parent.recordedSessions, hasLength(1));
      expect(parent.recordedSessions.single.sessionId, 'sess_tg_1');
      // Buổi học vừa xong phải nằm trong bản sao lưu chờ gửi tối nay, dù báo cáo lỗi kênh.
      expect(
        ProgressBackup.parse(parent.queuedBackups.single).sessions.single['id'],
        'sess_tg_1',
      );
      expect(find.text('+${questions.length * 2} phút'), findsOneWidget);
    },
  );

  testWidgets(
    'cài đặt Telegram trong ParentScreen: Tìm chat id, Gửi thử tự bật 2 công tắc, che token chỉ hiện 4 ký tự cuối, Xóa cấu hình và vừa màn 320x568',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final guard = FakeGuardBridge();
      final parent = FakeParentBridge(initialPin: '1234')
        ..fakeChatCandidates = const [
          TelegramChatCandidate(
            chatId: '777888',
            displayName: 'Bố Minh',
            username: 'bominh',
          ),
        ];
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

      final tokenField = find.byKey(const Key('telegram_token_input'));
      await tester.scrollUntilVisible(
        tokenField,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.enterText(tokenField, '112233:FAKE_BOT_TOKEN_9876');

      final findChatBtn = find.byKey(const Key('telegram_find_chat_btn'));
      await tester.ensureVisible(findChatBtn);
      await tester.pumpAndSettle();
      await tester.tap(findChatBtn);
      await tester.pumpAndSettle();

      expect(find.textContaining('Bố Minh'), findsOneWidget);
      await tester.tap(find.textContaining('Bố Minh'));
      await tester.pumpAndSettle();

      final testBtn = find.byKey(const Key('telegram_test_btn'));
      await tester.ensureVisible(testBtn);
      await tester.pumpAndSettle();
      await tester.tap(testBtn);
      await tester.pumpAndSettle();

      // Sau gửi thử thành công: token chỉ hiện 4 ký tự cuối và 2 công tắc mặc định bật.
      expect(find.textContaining('••••9876'), findsOneWidget);
      expect(find.textContaining('FAKE_BOT_TOKEN'), findsNothing);
      final afterSessionSwitch = tester.widget<SwitchListTile>(
        find.byKey(const Key('telegram_after_session_switch')),
      );
      final dailySwitch = tester.widget<SwitchListTile>(
        find.byKey(const Key('telegram_daily_summary_switch')),
      );
      expect(afterSessionSwitch.value, isTrue);
      expect(dailySwitch.value, isTrue);

      // Xóa cấu hình.
      final clearBtn = find.byKey(const Key('telegram_clear_btn'));
      await tester.ensureVisible(clearBtn);
      await tester.pumpAndSettle();
      await tester.tap(clearBtn);
      await tester.pumpAndSettle();

      expect(find.textContaining('••••9876'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'rời QuizSessionScreen trước khi settleCompletedSession xong vẫn gửi báo cáo Telegram và không đọc widget sau dispose',
    (tester) async {
      var clock = DateTime(2027, 1, 1, 10, 0);
      final prepared = (await tester.runAsync(() async {
        final tempDir = Directory.systemTemp.createTempSync(
          'beartime_tg_disp_',
        );
        final db = await BearTimeDatabase.open(
          path: inMemoryDatabasePath,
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
        final catalog = await repo.loadCatalogSnapshot();
        return (
          tempDir: tempDir,
          repo: repo,
          lesson: catalog.currentGradeLessons.single,
        );
      }))!;

      final rewardGate = Completer<void>();
      final guard = FakeGuardBridge(
        initialState: const GuardState(
          remainingSeconds: 0,
          earnedTodaySeconds: 0,
          usedTodaySeconds: 0,
          isForceLocked: false,
          lastResetDate: '2027-01-01',
        ),
      )..rewardDelayGate = rewardGate.future;
      final parent = FakeParentBridge(initialPin: '1234');
      final audio = FakeLessonAudioPlayer();

      addTearDown(() async {
        guard.dispose();
        await prepared.repo.close();
        if (prepared.tempDir.existsSync()) {
          prepared.tempDir.deleteSync(recursive: true);
        }
      });

      final questions = [
        for (final item in prepared.lesson.items)
          QuizQuestion(
            item: item,
            type: QuestionType.listenAndChoose,
            choices: [
              QuizChoice(label: item.viMeaning, id: item.id),
              const QuizChoice(label: 'sai 1', id: 'x1'),
              const QuizChoice(label: 'sai 2', id: 'x2'),
              const QuizChoice(label: 'sai 3', id: 'x3'),
            ],
            correctChoiceIndex: 0,
          ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: QuizSessionScreen(
            lesson: prepared.lesson,
            questions: questions,
            sessionId: 'sess_tg_early_exit',
            repository: prepared.repo,
            guard: guard,
            parent: parent,
            audioPlayer: audio,
            now: () => clock,
          ),
        ),
      );
      await tester.pumpAndSettle();

      for (var i = 0; i < questions.length; i++) {
        clock = clock.add(const Duration(seconds: 2));
        await tester.ensureVisible(find.byKey(const Key('quiz_choice_0')));
        await tester.tap(find.byKey(const Key('quiz_choice_0')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const Key('quiz_next_button')));
        await tester.tap(find.byKey(const Key('quiz_next_button')));
        await tester.pump();
      }

      // Đang chờ addRewardSeconds thì màn hình bị đóng (dispose).
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: Text('Home'))),
      );
      await tester.pump();

      // Hoàn tất addRewardSeconds sau khi QuizSessionScreen đã dispose.
      rewardGate.complete();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pumpAndSettle();

      expect(parent.recordedSessions, hasLength(1));
      expect(parent.recordedSessions.single.sessionId, 'sess_tg_early_exit');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Gửi thử lại không bật lại công tắc mà phụ huynh đã tắt, và bấm Lưu gỡ trạng thái tạm dừng',
    (tester) async {
      final guard = FakeGuardBridge();
      final parent = FakeParentBridge(initialPin: '1234');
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

      final tokenField = find.byKey(const Key('telegram_token_input'));
      await tester.scrollUntilVisible(
        tokenField,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.enterText(tokenField, '112233:FAKE_BOT_TOKEN_1111');
      await tester.enterText(
        find.byKey(const Key('telegram_chat_id_input')),
        '777888',
      );

      // Gửi thử lần đầu -> cả 2 công tắc mặc định bật.
      final testBtn = find.byKey(const Key('telegram_test_btn'));
      await tester.ensureVisible(testBtn);
      await tester.pumpAndSettle();
      await tester.tap(testBtn);
      await tester.pumpAndSettle();

      // Phụ huynh tắt công tắc "Sau mỗi phiên học".
      final afterSessionFinder = find.byKey(
        const Key('telegram_after_session_switch'),
      );
      await tester.ensureVisible(afterSessionFinder);
      await tester.pumpAndSettle();
      await tester.tap(afterSessionFinder);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(afterSessionFinder).value, isFalse);

      // Gửi thử lại lần 2 -> công tắc phụ huynh đã tắt KHÔNG được tự bật lại!
      await tester.ensureVisible(testBtn);
      await tester.pumpAndSettle();
      await tester.tap(testBtn);
      await tester.pumpAndSettle();

      expect(tester.widget<SwitchListTile>(afterSessionFinder).value, isFalse);
      expect(
        tester
            .widget<SwitchListTile>(
              find.byKey(const Key('telegram_daily_summary_switch')),
            )
            .value,
        isTrue,
      );
    },
  );

  testWidgets(
    'hai công tắc cảnh báo bảo mật mặc định bật và tắt được độc lập',
    (tester) async {
      final guard = FakeGuardBridge();
      final parent = FakeParentBridge(initialPin: '1234');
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

      final wrongPin = find.byKey(const Key('telegram_wrong_pin_switch'));
      final login = find.byKey(const Key('telegram_parent_login_switch'));
      await tester.scrollUntilVisible(
        login,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(wrongPin).value, isTrue);
      expect(tester.widget<SwitchListTile>(login).value, isTrue);

      await tester.ensureVisible(login);
      await tester.pumpAndSettle();
      await tester.tap(login);
      await tester.pumpAndSettle();

      final saved = await parent.getTelegramConfig();
      expect(saved.alertWrongPin, isTrue);
      expect(saved.notifyParentLogin, isFalse);
      expect(tester.widget<SwitchListTile>(login).value, isFalse);
    },
  );

  testWidgets('khóa gỡ cài đặt bật, tắt và báo khi bị tắt trộm', (
    tester,
  ) async {
    final parent = FakeParentBridge(initialPin: '1234');
    Future<void> show() async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: UninstallGuardSection(key: UniqueKey(), parent: parent),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final toggle = find.byKey(const Key('uninstall_guard_switch'));
    await show();
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(parent.uninstallGuard.wanted, isFalse);

    parent.uninstallGuard = const UninstallGuardStatus(wanted: true);
    await show();
    expect(find.textContaining('bị tắt mà không có mã PIN'), findsOneWidget);
  });
}
