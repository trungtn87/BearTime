/// Các ngưỡng thưởng và chống lách luật theo bản kế hoạch.
/// Phần tính toán được viết ở Phase 3.
class RewardPolicy {
  const RewardPolicy({
    this.passAccuracy = 0.8,
    this.rewardSeconds = 15 * 60,
    this.dailyCapSeconds = 60 * 60,
    this.minAnswerTime = const Duration(milliseconds: 1200),
    this.repeatMultipliers = const [1.0, 0.3, 0.0],
  });

  final double passAccuracy;
  final int rewardSeconds;
  final int dailyCapSeconds;
  final Duration minAnswerTime;

  /// Hệ số thưởng khi học cùng một bài lần 1, 2, 3 trong ngày.
  final List<double> repeatMultipliers;
}
