import 'package:beartime/core/content/learning_unit.dart';
import 'package:beartime/core/content/lesson_planner.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_learning_fixtures.dart';

LearningUnit _unit(
  String id,
  int grade,
  int number,
  int count, {
  String book = 'Global Success',
}) => LearningUnit(
  id: id,
  grade: grade,
  bookName: '$book $grade',
  unitNumber: number,
  title: 'Unit $number',
  items: makeItems(unitId: id, grade: grade, count: count),
);

void main() {
  test('chia Unit lớn thành các bài đều nằm trong khoảng 6–8 từ', () {
    final unit15 = _unit('gs1_u01', 1, 1, 15);
    final lessons15 = LessonPlanner.buildLessonsForGrade([unit15]);
    expect(lessons15.map((l) => l.itemCount).toList(), [8, 7]);
    expect(
      lessons15.every((l) => l.itemCount >= 6 && l.itemCount <= 8),
      isTrue,
    );

    final unit21 = _unit('gs2_u01', 2, 1, 21);
    final lessons21 = LessonPlanner.buildLessonsForGrade([unit21]);
    expect(lessons21.map((l) => l.itemCount).toList(), [7, 7, 7]);
  });

  test('gộp Unit 1 từ và Unit quá nhỏ với Unit liền kề cùng lớp', () {
    final units = [
      _unit('gs3_u01', 3, 1, 1),
      _unit('gs3_u02', 3, 2, 2),
      _unit('gs3_u03', 3, 3, 3),
      _unit('gs3_u04', 3, 4, 10),
      _unit('ss3_u01', 3, 1, 2, book: 'i-Learn Smart Start'),
      _unit('ss3_u02', 3, 2, 1, book: 'i-Learn Smart Start'),
    ];
    final lessons = LessonPlanner.buildLessonsForGrade(units);
    final totalItems = lessons.fold<int>(0, (sum, l) => sum + l.itemCount);
    expect(totalItems, 19);
    for (final lesson in lessons) {
      expect(lesson.itemCount, inInclusiveRange(6, 8));
      expect(lesson.grade, 3);
    }
  });

  test('không gộp nhầm từ giữa hai lớp khác nhau', () {
    final allUnits = [
      _unit('gs1_u01', 1, 1, 7),
      _unit('ss1_u01', 1, 1, 1, book: 'i-Learn Smart Start'),
      _unit('gs2_u01', 2, 1, 6),
      _unit('ss2_u01', 2, 1, 2, book: 'i-Learn Smart Start'),
    ];
    final byGrade = LessonPlanner.buildLessonsByGrade(allUnits);
    expect(byGrade.keys.toList(), [1, 2]);
    expect(byGrade[1]!.single.itemCount, 8);
    expect(byGrade[1]!.single.items.every((i) => i.grade == 1), isTrue);
    expect(byGrade[2]!.single.itemCount, 8);
    expect(byGrade[2]!.single.items.every((i) => i.grade == 2), isTrue);
  });

  test(
    'id bài học ổn định tuyệt đối giữa các lần nạp và khi đảo thứ tự đầu vào',
    () {
      final units = [
        _unit('gs4_u01', 4, 1, 12),
        _unit('gs4_u02', 4, 2, 4),
        _unit('gs4_u03', 4, 3, 3),
        _unit('ss4_u01', 4, 1, 1, book: 'i-Learn Smart Start'),
      ];

      final firstRun = LessonPlanner.buildLessonsForGrade(units);
      final reversedInput = [
        for (final u in units.reversed)
          u.copyWith(items: u.items.reversed.toList()),
      ];
      final secondRun = LessonPlanner.buildLessonsForGrade(reversedInput);

      expect(
        secondRun.map((l) => l.id).toList(),
        firstRun.map((l) => l.id).toList(),
      );
      expect(firstRun.map((l) => l.id).toSet().length, firstRun.length);
    },
  );
}
