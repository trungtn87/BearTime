import 'dart:math';

import '../content/learning_unit.dart';
import 'quiz_models.dart';

/// Sinh bộ 6–8 câu hỏi trộn đều 3 dạng bài (Nghe và chọn, Ghép chữ, Điền từ vào câu).
class QuizGenerator {
  QuizGenerator({Random? random}) : _random = random ?? Random();

  final Random _random;

  List<QuizQuestion> generateSession({
    required List<LearningItem> sessionItems,
    required List<LearningItem> distractorPool,
  }) {
    if (sessionItems.isEmpty) return const [];

    final plannedTypes = _assignMixedTypes(sessionItems);
    return [
      for (var i = 0; i < sessionItems.length; i++)
        _buildQuestion(
          item: sessionItems[i],
          preferredType: plannedTypes[i],
          distractorPool: distractorPool,
        ),
    ];
  }

  List<QuestionType> _assignMixedTypes(List<LearningItem> items) {
    const cycle = [
      QuestionType.listenAndChoose,
      QuestionType.wordScramble,
      QuestionType.sentenceFill,
    ];
    final assigned = <QuestionType>[
      for (var i = 0; i < items.length; i++) cycle[i % cycle.length],
    ];
    assigned.shuffle(_random);

    // Đảm bảo từng câu được gắn dạng mà từ đó hỗ trợ; thiếu dữ liệu thì chuyển sang dạng khác.
    for (var i = 0; i < items.length; i++) {
      assigned[i] = _resolveSupportedType(items[i], assigned[i], i);
    }
    return assigned;
  }

  QuestionType _resolveSupportedType(
    LearningItem item,
    QuestionType preferred,
    int index,
  ) {
    if (_supports(item, preferred)) return preferred;

    final fallbacks = index.isEven
        ? const [
            QuestionType.listenAndChoose,
            QuestionType.wordScramble,
            QuestionType.sentenceFill,
          ]
        : const [
            QuestionType.wordScramble,
            QuestionType.listenAndChoose,
            QuestionType.sentenceFill,
          ];
    for (final candidate in fallbacks) {
      if (_supports(item, candidate)) return candidate;
    }
    return QuestionType.listenAndChoose;
  }

  bool _supports(LearningItem item, QuestionType type) {
    switch (type) {
      case QuestionType.listenAndChoose:
        return true;
      case QuestionType.wordScramble:
        return ScrambleHelper.supportsScramble(item.enText);
      case QuestionType.sentenceFill:
        return item.supportsSentenceFill &&
            SentenceFillHelper.buildSentenceWithBlank(
                  exampleEn: item.exampleEn,
                  blankWord: item.blankWord,
                ) !=
                null;
    }
  }

  QuizQuestion _buildQuestion({
    required LearningItem item,
    required QuestionType preferredType,
    required List<LearningItem> distractorPool,
  }) {
    final type = _resolveSupportedType(item, preferredType, 0);
    switch (type) {
      case QuestionType.listenAndChoose:
        return _buildListenAndChoose(item, distractorPool);
      case QuestionType.wordScramble:
        return _buildWordScramble(item);
      case QuestionType.sentenceFill:
        return _buildSentenceFill(item, distractorPool);
    }
  }

  QuizQuestion _buildListenAndChoose(
    LearningItem item,
    List<LearningItem> distractorPool,
  ) {
    final seenMeanings = <String>{item.viMeaning.trim().toLowerCase()};
    final seenEnglish = <String>{item.enText.trim().toLowerCase()};

    final candidates = _prioritizeDistractors(item, distractorPool);
    final choices = <QuizChoice>[
      QuizChoice(id: item.id, label: item.viMeaning.trim()),
    ];

    for (final candidate in candidates) {
      if (choices.length >= 4) break;
      final meaningKey = candidate.viMeaning.trim().toLowerCase();
      final englishKey = candidate.enText.trim().toLowerCase();
      if (meaningKey.isEmpty ||
          seenMeanings.contains(meaningKey) ||
          seenEnglish.contains(englishKey)) {
        continue;
      }
      seenMeanings.add(meaningKey);
      seenEnglish.add(englishKey);
      choices.add(
        QuizChoice(id: candidate.id, label: candidate.viMeaning.trim()),
      );
    }

    choices.shuffle(_random);
    final correctIndex = choices.indexWhere((c) => c.id == item.id);
    return QuizQuestion(
      item: item,
      type: QuestionType.listenAndChoose,
      choices: List.unmodifiable(choices),
      correctChoiceIndex: correctIndex,
    );
  }

  QuizQuestion _buildWordScramble(LearningItem item) {
    final mode = ScrambleHelper.modeFor(item.enText);
    final targetTokens = ScrambleHelper.tokenize(item.enText);
    final tiles = ScrambleHelper.createShuffledTiles(
      item.enText,
      random: _random,
    );
    return QuizQuestion(
      item: item,
      type: QuestionType.wordScramble,
      scrambleMode: mode,
      scrambleTiles: List.unmodifiable(tiles),
      targetTokens: List.unmodifiable(targetTokens),
    );
  }

  QuizQuestion _buildSentenceFill(
    LearningItem item,
    List<LearningItem> distractorPool,
  ) {
    final sentenceWithBlank = SentenceFillHelper.buildSentenceWithBlank(
      exampleEn: item.exampleEn,
      blankWord: item.blankWord,
    );
    if (sentenceWithBlank == null) {
      return _buildListenAndChoose(item, distractorPool);
    }

    final correctBlank = item.blankWord!.trim();
    final capitalizeDistractors =
        SentenceFillHelper.isBlankAtSentenceStart(
          exampleEn: item.exampleEn!,
          blankWord: correctBlank,
        ) &&
        correctBlank.isNotEmpty &&
        correctBlank[0] == correctBlank[0].toUpperCase();

    final seenLabels = <String>{correctBlank.toLowerCase()};
    final choices = <QuizChoice>[QuizChoice(id: item.id, label: correctBlank)];

    final candidates = _prioritizeDistractors(item, distractorPool);
    for (final candidate in candidates) {
      if (choices.length >= 4) break;
      final raw = (candidate.blankWord?.trim().isNotEmpty ?? false)
          ? candidate.blankWord!.trim()
          : candidate.enText.trim();
      final label = SentenceFillHelper.matchStartCapitalization(
        raw,
        capitalize: capitalizeDistractors,
      );
      final key = label.toLowerCase();
      if (key.isEmpty || seenLabels.contains(key)) continue;
      seenLabels.add(key);
      choices.add(QuizChoice(id: candidate.id, label: label));
    }

    choices.shuffle(_random);
    final correctIndex = choices.indexWhere((c) => c.id == item.id);
    return QuizQuestion(
      item: item,
      type: QuestionType.sentenceFill,
      choices: List.unmodifiable(choices),
      correctChoiceIndex: correctIndex,
      sentenceWithBlank: sentenceWithBlank,
      sentenceVi: item.exampleVi?.trim(),
    );
  }

  List<LearningItem> _prioritizeDistractors(
    LearningItem target,
    List<LearningItem> pool,
  ) {
    final sameGrade = <LearningItem>[];
    final otherGrade = <LearningItem>[];
    for (final item in pool) {
      if (item.id == target.id) continue;
      if (target.grade != null && item.grade == target.grade) {
        sameGrade.add(item);
      } else {
        otherGrade.add(item);
      }
    }
    sameGrade.shuffle(_random);
    otherGrade.shuffle(_random);
    return [...sameGrade, ...otherGrade];
  }
}
