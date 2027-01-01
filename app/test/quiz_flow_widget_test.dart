import 'dart:io';
import 'dart:math';

import 'package:beartime/app.dart';
import 'package:beartime/core/content/learning_unit.dart';
import 'package:beartime/core/content/lesson_package_importer.dart';
import 'package:beartime/core/database/beartime_database.dart';
import 'package:beartime/core/guard/guard_state.dart';
import 'package:beartime/core/learning/learning_repository.dart';
import 'package:beartime/core/learning/quiz_models.dart';
import 'package:beartime/features/quiz/quiz_screen.dart';
import 'package:beartime/features/quiz/quiz_session_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fake_guard_bridge.dart';
import 'test_learning_fixtures.dart';

void main() {
  sqfliteFfiInit();

  Future<({LearningRepository repo, Directory tempDir})> openTestRepo({
    required WidgetTester tester,
    required Map<String, List<Map<String, Object?>>> packages,
    DateTime Function()? now,
  }) async {
    return (await tester.runAsync(() async {
      final tempDir = Directory.systemTemp.createTempSync('beartime_widget_');
      final db = await BearTimeDatabase.open(
        path: inMemoryDatabasePath,
        factory: databaseFactoryFfiNoIsolate,
      );
      final importer = LessonPackageImporter(
        database: db,
        assetSource: InMemoryLessonAssetSource({
          for (final e in packages.entries) e.key: buildFakeLessonZip(e.value),
        }),
        storageRoot: Directory('${tempDir.path}/lessons'),
        now: now,
      );
      final repo = LearningRepository(
        database: db,
        importer: importer,
        now: now,
      );
      await repo.initialize();
      return (repo: repo, tempDir: tempDir);
    }))!;
  }

  /// Tạo sẵn 6 câu hỏi bao phủ đủ cả 3 dạng bài để kiểm thử widget xác định.
  List<QuizQuestion> buildDeterministic6Questions(List<LearningItem> items) {
    final apple = items[0]; // apple (chữ trùng)
    final rideBike = items[1]; // ride a bike (cụm nhiều từ)
    final tshirt = items[2]; // T-shirt (gạch nối, chữ hoa)
    final oclock = items[3]; // o'clock (dấu nháy)
    final sunday = items[4]; // Sunday
    final book = items[5]; // book

    return [
      // 1. Nghe và chọn
      QuizQuestion(
        item: apple,
        type: QuestionType.listenAndChoose,
        choices: [
          QuizChoice(id: apple.id, label: apple.viMeaning),
          QuizChoice(id: rideBike.id, label: rideBike.viMeaning),
          QuizChoice(id: tshirt.id, label: tshirt.viMeaning),
          QuizChoice(id: oclock.id, label: oclock.viMeaning),
        ],
        correctChoiceIndex: 0,
      ),
      // 2. Ghép chữ (chữ trùng: apple)
      QuizQuestion(
        item: apple,
        type: QuestionType.wordScramble,
        scrambleMode: ScrambleMode.letters,
        scrambleTiles: const [
          ScrambleTile(id: 0, text: 'p'),
          ScrambleTile(id: 1, text: 'a'),
          ScrambleTile(id: 2, text: 'e'),
          ScrambleTile(id: 3, text: 'l'),
          ScrambleTile(id: 4, text: 'p'),
        ],
        targetTokens: const ['a', 'p', 'p', 'l', 'e'],
      ),
      // 3. Ghép cụm từ (cụm nhiều từ: ride a bike)
      QuizQuestion(
        item: rideBike,
        type: QuestionType.wordScramble,
        scrambleMode: ScrambleMode.words,
        scrambleTiles: const [
          ScrambleTile(id: 0, text: 'bike'),
          ScrambleTile(id: 1, text: 'ride'),
          ScrambleTile(id: 2, text: 'a'),
        ],
        targetTokens: const ['ride', 'a', 'bike'],
      ),
      // 4. Điền từ vào câu
      QuizQuestion(
        item: tshirt,
        type: QuestionType.sentenceFill,
        choices: [
          QuizChoice(id: oclock.id, label: "o'clock"),
          QuizChoice(id: tshirt.id, label: 'T-shirt'),
          QuizChoice(id: sunday.id, label: 'Sunday'),
          QuizChoice(id: book.id, label: 'book'),
        ],
        correctChoiceIndex: 1,
        sentenceWithBlank: 'He wears a blue _____.',
        sentenceVi: 'Cậu ấy mặc áo phông xanh.',
      ),
      // 5. Nghe và chọn
      QuizQuestion(
        item: sunday,
        type: QuestionType.listenAndChoose,
        choices: [
          QuizChoice(id: book.id, label: book.viMeaning),
          QuizChoice(id: sunday.id, label: sunday.viMeaning),
          QuizChoice(id: tshirt.id, label: tshirt.viMeaning),
          QuizChoice(id: apple.id, label: apple.viMeaning),
        ],
        correctChoiceIndex: 1,
      ),
      // 6. Điền từ vào câu
      QuizQuestion(
        item: oclock,
        type: QuestionType.sentenceFill,
        choices: [
          QuizChoice(id: oclock.id, label: "o'clock"),
          QuizChoice(id: book.id, label: 'book'),
          QuizChoice(id: apple.id, label: 'apple'),
          QuizChoice(id: sunday.id, label: 'Sunday'),
        ],
        correctChoiceIndex: 0,
        sentenceWithBlank: 'It is seven _____ now.',
        sentenceVi: 'Bây giờ là bảy giờ đúng.',
      ),
    ];
  }

  testWidgets('hiện thông báo Chưa có gói bài học khi không có zip', (
    tester,
  ) async {
    final env = await openTestRepo(tester: tester, packages: const {});
    final guard = FakeGuardBridge();
    final audio = FakeLessonAudioPlayer();
    addTearDown(() async {
      guard.dispose();
      await env.repo.close();
      if (env.tempDir.existsSync()) env.tempDir.deleteSync(recursive: true);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: QuizScreen(
          guard: guard,
          repository: env.repo,
          audioPlayer: audio,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Chưa có gói bài học'), findsOneWidget);
  });

  testWidgets(
    'trải nghiệm đủ 3 dạng bài, chống bấm đúp, phát lại âm thanh và cộng 15 phút trên màn hình nhỏ',
    (tester) async {
      // Màn hình nhỏ 360x640 để chắc chắn không tràn giao diện.
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      var clock = DateTime(2027, 1, 1, 10, 0, 0);
      final env = await openTestRepo(
        tester: tester,
        packages: {'gs1': sampleGrade1UnitsJson()},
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
      final audio = FakeLessonAudioPlayer();
      addTearDown(() async {
        guard.dispose();
        await env.repo.close();
        if (env.tempDir.existsSync()) env.tempDir.deleteSync(recursive: true);
      });

      final catalog = await env.repo.loadCatalogSnapshot();
      final lesson = catalog.currentGradeLessons.single;
      final questions = buildDeterministic6Questions(lesson.items);

      await tester.pumpWidget(
        MaterialApp(
          initialRoute: '/session',
          routes: {
            Routes.home: (_) => const Scaffold(body: Text('Home')),
            '/session': (_) => QuizSessionScreen(
              lesson: lesson,
              questions: questions,
              sessionId: 'widget_sess_pass',
              repository: env.repo,
              guard: guard,
              audioPlayer: audio,
              now: () => clock,
            ),
          },
        ),
      );
      await tester.pumpAndSettle();

      // Câu 1: Nghe và chọn (tự phát âm thanh, có nút Nghe lại).
      expect(find.text('Nghe và chọn'), findsOneWidget);
      expect(audio.playCalls.length, 1);
      await tester.tap(find.byKey(const Key('quiz_replay_audio_button')));
      await tester.pump();
      expect(audio.playCalls.length, 2);

      // Qua 2 giây rồi chọn đáp án đúng, chạm thêm lần nữa không tính thành 2 câu.
      clock = clock.add(const Duration(seconds: 2));
      final choice0 = find.byKey(const Key('quiz_choice_0'));
      final choice1q1 = find.byKey(const Key('quiz_choice_1'));
      await tester.ensureVisible(choice0);
      await tester.tap(choice0);
      await tester.pump();
      await tester.ensureVisible(choice1q1);
      await tester.tap(choice1q1);
      await tester.pump();
      expect(find.text('Chính xác!'), findsOneWidget);
      expect(find.text('Câu 1 / 6'), findsOneWidget);

      final nextBtn = find.byKey(const Key('quiz_next_button'));
      await tester.ensureVisible(nextBtn);
      await tester.tap(nextBtn);
      await tester.pumpAndSettle();

      // Câu 2: Ghép chữ với chữ trùng ("apple").
      expect(find.text('Ghép chữ'), findsOneWidget);
      clock = clock.add(const Duration(seconds: 3));
      for (final tileId in [1, 0, 4, 3, 2]) {
        final tileFinder = find.byKey(Key('scramble_tile_$tileId'));
        await tester.ensureVisible(tileFinder);
        await tester.tap(tileFinder);
        await tester.pump();
      }
      final submitScramble = find.byKey(const Key('scramble_submit_button'));
      await tester.ensureVisible(submitScramble);
      await tester.tap(submitScramble);
      await tester.pumpAndSettle();
      expect(find.text('Chính xác!'), findsOneWidget);

      await tester.ensureVisible(nextBtn);
      await tester.tap(nextBtn);
      await tester.pumpAndSettle();

      // Câu 3: Ghép cụm từ ("ride a bike").
      expect(find.text('Ghép cụm từ'), findsOneWidget);
      clock = clock.add(const Duration(seconds: 3));
      for (final tileId in [1, 2, 0]) {
        final tileFinder = find.byKey(Key('scramble_tile_$tileId'));
        await tester.ensureVisible(tileFinder);
        await tester.tap(tileFinder);
        await tester.pump();
      }
      await tester.ensureVisible(submitScramble);
      await tester.tap(submitScramble);
      await tester.pumpAndSettle();
      expect(find.text('Chính xác!'), findsOneWidget);

      await tester.ensureVisible(nextBtn);
      await tester.tap(nextBtn);
      await tester.pumpAndSettle();

      // Câu 4: Điền từ vào câu (có _____ và câu tiếng Việt).
      expect(find.text('Điền từ vào câu'), findsOneWidget);
      expect(find.text('He wears a blue _____.'), findsOneWidget);
      expect(find.text('Cậu ấy mặc áo phông xanh.'), findsOneWidget);
      clock = clock.add(const Duration(seconds: 2));
      final choice1 = find.byKey(const Key('quiz_choice_1'));
      await tester.ensureVisible(choice1);
      await tester.tap(choice1);
      await tester.pumpAndSettle();
      expect(find.text('Chính xác!'), findsOneWidget);

      await tester.ensureVisible(nextBtn);
      await tester.tap(nextBtn);
      await tester.pumpAndSettle();

      // Câu 5: Nghe và chọn -> giả lập bấm quá nhanh (< 1,2 giây) phải cảnh báo và tính là sai.
      clock = clock.add(const Duration(milliseconds: 500));
      final choice1q5 = find.byKey(const Key('quiz_choice_1'));
      await tester.ensureVisible(choice1q5);
      await tester.tap(choice1q5);
      await tester.pumpAndSettle();
      expect(find.textContaining('1,2 giây'), findsOneWidget);

      await tester.ensureVisible(nextBtn);
      await tester.tap(nextBtn);
      await tester.pumpAndSettle();

      // Câu 6: Điền từ vào câu -> chọn đúng sau 2 giây (tổng 5/6 >= 80% -> đạt +15 phút).
      clock = clock.add(const Duration(seconds: 2));
      final choice0q6 = find.byKey(const Key('quiz_choice_0'));
      await tester.ensureVisible(choice0q6);
      await tester.tap(choice0q6);
      await tester.pumpAndSettle();
      expect(find.text('Chính xác!'), findsOneWidget);

      await tester.ensureVisible(nextBtn);
      await tester.tap(nextBtn);
      await tester.pumpAndSettle();

      // Màn hình tổng kết: 5/6 câu đúng, cộng 900 giây (+15 phút) vào Kotlin.
      expect(guard.rewardCalls, [900]);
      expect(find.byKey(const Key('summary_reward_text')), findsOneWidget);
      expect(find.text('+15 phút'), findsOneWidget);
      expect(find.textContaining('5 / 6'), findsOneWidget);
      expect(find.textContaining('15:00'), findsOneWidget);
    },
  );

  testWidgets('cộng lỗi thì báo cho bé và cho phép Thử cộng lại không trùng', (
    tester,
  ) async {
    var clock = DateTime(2027, 1, 1, 11, 0, 0);
    final env = await openTestRepo(
      tester: tester,
      packages: {'gs1': sampleGrade1UnitsJson()},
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
    final audio = FakeLessonAudioPlayer();
    addTearDown(() async {
      guard.dispose();
      await env.repo.close();
      if (env.tempDir.existsSync()) env.tempDir.deleteSync(recursive: true);
    });

    final lesson =
        (await env.repo.loadCatalogSnapshot()).currentGradeLessons.single;
    final items = lesson.items.take(6).toList();
    // 6 câu trắc nghiệm đơn giản để đi nhanh tới màn hình tổng kết.
    final questions = [
      for (final item in items)
        QuizQuestion(
          item: item,
          type: QuestionType.listenAndChoose,
          choices: [
            QuizChoice(id: item.id, label: item.viMeaning),
            const QuizChoice(id: 'x1', label: 'đáp án khác 1'),
            const QuizChoice(id: 'x2', label: 'đáp án khác 2'),
            const QuizChoice(id: 'x3', label: 'đáp án khác 3'),
          ],
          correctChoiceIndex: 0,
        ),
    ];

    guard.nextRewardError = StateError('Kotlin busy');

    await tester.pumpWidget(
      MaterialApp(
        home: QuizSessionScreen(
          lesson: lesson,
          questions: questions,
          sessionId: 'widget_sess_retry',
          repository: env.repo,
          guard: guard,
          audioPlayer: audio,
          now: () => clock,
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (var i = 0; i < 6; i++) {
      clock = clock.add(const Duration(seconds: 2));
      final choice0 = find.byKey(const Key('quiz_choice_0'));
      await tester.ensureVisible(choice0);
      await tester.tap(choice0);
      await tester.pumpAndSettle();
      final nextBtn = find.byKey(const Key('quiz_next_button'));
      await tester.ensureVisible(nextBtn);
      await tester.tap(nextBtn);
      await tester.pumpAndSettle();
    }

    expect(guard.rewardCalls, isEmpty);
    expect(find.text('Chưa cộng được phút'), findsOneWidget);
    final retryBtn = find.byKey(const Key('summary_retry_credit_button'));
    expect(retryBtn, findsOneWidget);

    await tester.ensureVisible(retryBtn);
    await tester.tap(retryBtn);
    await tester.pumpAndSettle();

    expect(guard.rewardCalls, [900]);
    expect(find.text('+15 phút'), findsOneWidget);
  });

  testWidgets('chọn lớp, chọn bài và thoát giữa phiên không thưởng phút', (
    tester,
  ) async {
    var clock = DateTime(2027, 1, 1, 12, 0, 0);
    final env = await openTestRepo(
      tester: tester,
      packages: {'gs1': sampleGrade1UnitsJson()},
      now: () => clock,
    );
    final guard = FakeGuardBridge();
    final audio = FakeLessonAudioPlayer();
    addTearDown(() async {
      guard.dispose();
      await env.repo.close();
      if (env.tempDir.existsSync()) env.tempDir.deleteSync(recursive: true);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: QuizScreen(
          guard: guard,
          repository: env.repo,
          audioPlayer: audio,
          now: () => clock,
          random: Random(7),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Lớp 1'), findsOneWidget);
    final lesson =
        (await env.repo.loadCatalogSnapshot()).currentGradeLessons.single;
    final lessonCard = find.byKey(Key('lesson_card_${lesson.id}'));
    await tester.ensureVisible(lessonCard);
    await tester.tap(lessonCard);
    await tester.pumpAndSettle();

    expect(find.textContaining('Câu 1 /'), findsOneWidget);

    // Nhấn quay lại giữa phiên -> hiện hộp thoại xác nhận -> chọn Thoát -> không cộng phút.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Thoát giữa bài?'), findsOneWidget);
    await tester.tap(find.text('Thoát'));
    await tester.pumpAndSettle();

    expect(guard.rewardCalls, isEmpty);
    expect(find.text('Chọn lớp'), findsOneWidget);
  });

  testWidgets('đạt dưới 80% thì không cộng phút và hiển thị rõ lý do', (
    tester,
  ) async {
    var clock = DateTime(2027, 1, 1, 13, 0, 0);
    final env = await openTestRepo(
      tester: tester,
      packages: {'gs1': sampleGrade1UnitsJson()},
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
    final audio = FakeLessonAudioPlayer();
    addTearDown(() async {
      guard.dispose();
      await env.repo.close();
      if (env.tempDir.existsSync()) env.tempDir.deleteSync(recursive: true);
    });

    final lesson =
        (await env.repo.loadCatalogSnapshot()).currentGradeLessons.single;
    final items = lesson.items.take(6).toList();
    final questions = [
      for (final item in items)
        QuizQuestion(
          item: item,
          type: QuestionType.listenAndChoose,
          choices: [
            QuizChoice(id: item.id, label: item.viMeaning),
            const QuizChoice(id: 'x1', label: 'sai 1'),
            const QuizChoice(id: 'x2', label: 'sai 2'),
            const QuizChoice(id: 'x3', label: 'sai 3'),
          ],
          correctChoiceIndex: 0,
        ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: QuizSessionScreen(
          lesson: lesson,
          questions: questions,
          sessionId: 'widget_sess_fail',
          repository: env.repo,
          guard: guard,
          audioPlayer: audio,
          now: () => clock,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Đúng 4/6 câu (< 80%) -> không cộng phút.
    for (var i = 0; i < 6; i++) {
      clock = clock.add(const Duration(seconds: 2));
      final pickIndex = i < 4 ? 0 : 1;
      final choiceFinder = find.byKey(Key('quiz_choice_$pickIndex'));
      await tester.ensureVisible(choiceFinder);
      await tester.tap(choiceFinder);
      await tester.pumpAndSettle();
      final nextBtn = find.byKey(const Key('quiz_next_button'));
      await tester.ensureVisible(nextBtn);
      await tester.tap(nextBtn);
      await tester.pumpAndSettle();
    }

    expect(guard.rewardCalls, isEmpty);
    expect(find.text('+0 phút'), findsOneWidget);
    expect(find.textContaining('5/6'), findsOneWidget);
  });

  testWidgets(
    'lỗi tải dữ liệu trong _loadInitial hiện lỗi thật kèm nút Thử lại, không biến thành Chưa có gói bài học',
    (tester) async {
      final env = await openTestRepo(
        tester: tester,
        packages: {'gs1': sampleGrade1UnitsJson()},
      );
      final guard = FakeGuardBridge();
      final audio = FakeLessonAudioPlayer();
      addTearDown(() async {
        guard.dispose();
        await env.repo.close();
        if (env.tempDir.existsSync()) env.tempDir.deleteSync(recursive: true);
      });

      var attempts = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: QuizScreen(
            guard: guard,
            audioPlayer: audio,
            repositoryLoader: () async {
              attempts += 1;
              if (attempts == 1) {
                throw StateError('Loi o cung DB');
              }
              return env.repo;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Chưa có gói bài học'), findsNothing);
      expect(find.textContaining('Loi o cung DB'), findsOneWidget);
      expect(find.text('Thử lại'), findsOneWidget);

      await tester.tap(find.text('Thử lại'));
      await tester.pumpAndSettle();
      expect(find.text('Lớp 1'), findsOneWidget);
    },
  );

  testWidgets(
    'addRewardSeconds đã xong nhưng ghi DB sau cộng lỗi thì không hiện nút Thử cộng lại',
    (tester) async {
      var clock = DateTime(2027, 1, 1, 14, 0, 0);
      final env = (await tester.runAsync(() async {
        final tempDir = Directory.systemTemp.createTempSync(
          'beartime_post_db_',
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
        return (db: db, repo: repo, tempDir: tempDir);
      }))!;
      final guard = FakeGuardBridge(
        initialState: const GuardState(
          remainingSeconds: 0,
          earnedTodaySeconds: 0,
          usedTodaySeconds: 0,
          isForceLocked: false,
          lastResetDate: '2027-01-01',
        ),
      );
      final audio = FakeLessonAudioPlayer();
      addTearDown(() async {
        guard.dispose();
        await env.repo.close();
        if (env.tempDir.existsSync()) env.tempDir.deleteSync(recursive: true);
      });

      final lesson =
          (await env.repo.loadCatalogSnapshot()).currentGradeLessons.single;
      final items = lesson.items.take(6).toList();
      final questions = [
        for (final item in items)
          QuizQuestion(
            item: item,
            type: QuestionType.listenAndChoose,
            choices: [
              QuizChoice(id: item.id, label: item.viMeaning),
              const QuizChoice(id: 'x1', label: 'sai 1'),
              const QuizChoice(id: 'x2', label: 'sai 2'),
              const QuizChoice(id: 'x3', label: 'sai 3'),
            ],
            correctChoiceIndex: 0,
          ),
      ];

      await tester.runAsync(() async {
        await env.db.db.execute('''
          CREATE TRIGGER fail_post_credit_widget
          BEFORE UPDATE ON ${BearTimeDatabase.tableStudySessions}
          BEGIN
            SELECT RAISE(ABORT, 'ledger_write_failed');
          END;
        ''');
      });

      await tester.pumpWidget(
        MaterialApp(
          home: QuizSessionScreen(
            lesson: lesson,
            questions: questions,
            sessionId: 'widget_sess_post_db_fail',
            repository: env.repo,
            guard: guard,
            audioPlayer: audio,
            now: () => clock,
          ),
        ),
      );
      await tester.pumpAndSettle();

      for (var i = 0; i < 6; i++) {
        clock = clock.add(const Duration(seconds: 2));
        final choice0 = find.byKey(const Key('quiz_choice_0'));
        await tester.ensureVisible(choice0);
        await tester.tap(choice0);
        await tester.pumpAndSettle();
        final nextBtn = find.byKey(const Key('quiz_next_button'));
        await tester.ensureVisible(nextBtn);
        await tester.tap(nextBtn);
        await tester.pumpAndSettle();
      }

      expect(guard.rewardCalls, [900]);
      expect(
        find.byKey(const Key('summary_retry_credit_button')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'lỗi DB trong _settleReward không xoay mãi mà hiện lỗi thật và nút quay về',
    (tester) async {
      var clock = DateTime(2027, 1, 1, 15, 0, 0);
      final env = await openTestRepo(
        tester: tester,
        packages: {'gs1': sampleGrade1UnitsJson()},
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
      final audio = FakeLessonAudioPlayer();
      addTearDown(() async {
        guard.dispose();
        await env.repo.close();
        if (env.tempDir.existsSync()) env.tempDir.deleteSync(recursive: true);
      });

      final lesson =
          (await env.repo.loadCatalogSnapshot()).currentGradeLessons.single;
      final items = lesson.items.take(6).toList();
      final questions = [
        for (final item in items)
          QuizQuestion(
            item: item,
            type: QuestionType.listenAndChoose,
            choices: [
              QuizChoice(id: item.id, label: item.viMeaning),
              const QuizChoice(id: 'x1', label: 'sai 1'),
              const QuizChoice(id: 'x2', label: 'sai 2'),
              const QuizChoice(id: 'x3', label: 'sai 3'),
            ],
            correctChoiceIndex: 0,
          ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: QuizSessionScreen(
            lesson: lesson,
            questions: questions,
            sessionId: 'widget_sess_db_crash',
            repository: env.repo,
            guard: guard,
            audioPlayer: audio,
            now: () => clock,
          ),
        ),
      );
      await tester.pumpAndSettle();

      for (var i = 0; i < 5; i++) {
        clock = clock.add(const Duration(seconds: 2));
        final choice0 = find.byKey(const Key('quiz_choice_0'));
        await tester.ensureVisible(choice0);
        await tester.tap(choice0);
        await tester.pumpAndSettle();
        final nextBtn = find.byKey(const Key('quiz_next_button'));
        await tester.ensureVisible(nextBtn);
        await tester.tap(nextBtn);
        await tester.pumpAndSettle();
      }

      // Đóng DB trước khi kết thúc câu cuối để kích lỗi trong _settleReward.
      await tester.runAsync(() => env.repo.close());

      clock = clock.add(const Duration(seconds: 2));
      final choice0 = find.byKey(const Key('quiz_choice_0'));
      await tester.ensureVisible(choice0);
      await tester.tap(choice0);
      await tester.pumpAndSettle();
      final nextBtn = find.byKey(const Key('quiz_next_button'));
      await tester.ensureVisible(nextBtn);
      await tester.tap(nextBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byKey(const Key('summary_error_text')), findsOneWidget);
      expect(find.text('Chọn bài khác'), findsOneWidget);
    },
  );
}
