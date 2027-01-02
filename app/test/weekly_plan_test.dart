import 'dart:io';
import 'dart:math';

import 'package:beartime/core/content/lesson_package_importer.dart';
import 'package:beartime/core/content/lesson_planner.dart';
import 'package:beartime/core/content/learning_unit.dart';
import 'package:beartime/core/database/beartime_database.dart';
import 'package:beartime/core/guard/guard_state.dart';
import 'package:beartime/core/learning/learning_repository.dart';
import 'package:beartime/core/learning/quiz_models.dart';
import 'package:beartime/core/policy/reward_policy.dart';
import 'package:beartime/core/policy/week_policy.dart';
import 'package:beartime/features/quiz/quiz_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fake_guard_bridge.dart';
import 'test_learning_fixtures.dart';

/// Lớp 1 có [units] Unit, mỗi Unit 8 từ (tức mỗi Unit một bài). Từ chỉ gồm chữ `a`
/// nên không ra được dạng Ghép chữ: mọi câu đều là Nghe và chọn.
List<Map<String, Object?>> _unitsJson(int units) => [
  for (var u = 1; u <= units; u++)
    {
      'id': 'gs1_u0$u',
      'grade': 1,
      'book_name': 'Global Success 1',
      'unit_number': u,
      'title': 'Topic $u',
      'items': [
        for (var i = 1; i <= 8; i++)
          {
            'id': 'gs1_u0${u}_0$i',
            'item_type': 'vocab',
            'en_text': 'a' * ((u - 1) * 8 + i + 1),
            'vi_meaning': 'nghĩa $u$i',
            'audio_file': 'gs1_u0${u}_0$i.mp3',
          },
      ],
    },
];

class _Env {
  _Env(this.repo, this.db, this.dir);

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
  int _session = 0;

  Future<SessionSettlementResult> finish(
    StudyLesson lesson, {
    String day = '2027-01-04',
    int wrong = 0,
  }) {
    guard.emitState(
      GuardState(
        remainingSeconds: 0,
        earnedTodaySeconds: 0,
        usedTodaySeconds: 0,
        isForceLocked: false,
        lastResetDate: day,
      ),
    );
    return repo.settleCompletedSession(
      sessionId: 's${_session++}',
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
      startedAt: DateTime(2027, 1, 4, 9),
      guard: guard,
    );
  }

  /// Học hết các bài của [week] trong mỗi ngày của [days].
  Future<void> study(StudyWeek week, List<String> days) async {
    for (final day in days) {
      for (final lesson in week.lessons) {
        await finish(lesson, day: day);
      }
    }
  }

  Future<void> close() async {
    guard.dispose();
    await repo.close();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  }
}

const _fiveDays = [
  '2027-01-04',
  '2027-01-05',
  '2027-01-06',
  '2027-01-07',
  '2027-01-08',
];

/// Mỗi tuần 16 từ = 2 bài, đề kiểm tra 10 câu.
Future<_Env> _open({int units = 6}) async {
  final dir = Directory.systemTemp.createTempSync('beartime_week_');
  final db = await BearTimeDatabase.open(
    path: inMemoryDatabasePath,
    factory: databaseFactoryFfiNoIsolate,
  );
  DateTime now() => DateTime(2027, 1, 8, 9);
  final repo = LearningRepository(
    database: db,
    importer: LessonPackageImporter(
      database: db,
      assetSource: InMemoryLessonAssetSource({
        'gs1': buildFakeLessonZip(_unitsJson(units)),
      }),
      storageRoot: Directory('${dir.path}/lessons'),
      now: now,
    ),
    weekPolicy: const WeekPolicy(
      dailyTargetSeconds: 16 * RewardPolicy.defaultSecondsPerCorrect,
      testQuestionCount: 10,
    ),
    now: now,
  );
  await repo.initialize();
  return _Env(repo, db, dir);
}

