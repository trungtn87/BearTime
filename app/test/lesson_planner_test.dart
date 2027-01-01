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

  test('lớp có dưới 6 từ trả về rỗng và bị ẩn khỏi buildLessonsByGrade', () {
    for (var count = 1; count <= 5; count++) {
      final lessons = LessonPlanner.buildLessonsForGrade([
        _unit('gs1_u01', 1, 1, count),
      ]);
      expect(lessons, isEmpty, reason: 'count=$count phải trả rỗng');
    }

    final byGrade = LessonPlanner.buildLessonsByGrade([
      _unit('gs1_u01', 1, 1, 5),
      _unit('gs2_u01', 2, 1, 6),
    ]);
    expect(byGrade.keys.toList(), [2]);
    expect(byGrade[2]!.single.itemCount, 6);
  });

  test('tổng 9, 10, 11 và 17 từ: bài cuối mượn từ bài trước để mọi bài đều có 6–8 từ khác nhau', () {
    for (final total in [9, 10, 11, 17]) {
      final unit = _unit('gs3_u01', 3, 1, total);
      final lessons = LessonPlanner.buildLessonsForGrade([unit]);
      expect(lessons, isNotEmpty, reason: 'total=$total');

      final coveredIds = <String>{};
      for (final lesson in lessons) {
        expect(
          lesson.itemCount,
          inInclusiveRange(6, 8),
          reason: 'total=$total, lesson=${lesson.id}',
        );
        final uniqueIds = lesson.items.map((i) => i.id).toSet();
        expect(
          uniqueIds.length,
          lesson.itemCount,
          reason: 'mọi từ trong một bài phải khác nhau (total=$total)',
        );
        coveredIds.addAll(uniqueIds);
      }

      expect(
        coveredIds,
        unit.items.map((i) => i.id).toSet(),
        reason: 'mọi từ của lớp phải xuất hiện ít nhất một lần (total=$total)',
      );
      expect(
        lessons.map((l) => l.id).toSet().length,
        lessons.length,
        reason: 'id bài phải không trùng nhau (total=$total)',
      );
    }
  });

  test('giữ nguyên id bài đối với các trường hợp đã chia gọn vào 6–8 từ', () {
    final unit15 = _unit('gs1_u01', 1, 1, 15);
    final lessons15 = LessonPlanner.buildLessonsForGrade([unit15]);
    expect(lessons15.map((l) => l.id).toList(), [
      'g1_gs1_u01_01_gs1_u01_08',
      'g1_gs1_u01_09_gs1_u01_15',
    ]);
  });
}
