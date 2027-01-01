import 'dart:io';

import 'package:beartime/core/content/lesson_package_importer.dart';
import 'package:beartime/core/database/beartime_database.dart';
import 'package:beartime/core/guard/guard_state.dart';
import 'package:beartime/core/learning/learning_repository.dart';
import 'package:beartime/core/learning/quiz_models.dart';
import 'package:beartime/core/parent/parent_bridge.dart';
import 'package:beartime/features/parent/parent_screen.dart';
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

      // Thử cộng lại thành công -> gọi recordSession (dù kênh Telegram ném lỗi, UI vẫn hiện +15 phút bình thường!).
      await tester.tap(find.byKey(const Key('summary_retry_credit_button')));
      await tester.pumpAndSettle();

      expect(parent.recordedSessions, hasLength(1));
      expect(parent.recordedSessions.single.sessionId, 'sess_tg_1');
      expect(find.text('+15 phút'), findsOneWidget);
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
}
