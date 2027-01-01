/// Lý do phía sau số phút thưởng của một phiên học.
enum RewardReason {
  perCorrectAnswer,
  noCorrectAnswer,
  reducedByRepeat,
  repeatLimitReached,
}

/// Kết quả tính toán thưởng thuần Dart cho một phiên học đã hoàn thành.
class RewardDecision {
  const RewardDecision({
    required this.passed,
    required this.totalQuestions,
    required this.firstTryCorrect,
    required this.secondsPerCorrect,
    required this.awardedSeconds,
    required this.reason,
  });

  /// Đúng từ 80%: chỉ để xếp loại (sao, báo cáo), không ảnh hưởng số phút.
  final bool passed;
  final int totalQuestions;
  final int firstTryCorrect;
  final int secondsPerCorrect;
  final int awardedSeconds;
  final RewardReason reason;

  /// Giải thích thân thiện bằng tiếng Việt cho màn hình tổng kết cuối phiên.
  String explanationVi() {
    final awardedText = RewardPolicy.formatDurationVi(awardedSeconds);
    final perCorrectText = RewardPolicy.formatDurationVi(secondsPerCorrect);

    switch (reason) {
      case RewardReason.perCorrectAnswer:
        return 'Giỏi lắm! Đúng $firstTryCorrect câu, mỗi câu được $perCorrectText.';
      case RewardReason.noCorrectAnswer:
        return 'Chưa có câu nào đúng ngay lần đầu. '
            'Mỗi câu đúng được $perCorrectText, bé thử lại nhé!';
      case RewardReason.reducedByRepeat:
        return 'Học lại cùng bài lần thứ 2 trong ngày nên được 30% ($awardedText).';
      case RewardReason.repeatLimitReached:
        return 'Bé đã học bài này từ 3 lần trở lên trong hôm nay '
            '(từ lần thứ 3 được 0 phút). Hãy chọn bài khác nhé!';
    }
  }
}

/// Luật thưởng phút và chống lách luật (hàm thuần Dart).
///
/// Mỗi câu đúng ngay lần đầu được [secondsPerCorrect] giây, không có ngưỡng đạt
/// và không giới hạn số phút kiếm được mỗi ngày.
class RewardPolicy {
  const RewardPolicy({
    this.passAccuracy = 0.8,
    this.secondsPerCorrect = defaultSecondsPerCorrect,
    this.minAnswerTime = const Duration(milliseconds: 1200),
    this.repeatMultipliers = const [1.0, 0.3, 0.0],
  });

  /// Đổi số phút cho mỗi câu đúng ở đây.
  static const int defaultSecondsPerCorrect = 2 * 60;
  static const int resetHourLocal = 5;

  final double passAccuracy;
  final int secondsPerCorrect;
  final Duration minAnswerTime;

  /// Hệ số thưởng khi học cùng một bài lần 1, 2, 3 trong ngày.
  final List<double> repeatMultipliers;

  /// Ngày logic của BearTime, đổi lúc 05:00 sáng giờ máy — khớp với `GuardClockPolicy.kt`.
  static String guardDayFor(DateTime localTime) {
    final effective = localTime.hour < resetHourLocal
        ? DateTime(localTime.year, localTime.month, localTime.day - 1)
        : DateTime(localTime.year, localTime.month, localTime.day);
    final year = effective.year.toString().padLeft(4, '0');
    final month = effective.month.toString().padLeft(2, '0');
    final day = effective.day.toString().padLeft(2, '0');
    return '$year-$month-$day';
  }

  /// Số câu đúng ngay lần đầu tối thiểu để đạt (6 -> 5, 7 -> 6, 8 -> 7).
  int requiredCorrectFor(int totalQuestions) {
    if (totalQuestions <= 0) return 0;
    return (totalQuestions * passAccuracy - 1e-9).ceil();
  }

