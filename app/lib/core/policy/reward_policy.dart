/// Lý do số phút thưởng nhận được bằng 0 hoặc ít hơn mức đầy đủ 15 phút.
enum RewardReason {
  fullReward,
  notEnoughCorrect,
  repeatLimitReached,
  dailyCapReached,
  reducedByRepeat,
  reducedByDailyCap,
  reducedByRepeatAndCap,
}

/// Kết quả tính toán thưởng thuần Dart cho một phiên học đã hoàn thành.
class RewardDecision {
  const RewardDecision({
    required this.passed,
    required this.totalQuestions,
    required this.firstTryCorrect,
    required this.requiredCorrect,
    required this.priorPassesToday,
    required this.repeatMultiplier,
    required this.secondsBeforeCap,
    required this.remainingDailyCapSeconds,
    required this.awardedSeconds,
    required this.reason,
  });

  final bool passed;
  final int totalQuestions;
  final int firstTryCorrect;
  final int requiredCorrect;
  final int priorPassesToday;
  final double repeatMultiplier;
  final int secondsBeforeCap;
  final int remainingDailyCapSeconds;
  final int awardedSeconds;
  final RewardReason reason;

  bool get isReducedOrZero =>
      awardedSeconds < RewardPolicy.defaultRewardSeconds;

  /// Giải thích thân thiện bằng tiếng Việt cho màn hình tổng kết cuối phiên.
  String explanationVi({
    int fullRewardSeconds = RewardPolicy.defaultRewardSeconds,
    int dailyCapSeconds = RewardPolicy.defaultDailyCapSeconds,
  }) {
    final capMinutes = dailyCapSeconds ~/ 60;
    final awardedText = RewardPolicy.formatDurationVi(awardedSeconds);
    final fullText = RewardPolicy.formatDurationVi(fullRewardSeconds);

    switch (reason) {
      case RewardReason.fullReward:
        return 'Tuyệt vời! Bé đạt yêu cầu và được cộng đủ $awardedText.';
      case RewardReason.notEnoughCorrect:
        return 'Cần đúng ngay lần đầu ít nhất $requiredCorrect/$totalQuestions câu '
            '(từ 80%) để nhận $fullText.';
      case RewardReason.repeatLimitReached:
        return 'Bé đã hoàn thành bài này từ 3 lần trở lên trong hôm nay '
            '(từ lần thứ 3 được 0 phút). Hãy chọn bài khác nhé!';
      case RewardReason.dailyCapReached:
        return 'Hôm nay bé đã kiếm đủ trần $capMinutes phút rồi. '
            'Ngày mới sẽ mở lại lúc 05:00 sáng mai nhé!';
      case RewardReason.reducedByRepeat:
        return 'Học lại cùng bài lần thứ 2 trong ngày nên được 30% ($awardedText).';
      case RewardReason.reducedByDailyCap:
        return 'Gần chạm trần $capMinutes phút hôm nay nên chỉ cộng phần còn lại ($awardedText).';
      case RewardReason.reducedByRepeatAndCap:
        return 'Học lại bài lần 2 (30%) và chạm trần $capMinutes phút hôm nay '
            'nên được cộng phần còn lại ($awardedText).';
    }
  }
}

/// Các ngưỡng thưởng và chống lách luật (hàm thuần Dart, khớp với `GuardClockPolicy.kt`).
class RewardPolicy {
  const RewardPolicy({
    this.passAccuracy = 0.8,
    this.rewardSeconds = defaultRewardSeconds,
    this.dailyCapSeconds = defaultDailyCapSeconds,
    this.minAnswerTime = const Duration(milliseconds: 1200),
    this.repeatMultipliers = const [1.0, 0.3, 0.0],
  });

  static const int defaultRewardSeconds = 15 * 60;
  static const int defaultDailyCapSeconds = 60 * 60;
  static const int resetHourLocal = 5;

  final double passAccuracy;
  final int rewardSeconds;
  final int dailyCapSeconds;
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

