/// Trạng thái ôn tập SM-2 và sổ câu sai của một từ vựng.
class ReviewRecord {
  const ReviewRecord({
    required this.itemId,
    this.repetitions = 0,
    this.intervalDays = 0,
    this.easeFactor = defaultEaseFactor,
    this.dueAtMs = 0,
    this.lastReviewedAtMs,
    this.inWrongBook = false,
    this.wrongConsecutiveFirstTryCorrect = 0,
    this.totalWrongCount = 0,
    this.totalCorrectCount = 0,
  });

  factory ReviewRecord.fromDbMap(Map<String, Object?> map) => ReviewRecord(
    itemId: map['item_id']! as String,
    repetitions: (map['repetitions'] as int?) ?? 0,
    intervalDays: (map['interval_days'] as int?) ?? 0,
    easeFactor: (map['ease_factor'] as num?)?.toDouble() ?? defaultEaseFactor,
    dueAtMs: (map['due_at_ms'] as int?) ?? 0,
    lastReviewedAtMs: map['last_reviewed_at_ms'] as int?,
    inWrongBook: ((map['in_wrong_book'] as int?) ?? 0) != 0,
    wrongConsecutiveFirstTryCorrect:
        (map['wrong_consecutive_first_try_correct'] as int?) ?? 0,
    totalWrongCount: (map['total_wrong_count'] as int?) ?? 0,
    totalCorrectCount: (map['total_correct_count'] as int?) ?? 0,
  );

  static const double defaultEaseFactor = 2.5;
  static const double minEaseFactor = 1.3;
  static const int wrongBookGraduationStreak = 2;

  final String itemId;
  final int repetitions;
  final int intervalDays;
  final double easeFactor;
  final int dueAtMs;
  final int? lastReviewedAtMs;
  final bool inWrongBook;
  final int wrongConsecutiveFirstTryCorrect;
  final int totalWrongCount;
  final int totalCorrectCount;

  bool isDueAt(DateTime now) =>
      lastReviewedAtMs != null && dueAtMs <= now.millisecondsSinceEpoch;

  Map<String, Object?> toDbMap() => {
    'item_id': itemId,
    'repetitions': repetitions,
    'interval_days': intervalDays,
    'ease_factor': easeFactor,
    'due_at_ms': dueAtMs,
    'last_reviewed_at_ms': lastReviewedAtMs,
    'in_wrong_book': inWrongBook ? 1 : 0,
    'wrong_consecutive_first_try_correct': wrongConsecutiveFirstTryCorrect,
    'total_wrong_count': totalWrongCount,
    'total_correct_count': totalCorrectCount,
  };
}

/// Kết quả tính toán thuần của thuật toán SM-2 (SuperMemo-2 công khai).
class Sm2StepResult {
  const Sm2StepResult({
    required this.repetitions,
    required this.intervalDays,
    required this.easeFactor,
    required this.dueAt,
  });

  final int repetitions;
  final int intervalDays;
  final double easeFactor;
  final DateTime dueAt;
}

/// Triển khai thuần Dart của thuật toán ôn tập ngắt quãng SM-2 (P. Wozniak, 1987)
/// kết hợp luật Sổ câu sai của BearTime.
abstract final class Sm2Scheduler {
  /// Tính bước SM-2 tiếp theo với chất lượng trả lời [quality] trong đoạn `0..5`.
  ///
  /// - `quality < 3`: đặt lại `repetitions = 0`, `intervalDays = 1`.
  /// - `quality >= 3`:
  ///   - lần 1 (`repetitions == 0`): `1` ngày
  ///   - lần 2 (`repetitions == 1`): `6` ngày
  ///   - từ lần 3 trở đi: `round(intervalDays * easeFactor)` ngày
  /// - Hệ số dễ mới: `EF' = max(1.3, EF + (0.1 - (5 - q) * (0.08 + (5 - q) * 0.02)))`.
  static Sm2StepResult computeNext({
    required int repetitions,
    required int intervalDays,
    required double easeFactor,
    required int quality,
    required DateTime now,
  }) {
    final q = quality.clamp(0, 5);
    final diff = 5 - q;
    var nextEf = easeFactor + (0.1 - diff * (0.08 + diff * 0.02));
    if (nextEf < ReviewRecord.minEaseFactor) {
      nextEf = ReviewRecord.minEaseFactor;
    }

    late final int nextReps;
    late final int nextInterval;
    if (q < 3) {
      nextReps = 0;
      nextInterval = 1;
    } else {
      if (repetitions <= 0) {
        nextInterval = 1;
      } else if (repetitions == 1) {
        nextInterval = 6;
      } else {
        final scaled = (intervalDays * nextEf).round();
        nextInterval = scaled < 1 ? 1 : scaled;
      }
      nextReps = repetitions + 1;
    }

    return Sm2StepResult(
      repetitions: nextReps,
      intervalDays: nextInterval,
      easeFactor: nextEf,
      dueAt: now.add(Duration(days: nextInterval)),
    );
  }

  /// Cập nhật cả SM-2 và Sổ câu sai sau một phiên học.
  ///
  /// - Sai (hoặc bấm quá nhanh < 1,2 giây): vào sổ câu sai, reset chuỗi đúng về 0.
  /// - Đúng ngay lần đầu: nếu đang ở sổ câu sai thì tăng chuỗi đúng liên tiếp;
  ///   đủ 2 phiên liên tiếp đúng ngay lần đầu thì ra khỏi sổ câu sai.
  static ReviewRecord applySessionOutcome({
    required ReviewRecord current,
    required bool answeredFirstTryCorrect,
    required DateTime now,
    int? qualityOverride,
  }) {
    final quality = qualityOverride ?? (answeredFirstTryCorrect ? 4 : 1);
    final sm2 = computeNext(
      repetitions: current.repetitions,
      intervalDays: current.intervalDays,
      easeFactor: current.easeFactor,
      quality: quality,
      now: now,
    );

    late final bool nextInWrongBook;
    late final int nextStreak;
    if (!answeredFirstTryCorrect) {
      nextInWrongBook = true;
      nextStreak = 0;
    } else if (current.inWrongBook) {
      final incremented = current.wrongConsecutiveFirstTryCorrect + 1;
      if (incremented >= ReviewRecord.wrongBookGraduationStreak) {
        nextInWrongBook = false;
        nextStreak = 0;
      } else {
        nextInWrongBook = true;
        nextStreak = incremented;
      }
    } else {
      nextInWrongBook = false;
      nextStreak = 0;
    }

    return ReviewRecord(
      itemId: current.itemId,
      repetitions: sm2.repetitions,
      intervalDays: sm2.intervalDays,
      easeFactor: sm2.easeFactor,
      dueAtMs: sm2.dueAt.millisecondsSinceEpoch,
      lastReviewedAtMs: now.millisecondsSinceEpoch,
      inWrongBook: nextInWrongBook,
      wrongConsecutiveFirstTryCorrect: nextStreak,
      totalWrongCount:
          current.totalWrongCount + (answeredFirstTryCorrect ? 0 : 1),
      totalCorrectCount:
          current.totalCorrectCount + (answeredFirstTryCorrect ? 1 : 0),
    );
  }
}
