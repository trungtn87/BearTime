import 'package:beartime/core/policy/reward_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const policy = RewardPolicy();

  group('Ngưỡng đạt >= 80% đúng ngay lần đầu', () {
    test('6 câu cần 5, 7 câu cần 6, 8 câu cần 7', () {
      expect(policy.requiredCorrectFor(6), 5);
      expect(policy.requiredCorrectFor(7), 6);
      expect(policy.requiredCorrectFor(8), 7);

      expect(policy.isPassing(firstTryCorrect: 4, totalQuestions: 6), isFalse);
      expect(policy.isPassing(firstTryCorrect: 5, totalQuestions: 6), isTrue);
      expect(policy.isPassing(firstTryCorrect: 5, totalQuestions: 7), isFalse);
      expect(policy.isPassing(firstTryCorrect: 6, totalQuestions: 7), isTrue);
      expect(policy.isPassing(firstTryCorrect: 6, totalQuestions: 8), isFalse);
      expect(policy.isPassing(firstTryCorrect: 7, totalQuestions: 8), isTrue);
    });

    test('không đạt thì thưởng 0 giây và ghi đúng lý do', () {
      final result = policy.evaluate(
        totalQuestions: 6,
        firstTryCorrect: 4,
        priorPassesToday: 0,
        earnedTodaySeconds: 0,
      );
      expect(result.passed, isFalse);
      expect(result.awardedSeconds, 0);
      expect(result.reason, RewardReason.notEnoughCorrect);
      expect(result.explanationVi(), contains('5/6'));
    });
  });

  group('Chống bấm bừa dưới 1,2 giây', () {
    test('dưới 1200ms tính là quá nhanh, từ 1200ms trở lên là hợp lệ', () {
      expect(policy.isTooFast(const Duration(milliseconds: 0)), isTrue);
      expect(policy.isTooFast(const Duration(milliseconds: 1199)), isTrue);
      expect(policy.isTooFast(const Duration(milliseconds: 1200)), isFalse);
      expect(policy.isTooFast(const Duration(milliseconds: 2500)), isFalse);
    });
  });

  group('Lặp cùng bài trong ngày: 100% -> 30% -> 0%', () {
    test('lần 1 được 900s, lần 2 được 270s (4,5 phút), lần 3+ được 0s', () {
      final pass1 = policy.evaluate(
        totalQuestions: 6,
        firstTryCorrect: 5,
        priorPassesToday: 0,
        earnedTodaySeconds: 0,
      );
      expect(pass1.awardedSeconds, 900);
      expect(pass1.reason, RewardReason.fullReward);

      final pass2 = policy.evaluate(
        totalQuestions: 6,
        firstTryCorrect: 6,
        priorPassesToday: 1,
        earnedTodaySeconds: 900,
      );
      expect(pass2.awardedSeconds, 270);
      expect(pass2.reason, RewardReason.reducedByRepeat);
      expect(RewardPolicy.formatDurationVi(pass2.awardedSeconds), '4,5 phút');

      final pass3 = policy.evaluate(
        totalQuestions: 6,
        firstTryCorrect: 6,
        priorPassesToday: 2,
        earnedTodaySeconds: 1170,
      );
      expect(pass3.awardedSeconds, 0);
      expect(pass3.reason, RewardReason.repeatLimitReached);

      final pass4 = policy.evaluate(
        totalQuestions: 6,
        firstTryCorrect: 6,
        priorPassesToday: 5,
        earnedTodaySeconds: 1170,
      );
      expect(pass4.awardedSeconds, 0);
      expect(pass4.reason, RewardReason.repeatLimitReached);
    });
  });

  group('Trần 3600 giây/ngày theo earnedTodaySeconds từ Kotlin', () {
    test('chỉ cộng phần còn lại dưới trần và dừng ở 0 khi đủ trần', () {
      final partial = policy.evaluate(
        totalQuestions: 7,
        firstTryCorrect: 6,
        priorPassesToday: 0,
        earnedTodaySeconds: 3000,
      );
      expect(partial.awardedSeconds, 600);
      expect(partial.reason, RewardReason.reducedByDailyCap);

      final bothReduced = policy.evaluate(
        totalQuestions: 7,
        firstTryCorrect: 7,
        priorPassesToday: 1,
        earnedTodaySeconds: 3400,
      );
      expect(bothReduced.awardedSeconds, 200);
      expect(bothReduced.reason, RewardReason.reducedByRepeatAndCap);

      final capped = policy.evaluate(
        totalQuestions: 8,
        firstTryCorrect: 8,
        priorPassesToday: 0,
        earnedTodaySeconds: 3600,
      );
      expect(capped.awardedSeconds, 0);
      expect(capped.reason, RewardReason.dailyCapReached);
    });
  });

  group('Mốc đổi ngày 05:00 sáng khớp với GuardClockPolicy.kt', () {
    test('04:59:59 thuộc ngày hôm trước, 05:00:00 sang ngày mới', () {
      expect(
        RewardPolicy.guardDayFor(DateTime(2026, 12, 31, 4, 59, 59)),
        '2026-12-30',
      );
      expect(
        RewardPolicy.guardDayFor(DateTime(2026, 12, 31, 5, 0, 0)),
        '2026-12-31',
      );
      expect(
        RewardPolicy.guardDayFor(DateTime(2027, 1, 1, 0, 30, 0)),
        '2026-12-31',
      );
      expect(
        RewardPolicy.guardDayFor(DateTime(2027, 1, 1, 5, 0, 0)),
        '2027-01-01',
      );
    });
  });

  test('sao: làm xong 1, đạt 2, đúng hết 3, chưa làm 0', () {
    const policy = RewardPolicy();
    int stars(int correct, int total) =>
        policy.starsFor(firstTryCorrect: correct, totalQuestions: total);
    expect(stars(0, 0), 0);
    expect(stars(4, 6), 1);
    expect(stars(5, 6), 2);
    expect(stars(6, 6), 3);
  });
}
