import 'package:beartime/core/learning/sm2.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final day0 = DateTime(2027, 1, 1, 9, 0);

  group('Thuật toán SM-2 công khai', () {
    test(
      'tăng chu kỳ 1 ngày -> 6 ngày -> round(interval * EF) khi trả lời tốt',
      () {
        final step1 = Sm2Scheduler.computeNext(
          repetitions: 0,
          intervalDays: 0,
          easeFactor: 2.5,
          quality: 5,
          now: day0,
        );
        expect(step1.repetitions, 1);
        expect(step1.intervalDays, 1);
        expect(step1.easeFactor, closeTo(2.6, 1e-9));
        expect(step1.dueAt, day0.add(const Duration(days: 1)));

        final step2 = Sm2Scheduler.computeNext(
          repetitions: step1.repetitions,
          intervalDays: step1.intervalDays,
          easeFactor: step1.easeFactor,
          quality: 4,
          now: step1.dueAt,
        );
        expect(step2.repetitions, 2);
        expect(step2.intervalDays, 6);
        expect(step2.easeFactor, closeTo(2.6, 1e-9));

        final step3 = Sm2Scheduler.computeNext(
          repetitions: step2.repetitions,
          intervalDays: step2.intervalDays,
          easeFactor: step2.easeFactor,
          quality: 4,
          now: step2.dueAt,
        );
        expect(step3.repetitions, 3);
        expect(step3.intervalDays, (6 * 2.6).round());
      },
    );

    test(
      'quality < 3 đưa repetitions về 0, interval về 1 và giữ EF >= 1.3',
      () {
        var ef = 1.5;
        for (var i = 0; i < 10; i++) {
          final step = Sm2Scheduler.computeNext(
            repetitions: 3,
            intervalDays: 15,
            easeFactor: ef,
            quality: 0,
            now: day0,
          );
          expect(step.repetitions, 0);
          expect(step.intervalDays, 1);
          expect(step.easeFactor, greaterThanOrEqualTo(1.3));
          ef = step.easeFactor;
        }
        expect(ef, closeTo(1.3, 1e-9));
      },
    );
  });

  group('Sổ câu sai', () {
    test(
      'làm sai vào sổ; ra khỏi sổ khi đúng ngay lần đầu ở 2 phiên liên tiếp',
      () {
        var rec = const ReviewRecord(itemId: 'gs1_u01_01');

        // Phiên 1: sai -> vào sổ câu sai.
        rec = Sm2Scheduler.applySessionOutcome(
          current: rec,
          answeredFirstTryCorrect: false,
          now: day0,
        );
        expect(rec.inWrongBook, isTrue);
        expect(rec.wrongConsecutiveFirstTryCorrect, 0);
        expect(rec.totalWrongCount, 1);

        // Phiên 2: đúng ngay lần đầu lần 1 -> vẫn còn trong sổ (streak = 1).
        rec = Sm2Scheduler.applySessionOutcome(
          current: rec,
          answeredFirstTryCorrect: true,
          now: day0.add(const Duration(days: 1)),
        );
        expect(rec.inWrongBook, isTrue);
        expect(rec.wrongConsecutiveFirstTryCorrect, 1);

        // Phiên 3: làm sai lại -> reset chuỗi liên tiếp về 0.
        rec = Sm2Scheduler.applySessionOutcome(
          current: rec,
          answeredFirstTryCorrect: false,
          now: day0.add(const Duration(days: 2)),
        );
        expect(rec.inWrongBook, isTrue);
        expect(rec.wrongConsecutiveFirstTryCorrect, 0);
        expect(rec.totalWrongCount, 2);

        // Phiên 4: đúng lần 1 liên tiếp.
        rec = Sm2Scheduler.applySessionOutcome(
          current: rec,
          answeredFirstTryCorrect: true,
          now: day0.add(const Duration(days: 3)),
        );
        expect(rec.inWrongBook, isTrue);
        expect(rec.wrongConsecutiveFirstTryCorrect, 1);

        // Phiên 5: đúng lần 2 liên tiếp -> ra khỏi sổ câu sai!
        rec = Sm2Scheduler.applySessionOutcome(
          current: rec,
          answeredFirstTryCorrect: true,
          now: day0.add(const Duration(days: 4)),
        );
        expect(rec.inWrongBook, isFalse);
        expect(rec.wrongConsecutiveFirstTryCorrect, 0);
        expect(rec.totalCorrectCount, 3);
      },
    );
  });
}
