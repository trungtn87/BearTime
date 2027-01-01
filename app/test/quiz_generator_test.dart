import 'dart:math';

import 'package:beartime/core/content/learning_unit.dart';
import 'package:beartime/core/learning/quiz_generator.dart';
import 'package:beartime/core/learning/quiz_models.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_learning_fixtures.dart';

void main() {
  group('ScrambleHelper (Ghép chữ)', () {
    test('từ đơn tách theo chữ cái và giữ id riêng cho chữ trùng', () {
      expect(ScrambleHelper.modeFor('apple'), ScrambleMode.letters);
      final tiles = ScrambleHelper.createShuffledTiles(
        'apple',
        random: Random(7),
      );
      expect(tiles.length, 5);
      expect(tiles.map((t) => t.id).toSet().length, 5);
      final pTiles = tiles.where((t) => t.text == 'p').toList();
      expect(pTiles.length, 2);
      expect(pTiles[0].id, isNot(pTiles[1].id));

      // Ghép lại đúng bằng thứ tự nào của hai thẻ p đều đạt.
      final a = tiles.firstWhere((t) => t.text == 'a');
      final l = tiles.firstWhere((t) => t.text == 'l');
      final e = tiles.firstWhere((t) => t.text == 'e');
      expect(
        ScrambleHelper.isAnswerCorrect(
          targetEnText: 'apple',
          selectedTiles: [a, pTiles[1], pTiles[0], l, e],
        ),
        isTrue,
      );
    });

    test('cụm nhiều từ ghép theo thẻ từ', () {
      expect(ScrambleHelper.modeFor('ride a bike'), ScrambleMode.words);
      final tiles = ScrambleHelper.createShuffledTiles(
        'ride a bike',
        random: Random(3),
      );
      expect(tiles.map((t) => t.text).toSet(), {'ride', 'a', 'bike'});
      final ordered = [
        tiles.firstWhere((t) => t.text == 'ride'),
        tiles.firstWhere((t) => t.text == 'a'),
        tiles.firstWhere((t) => t.text == 'bike'),
      ];
      expect(
        ScrambleHelper.isAnswerCorrect(
          targetEnText: 'ride a bike',
          selectedTiles: ordered,
        ),
        isTrue,
      );
    });

    test('xử lý đúng dấu nháy, gạch nối và chữ hoa', () {
      for (final word in ["o'clock", 'T-shirt', 'Sunday', 'America']) {
        final tiles = ScrambleHelper.createShuffledTiles(
          word,
          random: Random(11),
        );
        expect(tiles.length, word.length);
        // Khôi phục đúng theo từng ký tự gốc.
        final remaining = [...tiles];
        final picked = <ScrambleTile>[];
        for (final ch in word.split('')) {
          final idx = remaining.indexWhere((t) => t.text == ch);
          expect(
            idx,
            greaterThanOrEqualTo(0),
            reason: 'Thiếu ký tự $ch trong $word',
          );
          picked.add(remaining.removeAt(idx));
        }
        expect(
          ScrambleHelper.isAnswerCorrect(
            targetEnText: word,
            selectedTiles: picked,
          ),
          isTrue,
        );
      }

      // Đổi chỗ chữ hoa A và chữ thường a trong America vẫn được chấm đúng.
      final americaTiles = ScrambleHelper.createShuffledTiles(
        'America',
        random: Random(5),
      );
      final upperA = americaTiles.firstWhere((t) => t.text == 'A');
      final lowerA = americaTiles.firstWhere((t) => t.text == 'a');
      final m = americaTiles.firstWhere((t) => t.text == 'm');
      final e = americaTiles.firstWhere((t) => t.text == 'e');
      final r = americaTiles.firstWhere((t) => t.text == 'r');
      final i = americaTiles.firstWhere((t) => t.text == 'i');
      final c = americaTiles.firstWhere((t) => t.text == 'c');
      expect(
        ScrambleHelper.isAnswerCorrect(
          targetEnText: 'America',
          selectedTiles: [lowerA, m, e, r, i, c, upperA],
        ),
        isTrue,
      );
    });
  });

  group('QuizGenerator', () {
    test('trộn đều 3 dạng bài và đảm bảo 4 đáp án không trùng nhau', () {
      final units = [
        for (final json in sampleGrade1UnitsJson()) LearningUnit.fromJson(json),
      ];
      final allItems = [for (final u in units) ...u.items];
      final sessionItems = allItems.take(6).toList();

      final generator = QuizGenerator(random: Random(42));
      final questions = generator.generateSession(
        sessionItems: sessionItems,
        distractorPool: allItems,
      );

      expect(questions.length, 6);
      final types = questions.map((q) => q.type).toSet();
      expect(
        types,
        containsAll([
          QuestionType.listenAndChoose,
          QuestionType.wordScramble,
          QuestionType.sentenceFill,
        ]),
      );

      for (final q in questions) {
        if (q.type == QuestionType.listenAndChoose ||
            q.type == QuestionType.sentenceFill) {
          expect(q.choices.length, 4);
          final labels = q.choices.map((c) => c.label.toLowerCase()).toSet();
          expect(labels.length, 4);
          expect(q.correctChoiceIndex, inInclusiveRange(0, 3));
        }
        if (q.type == QuestionType.sentenceFill) {
          expect(q.sentenceWithBlank, contains('_____'));
          expect(q.sentenceVi, isNotEmpty);
        }
      }
    });

    test(
      'từ thiếu example_en/blank_word tự chuyển khỏi dạng Điền từ vào câu',
      () {
        final itemsWithoutSentences = makeItems(
          unitId: 'gs1_u99',
          grade: 1,
          count: 6,
          withSentence: false,
        );
        final generator = QuizGenerator(random: Random(1));
        final questions = generator.generateSession(
          sessionItems: itemsWithoutSentences,
          distractorPool: itemsWithoutSentences,
        );

        expect(questions.length, 6);
        expect(
          questions.any((q) => q.type == QuestionType.sentenceFill),
          isFalse,
        );
      },
    );
  });
}