  /// Hệ số thưởng theo số lần ĐÃ ĐẠT trước đó của cùng bài học trong cùng ngày logic.
  ///
  /// - `0` (lần đạt thứ 1): `1.0` (100%)
  /// - `1` (lần đạt thứ 2): `0.3` (30%)
  /// - `>= 2` (từ lần đạt thứ 3): `0.0` (0%)
  double multiplierForPriorPasses(int priorPassesToday) {
    if (repeatMultipliers.isEmpty) return 0.0;
    if (priorPassesToday < 0) return repeatMultipliers.first;
    if (priorPassesToday >= repeatMultipliers.length) {
      return repeatMultipliers.last;
    }
    return repeatMultipliers[priorPassesToday];
  }

  /// Đánh giá số giây thưởng thực tế cần cộng qua `addRewardSeconds`.
  ///
  /// [earnedTodaySeconds] PHẢI lấy từ `GuardState` do Kotlin trả về.
  RewardDecision evaluate({
    required int totalQuestions,
    required int firstTryCorrect,
    required int priorPassesToday,
    required int earnedTodaySeconds,
  }) {
    final safeTotal = totalQuestions < 0 ? 0 : totalQuestions;
    final safeCorrect = firstTryCorrect.clamp(0, safeTotal);
    final requiredCorrect = requiredCorrectFor(safeTotal);
    final safeEarned = earnedTodaySeconds < 0 ? 0 : earnedTodaySeconds;
    final remainingCap = (dailyCapSeconds - safeEarned).clamp(
      0,
      dailyCapSeconds,
    );

    final passed = isPassing(
      firstTryCorrect: safeCorrect,
      totalQuestions: safeTotal,
    );
    if (!passed) {
      return RewardDecision(
        passed: false,
        totalQuestions: safeTotal,
        firstTryCorrect: safeCorrect,
        requiredCorrect: requiredCorrect,
        priorPassesToday: priorPassesToday,
        repeatMultiplier: 0.0,
        secondsBeforeCap: 0,
        remainingDailyCapSeconds: remainingCap,
        awardedSeconds: 0,
        reason: RewardReason.notEnoughCorrect,
      );
    }

    final multiplier = multiplierForPriorPasses(priorPassesToday);
    final secondsBeforeCap = (rewardSeconds * multiplier).round();

    if (secondsBeforeCap <= 0) {
      return RewardDecision(
        passed: true,
        totalQuestions: safeTotal,
        firstTryCorrect: safeCorrect,
        requiredCorrect: requiredCorrect,
        priorPassesToday: priorPassesToday,
        repeatMultiplier: multiplier,
        secondsBeforeCap: 0,
        remainingDailyCapSeconds: remainingCap,
        awardedSeconds: 0,
        reason: RewardReason.repeatLimitReached,
      );
    }

    if (remainingCap <= 0) {
      return RewardDecision(
        passed: true,
        totalQuestions: safeTotal,
        firstTryCorrect: safeCorrect,
        requiredCorrect: requiredCorrect,
        priorPassesToday: priorPassesToday,
        repeatMultiplier: multiplier,
        secondsBeforeCap: secondsBeforeCap,
        remainingDailyCapSeconds: 0,
        awardedSeconds: 0,
        reason: RewardReason.dailyCapReached,
      );
    }

    final awarded = secondsBeforeCap < remainingCap
        ? secondsBeforeCap
        : remainingCap;
    final hitRepeatReduction = multiplier < 1.0;
    final hitCapReduction = awarded < secondsBeforeCap;

    late final RewardReason reason;
    if (hitRepeatReduction && hitCapReduction) {
      reason = RewardReason.reducedByRepeatAndCap;
    } else if (hitCapReduction) {
      reason = RewardReason.reducedByDailyCap;
    } else if (hitRepeatReduction) {
      reason = RewardReason.reducedByRepeat;
    } else {
      reason = RewardReason.fullReward;
    }

    return RewardDecision(
      passed: true,
      totalQuestions: safeTotal,
      firstTryCorrect: safeCorrect,
      requiredCorrect: requiredCorrect,
      priorPassesToday: priorPassesToday,
      repeatMultiplier: multiplier,
      secondsBeforeCap: secondsBeforeCap,
      remainingDailyCapSeconds: remainingCap,
      awardedSeconds: awarded,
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
