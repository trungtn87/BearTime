import 'learning_unit.dart';

/// Một "bài học" gồm 6–8 từ được chia/gộp ổn định từ các Unit cùng lớp.
class StudyLesson {
  const StudyLesson({
    required this.id,
    required this.grade,
    required this.indexInGrade,
    required this.title,
    required this.subtitle,
    required this.unitIds,
    required this.items,
    this.isWrongBookReview = false,
  });

  final String id;
  final int grade;
  final int indexInGrade;
  final String title;
  final String subtitle;
  final List<String> unitIds;
  final List<LearningItem> items;
  final bool isWrongBookReview;

  int get itemCount => items.length;
}

class _UnitBucket {
  _UnitBucket(this.units, this.items);

  final List<LearningUnit> units;
  final List<LearningItem> items;
}

/// Chia Unit lớn và gộp Unit quá nhỏ liền kề trong cùng một lớp thành các bài 6–8 từ.
///
/// Id bài (`g{grade}_{firstItemId}_{lastItemId}`) ổn định tuyệt đối giữa các lần nạp.
abstract final class LessonPlanner {
  static const int minLessonSize = 6;
  static const int maxLessonSize = 8;
  static const int targetLessonSize = 7;

  /// Kiểm tra một số lượng từ [count] có thể tách trọn vẹn thành các nhóm kích thước 6–8 hay không.
  static bool canPartitionIntoRange(int count) {
    if (count < minLessonSize) return false;
    final minGroups = (count + maxLessonSize - 1) ~/ maxLessonSize;
    final maxGroups = count ~/ minLessonSize;
    return minGroups <= maxGroups;
  }

  /// Tách [count] phần tử thành danh sách kích thước mỗi nhóm.
  ///
  /// Khi `canPartitionIntoRange(count)` đúng, mọi phần tử kết quả đều nằm trong `[6, 8]`.
  /// Với dữ liệu giả rất nhỏ (tổng < 6 hoặc 9, 10, 11, 17), chia cân bằng nhất có thể.
  static List<int> partitionSizes(int count) {
    if (count <= 0) return const [];
    if (count <= maxLessonSize) return [count];

    if (canPartitionIntoRange(count)) {
      final minGroups = (count + maxLessonSize - 1) ~/ maxLessonSize;
      final maxGroups = count ~/ minLessonSize;
      final groups = (count / targetLessonSize).round().clamp(
        minGroups,
        maxGroups,
      );
      return _distributeEvenly(count, groups);
    }

    // Chỉ rơi vào đây khi tổng cả lớp là 9, 10, 11 hoặc 17 (fixture test nhỏ).
    final groups = (count + maxLessonSize - 1) ~/ maxLessonSize;
    return _distributeEvenly(count, groups);
  }

  static List<int> _distributeEvenly(int total, int groups) {
    final base = total ~/ groups;
    final extra = total % groups;
    return [for (var i = 0; i < groups; i++) base + (i < extra ? 1 : 0)];
  }

