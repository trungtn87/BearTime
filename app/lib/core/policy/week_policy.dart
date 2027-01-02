/// Luật chia chương trình theo tuần và mở bài kiểm tra cuối tuần.
class WeekPolicy {
  const WeekPolicy({
    this.dailyTargetSeconds = 3 * 60 * 60,
    this.studyDaysBeforeTest = 5,
    this.testQuestionCount = 20,
    this.oftenWrongCount = 2,
  });

  /// Học một lượt hết bài của tuần thì kiếm được khoảng chừng này mỗi ngày.
  /// Đây là mốc để chia tuần, không phải mức trần.
  final int dailyTargetSeconds;

  /// Số ngày học khác nhau trong tuần trước khi bài kiểm tra mở.
  final int studyDaysBeforeTest;

  final int testQuestionCount;

  /// Sai từ bao nhiêu lần trở lên thì coi là "hay sai".
  final int oftenWrongCount;

  /// Số từ mỗi tuần để đủ [dailyTargetSeconds] khi mỗi câu đúng được [secondsPerCorrect].
  int wordsPerWeek(int secondsPerCorrect) => secondsPerCorrect <= 0
      ? dailyTargetSeconds
      : (dailyTargetSeconds / secondsPerCorrect).round();
}
