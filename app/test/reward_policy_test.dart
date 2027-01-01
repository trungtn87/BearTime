import 'package:beartime/core/policy/reward_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const policy = RewardPolicy();

  RewardDecision evaluate(int correct, int total, {int prior = 0}) =>
      policy.evaluate(
        totalQuestions: total,
        firstTryCorrect: correct,
        priorCompletionsToday: prior,
      );

  group('Thưởng theo từng câu đúng ngay lần đầu', () {
    test('mỗi câu đúng 2 phút, không cần đạt ngưỡng nào', () {
      expect(evaluate(1, 7).awardedSeconds, 120);
      expect(evaluate(3, 7).awardedSeconds, 360);
      expect(evaluate(7, 7).awardedSeconds, 840);
      expect(evaluate(3, 7).reason, RewardReason.perCorrectAnswer);
      expect(evaluate(3, 7).explanationVi(), contains('2 phút'));
    });

    test('không đúng câu nào thì 0 phút và nói rõ lý do', () {
      final result = evaluate(0, 6);
      expect(result.awardedSeconds, 0);
      expect(result.reason, RewardReason.noCorrectAnswer);
    });

    test('đổi được số phút mỗi câu', () {
      const custom = RewardPolicy(secondsPerCorrect: 90);
      final result = custom.evaluate(
        totalQuestions: 6,
        firstTryCorrect: 4,
        priorCompletionsToday: 0,
      );
      expect(result.awardedSeconds, 360);
      expect(result.explanationVi(), contains('1,5 phút'));
    });

    test('mốc 80% chỉ còn dùng để xếp loại đạt', () {
      expect(evaluate(4, 6).passed, isFalse);
      expect(evaluate(5, 6).passed, isTrue);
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
    test('lần 2 được 30%, từ lần 3 được 0', () {
      final second = evaluate(5, 6, prior: 1);
      expect(second.awardedSeconds, 180);
      expect(second.reason, RewardReason.reducedByRepeat);

      for (final prior in [2, 5]) {
        final later = evaluate(6, 6, prior: prior);
        expect(later.awardedSeconds, 0);
        expect(later.reason, RewardReason.repeatLimitReached);
      }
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