void main() {
  sqfliteFfiInit();

  group('Chia tuần', () {
    test('mặc định mỗi tuần khoảng 90 từ để kiếm được 3 tiếng mỗi ngày', () {
      expect(
        const WeekPolicy().wordsPerWeek(RewardPolicy.defaultSecondsPerCorrect),
        90,
      );
    });

    test(
      'mỗi bài thuộc đúng một tuần, đúng thứ tự, các tuần gần bằng nhau',
      () {
        // Số từ từng lớp của gói bài học thật.
        for (final (total, weekCount) in [
          (178, 2),
          (206, 2),
          (234, 3),
          (298, 3),
          (353, 4),
        ]) {
          final lessons = LessonPlanner.buildLessonsForGrade([
            LearningUnit(
              id: 'gs1_u01',
              grade: 1,
              bookName: 'b',
              unitNumber: 1,
              title: 't',
              items: [
                // Id đệm 3 chữ số để thứ tự sắp xếp không đổi khi quá 99 từ.
                for (var i = 0; i < total; i++)
                  LearningItem(
                    id: 'gs1_u01_${i.toString().padLeft(3, '0')}',
                    itemType: 'vocab',
                    enText: 'w$i',
                    viMeaning: 'n$i',
                    audioFile: '$i.mp3',
                  ),
              ],
            ),
          ]);
          final weeks = LessonPlanner.buildWeeks(lessons, wordsPerWeek: 90);
          expect(weeks.length, weekCount);
          expect([for (final w in weeks) ...w.lessons], lessons);
          for (final week in weeks) {
            expect(week.wordCount, inInclusiveRange(70, 110));
          }
        }
      },
    );

    test('lớp chỉ có một bài vẫn thành một tuần', () {
      final lessons = LessonPlanner.buildLessonsForGrade([
        LearningUnit(
          id: 'gs1_u01',
          grade: 1,
          bookName: 'b',
          unitNumber: 1,
          title: 't',
          items: makeItems(unitId: 'gs1_u01', grade: 1, count: 6),
        ),
      ]);
      expect(
        LessonPlanner.buildWeeks(lessons, wordsPerWeek: 90).single.lessons,
        lessons,
      );
    });
  });

  group('Mở khóa theo bài kiểm tra', () {
    test('kiểm tra chỉ mở khi học hết bài và đủ 5 ngày khác nhau', () async {
      final env = await _open();
      addTearDown(env.close);
      var weeks = await env.repo.getWeekProgress(1);
      expect(weeks.length, 3);
      expect(weeks.map((w) => w.unlocked), [true, false, false]);

      final week = weeks.first.week;
      // Đủ 5 ngày nhưng mới học một bài.
      for (final day in _fiveDays) {
        await env.finish(week.lessons.first, day: day);
      }
      weeks = await env.repo.getWeekProgress(1);
      expect(weeks.first.studyDays, 5);
      expect(weeks.first.testOpen, isFalse);
      expect(await env.repo.buildWeeklyTest(weeks.first), isNull);

      await env.finish(week.lessons.last, day: _fiveDays.last);
      weeks = await env.repo.getWeekProgress(1);
      expect(weeks.first.testOpen, isTrue);
      expect(weeks[1].unlocked, isFalse, reason: 'chưa thi thì chưa mở');
    });

    test('học hết bài trong một ngày thì kiểm tra chưa mở', () async {
      final env = await _open();
      addTearDown(env.close);
      final week = (await env.repo.getWeekProgress(1)).first.week;
      await env.study(week, [_fiveDays.first]);
      final progress = (await env.repo.getWeekProgress(1)).first;
      expect(progress.allLessonsStudied, isTrue);
      expect(progress.testOpen, isFalse);
    });

    test(
      'dưới 80% không mở tuần sau nhưng vẫn được phút; đủ 80% thì mở',
      () async {
        final env = await _open();
        addTearDown(env.close);
        await env.study(
          (await env.repo.getWeekProgress(1)).first.week,
          _fiveDays,
        );
        var weeks = await env.repo.getWeekProgress(1);
        final test = (await env.repo.buildWeeklyTest(weeks.first))!;
        expect(test.items.length, 10);

        final failed = await env.finish(test, wrong: 3);
        expect(failed.creditedSeconds, 7 * 120);
        weeks = await env.repo.getWeekProgress(1);
        expect(weeks.map((w) => w.unlocked), [true, false, false]);

        await env.finish(test, wrong: 2);
        weeks = await env.repo.getWeekProgress(1);
        expect(weeks.map((w) => w.passed), [true, false, false]);
        expect(weeks.map((w) => w.unlocked), [true, true, false]);
        expect(weeks.first.bestPassedScore, (correct: 8, total: 10));
      },
    );

    test('tiến độ cũ: bài đã học ở tuần khóa vẫn học lại được', () async {
      final env = await _open();
      addTearDown(env.close);
      final later = (await env.repo.getWeekProgress(1))[2].week.lessons.first;
      await env.finish(later);
      final progress = (await env.repo.getWeekProgress(1))[2];
      expect(progress.unlocked, isFalse);
      expect(progress.isLessonOpen(later), isTrue);
      expect(progress.isLessonOpen(progress.week.lessons.last), isFalse);
    });

    test(
      'tắt một Unit làm đổi cách chia tuần thì tuần đã qua vẫn qua',
      () async {
        final env = await _open();
        addTearDown(env.close);
        await env.study(
          (await env.repo.getWeekProgress(1)).first.week,
          _fiveDays,
        );
        await env.finish(
          (await env.repo.buildWeeklyTest(
            (await env.repo.getWeekProgress(1)).first,
          ))!,
        );
        await env.repo.setDisabledUnitIds({'gs1_u05', 'gs1_u06'});
        expect((await env.repo.getWeekProgress(1)).first.passed, isTrue);
        await env.repo.setDisabledUnitIds({});
        final weeks = await env.repo.getWeekProgress(1);
        expect(weeks.map((w) => w.passed), [true, false, false]);
        expect(weeks[1].unlocked, isTrue);
      },
    );
  });

  group('Từ hay sai', () {
    test(
      'đề kiểm tra không trùng từ, chỉ trong tuần, có đủ từ hay sai',
      () async {
        final env = await _open();
        addTearDown(env.close);
        final week = (await env.repo.getWeekProgress(1)).first.week;
        await env.study(week, _fiveDays);
        await env.finish(week.lessons.first, wrong: 3);
        final progress = (await env.repo.getWeekProgress(1)).first;
        final weekIds = {
          for (final l in week.lessons)
            for (final i in l.items) i.id,
        };
        for (var seed = 0; seed < 20; seed++) {
          final test = (await env.repo.buildWeeklyTest(
            progress,
            random: Random(seed),
          ))!;
          final ids = test.items.map((i) => i.id).toSet();
          expect(ids.length, 10);
          expect(weekIds.containsAll(ids), isTrue);
          expect(
            ids,
            containsAll(week.lessons.first.items.take(3).map((i) => i.id)),
          );
        }
      },
    );

    test('từ sai nhiều lần đã ra khỏi sổ vẫn quay lại khi đến hạn', () async {
      final env = await _open();
      addTearDown(env.close);
      Future<void> put(String id, int wrongCount, DateTime due) =>
          env.db.db.insert(BearTimeDatabase.tableReviewState, {
            'item_id': id,
            'total_wrong_count': wrongCount,
            'due_at_ms': due.millisecondsSinceEpoch,
            'last_reviewed_at_ms': 1,
          });
      await put('gs1_u01_01', 3, DateTime(2027, 1, 7)); // hay sai, đến hạn
      await put('gs1_u01_02', 3, DateTime(2027, 2, 7)); // hay sai, chưa hạn
      await put('gs1_u01_03', 1, DateTime(2027, 1, 7)); // mới sai một lần
      final words = await env.repo.getTroubleWords(1);
      expect(words.single.item.id, 'gs1_u01_01');
      expect(words.single.wrongCount, 3);

      // Từ bù cho đủ bài không được lấy từ tuần còn khóa.
      final review = (await env.repo.buildWrongBookLesson(1))!;
      expect(
        review.items.every(
          (i) => i.unitId == 'gs1_u01' || i.unitId == 'gs1_u02',
        ),
        isTrue,
      );
    });
  });

  testWidgets('bé làm bài kiểm tra: chưa qua, làm lại, mở khóa tuần sau', (
    tester,
  ) async {
    final env = (await tester.runAsync(_open))!;
    addTearDown(env.close);
    await tester.runAsync(() async {
      await env.study(
        (await env.repo.getWeekProgress(1)).first.week,
        _fiveDays,
      );
    });

    var clock = DateTime(2027, 1, 8, 9);
    final audio = FakeLessonAudioPlayer();
    await tester.pumpWidget(
      MaterialApp(
        home: QuizScreen(
          guard: env.guard,
          repository: env.repo,
          audioPlayer: audio,
          now: () => clock,
          random: Random(3),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    // Tuần còn khóa không bấm vào được.
    await tap(find.byKey(const Key('week_header_2')));
    expect(find.textContaining('Unit 3: Topic 3'), findsNothing);

    final audioCalls = audio.playCalls;
    final meaningOf = {
      for (final item in env.repo.allItems) item.enText: item.viMeaning,
    };
    Future<void> answerAll({required int wrong}) async {
      for (var i = 0; i < 10; i++) {
        clock = clock.add(const Duration(seconds: 3));
        final right = find.text(meaningOf[audioCalls.last.text]!);
        final choice =
            [for (var c = 0; c < 4; c++) find.byKey(Key('quiz_choice_$c'))]
                .firstWhere((c) {
                  final isRight = find
                      .descendant(of: c, matching: right)
                      .evaluate()
                      .isNotEmpty;
                  return isRight == (i >= wrong);
                });
        await tap(choice);
        await tap(find.byKey(const Key('quiz_next_button')));
      }
    }

    await tap(find.byKey(const Key('week_test_button_1')));
    await answerAll(wrong: 3);
    expect(find.text('Chưa qua, cố thêm nhé!'), findsOneWidget);
    expect(find.text('+14 phút'), findsOneWidget);

    await tap(find.byKey(const Key('summary_retry_test_button')));
    await answerAll(wrong: 0);
    expect(find.text('Mở khóa Tuần 2!'), findsOneWidget);

    await tap(find.byKey(const Key('summary_next_week_button')));
    expect(find.textContaining('đúng 10/10 câu'), findsOneWidget);
    expect(find.textContaining('Unit 3: Topic 3'), findsOneWidget);
    expect(
      find.text('Qua kiểm tra Tuần 2 để mở'),
      findsOneWidget,
      reason: 'Tuần 3 vẫn khóa',
    );
  });
}