  /// Sao của một phiên đã làm xong: đúng hết 3, đạt yêu cầu 2, chưa đạt 1.
  /// Sao chỉ để bé xem tiến bộ, không ảnh hưởng số phút thưởng.
  int starsFor({required int firstTryCorrect, required int totalQuestions}) {
    if (totalQuestions <= 0) return 0;
    if (firstTryCorrect >= totalQuestions) return 3;
    return isPassing(
          firstTryCorrect: firstTryCorrect,
          totalQuestions: totalQuestions,
        )
        ? 2
        : 1;
  }

  /// Kiểm tra phiên học có đạt ngưỡng >= 80% đúng ngay lần đầu hay không.
  bool isPassing({required int firstTryCorrect, required int totalQuestions}) {
    if (totalQuestions <= 0) return false;
    return firstTryCorrect >= requiredCorrectFor(totalQuestions);
  }

  /// Trả lời dưới 1,2 giây (nghiêm ngặt `< 1200ms`) bị tính là bấm bừa / sai.
  bool isTooFast(Duration elapsed) => elapsed < minAnswerTime;

  /// Hệ số thưởng theo số lần ĐÃ HỌC XONG trước đó của cùng bài trong cùng ngày logic.
  ///
  /// Lần học có ít nhất một câu đúng là được tính, kể cả khi điểm thấp:
  /// `0` lần trước -> 100%, `1` -> 30%, từ `2` -> 0%.
  double multiplierForPriorCompletions(int priorCompletionsToday) {
    if (repeatMultipliers.isEmpty) return 0.0;
    if (priorCompletionsToday < 0) return repeatMultipliers.first;
    if (priorCompletionsToday >= repeatMultipliers.length) {
      return repeatMultipliers.last;
    }
    return repeatMultipliers[priorCompletionsToday];
  }

  /// Số giây được cộng khi đúng [correct] câu.
  int rewardSecondsFor({
    required int correct,
    required int priorCompletionsToday,
  }) =>
      (correct *
              secondsPerCorrect *
              multiplierForPriorCompletions(priorCompletionsToday))
          .round();

  /// Đánh giá số giây thưởng thực tế cần cộng qua `addRewardSeconds`.
  RewardDecision evaluate({
    required int totalQuestions,
    required int firstTryCorrect,
    required int priorCompletionsToday,
  }) {
    final safeTotal = totalQuestions < 0 ? 0 : totalQuestions;
    final safeCorrect = firstTryCorrect.clamp(0, safeTotal);
    final multiplier = multiplierForPriorCompletions(priorCompletionsToday);

    final RewardReason reason;
    if (safeCorrect == 0) {
      reason = RewardReason.noCorrectAnswer;
    } else if (multiplier <= 0) {
      reason = RewardReason.repeatLimitReached;
    } else if (multiplier < 1) {
      reason = RewardReason.reducedByRepeat;
    } else {
      reason = RewardReason.perCorrectAnswer;
    }

    return RewardDecision(
      passed: isPassing(
        firstTryCorrect: safeCorrect,
        totalQuestions: safeTotal,
      ),
      totalQuestions: safeTotal,
      firstTryCorrect: safeCorrect,
      secondsPerCorrect: secondsPerCorrect,
      awardedSeconds: rewardSecondsFor(
        correct: safeCorrect,
        priorCompletionsToday: priorCompletionsToday,
      ),
      reason: reason,
    );
  }

  /// Định dạng số giây thưởng dễ đọc cho trẻ: `900 -> 15 phút`, `270 -> 4,5 phút`.
  static String formatDurationVi(int seconds) {
    if (seconds <= 0) return '0 phút';
    final minutes = seconds ~/ 60;
    final rem = seconds % 60;
    if (rem == 0) return '$minutes phút';
    if (rem == 30) return '$minutes,5 phút';
    if (minutes == 0) return '$rem giây';
    return '$minutes phút $rem giây';
  }
}