  /// Sinh danh sách bài học 6–8 từ cho một lớp từ danh sách [units].
  static List<StudyLesson> buildLessonsForGrade(List<LearningUnit> units) {
    if (units.isEmpty) return const [];

    final sortedUnits = [
      for (final unit in units)
        if (unit.items.isNotEmpty)
          unit.copyWith(
            items: [...unit.items]..sort((a, b) => a.id.compareTo(b.id)),
          ),
    ]..sort(_compareUnits);

    if (sortedUnits.isEmpty) return const [];
    final grade = sortedUnits.first.grade;

    // Gom các Unit liền kề vào từng bucket sao cho mỗi bucket có tổng số từ
    // tách được trọn vẹn thành các nhóm 6–8 từ.
    final buckets = <_UnitBucket>[];
    var pendingUnits = <LearningUnit>[];
    var pendingItems = <LearningItem>[];

    for (final unit in sortedUnits) {
      pendingUnits.add(unit);
      pendingItems.addAll(unit.items);
      if (canPartitionIntoRange(pendingItems.length)) {
        buckets.add(_UnitBucket(pendingUnits, pendingItems));
        pendingUnits = <LearningUnit>[];
        pendingItems = <LearningItem>[];
      }
    }

    // Nếu cuối lớp vẫn còn cụm Unit lẻ chưa tách được vào [6..8], gộp ngược vào bucket trước đó.
    if (pendingItems.isNotEmpty) {
      if (buckets.isEmpty) {
        buckets.add(_UnitBucket(pendingUnits, pendingItems));
      } else {
        buckets.last.units.addAll(pendingUnits);
        buckets.last.items.addAll(pendingItems);
        while (buckets.length > 1 &&
            !canPartitionIntoRange(buckets.last.items.length)) {
          final tail = buckets.removeLast();
          buckets.last.units.addAll(tail.units);
          buckets.last.items.addAll(tail.items);
        }
      }
    }

    final lessons = <StudyLesson>[];
    var lessonNumber = 1;

    for (final bucket in buckets) {
      final sizes = partitionSizes(bucket.items.length);
      var cursor = 0;

      for (var partIndex = 0; partIndex < sizes.length; partIndex++) {
        final size = sizes[partIndex];
        final slice = bucket.items.sublist(cursor, cursor + size);
        cursor += size;

        final involvedUnitIds = <String>[];
        final involvedUnits = <LearningUnit>[];
        final unitById = {for (final u in bucket.units) u.id: u};
        for (final item in slice) {
          final uid = item.unitId ?? _findUnitIdForItem(bucket.units, item.id);
          if (uid != null && !involvedUnitIds.contains(uid)) {
            involvedUnitIds.add(uid);
            final matched = unitById[uid];
            if (matched != null) involvedUnits.add(matched);
          }
        }

        final lessonId = 'g${grade}_${slice.first.id}_${slice.last.id}';
        final title = _buildTitle(
          units: involvedUnits.isNotEmpty ? involvedUnits : bucket.units,
          partIndex: partIndex + 1,
          totalParts: bucket.units.length == 1 ? sizes.length : 1,
        );
        final subtitle = _buildSubtitle(
          units: involvedUnits.isNotEmpty ? involvedUnits : bucket.units,
          itemCount: slice.length,
        );

        lessons.add(
          StudyLesson(
            id: lessonId,
            grade: grade,
            indexInGrade: lessonNumber,
            title: title,
            subtitle: subtitle,
            unitIds: involvedUnitIds,
            items: List.unmodifiable(slice),
          ),
        );
        lessonNumber += 1;
      }
    }

    return lessons;
  }

  /// Chia toàn bộ danh sách Unit nhiều lớp thành `Map<grade, List<StudyLesson>>`.
  static Map<int, List<StudyLesson>> buildLessonsByGrade(
    List<LearningUnit> allUnits,
  ) {
    final grouped = <int, List<LearningUnit>>{};
    for (final unit in allUnits) {
      grouped.putIfAbsent(unit.grade, () => <LearningUnit>[]).add(unit);
    }
    final grades = grouped.keys.toList()..sort();
    return {
      for (final grade in grades) grade: buildLessonsForGrade(grouped[grade]!),
    };
  }

  static int _compareUnits(LearningUnit a, LearningUnit b) {
    final bookRankA = a.id.startsWith('gs') ? 0 : 1;
    final bookRankB = b.id.startsWith('gs') ? 0 : 1;
    if (bookRankA != bookRankB) return bookRankA.compareTo(bookRankB);
    if (a.unitNumber != b.unitNumber) {
      return a.unitNumber.compareTo(b.unitNumber);
    }
    return a.id.compareTo(b.id);
  }

  static String? _findUnitIdForItem(List<LearningUnit> units, String itemId) {
    for (final unit in units) {
      for (final item in unit.items) {
        if (item.id == itemId) return unit.id;
      }
    }
    return null;
  }

  static String _buildTitle({
    required List<LearningUnit> units,
    required int partIndex,
    required int totalParts,
  }) {
    if (units.length == 1) {
      final u = units.first;
      final base = 'Unit ${u.unitNumber}: ${u.title}';
      return totalParts > 1 ? '$base (Phần $partIndex/$totalParts)' : base;
    }
    final first = units.first;
    final last = units.last;
    if (units.length == 2) {
      return 'Unit ${first.unitNumber} & ${last.unitNumber}: '
          '${first.title} • ${last.title}';
    }
    return 'Gộp ${units.length} Unit (Unit ${first.unitNumber}–${last.unitNumber})';
  }

  static String _buildSubtitle({
    required List<LearningUnit> units,
    required int itemCount,
  }) {
    final books = <String>{for (final u in units) u.bookName}.toList();
    final bookLabel = books.length == 1 ? books.first : books.join(' + ');
    return '$itemCount từ • $bookLabel';
  }
}
