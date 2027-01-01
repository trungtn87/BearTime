import 'dart:math';

import '../content/learning_unit.dart';

/// Ba dạng bài trong một phiên học 6–8 câu.
enum QuestionType { listenAndChoose, wordScramble, sentenceFill }

/// Chế độ ghép thẻ cho dạng Ghép chữ: theo chữ cái (1 từ) hoặc theo thẻ từ (cụm nhiều từ).
enum ScrambleMode { letters, words }

/// Một đáp án trắc nghiệm (Nghe và chọn / Điền từ vào câu).
class QuizChoice {
  const QuizChoice({required this.id, required this.label});

  final String id;
  final String label;
}

/// Một thẻ chữ cái hoặc thẻ từ có id riêng để xử lý đúng chữ trùng (ví dụ `apple`, `book`).
class ScrambleTile {
  const ScrambleTile({required this.id, required this.text});

  final int id;
  final String text;
}

/// Một câu hỏi đã sinh sẵn cho phiên học.
class QuizQuestion {
  const QuizQuestion({
    required this.item,
    required this.type,
    this.choices = const [],
    this.correctChoiceIndex = -1,
    this.scrambleMode,
    this.scrambleTiles = const [],
    this.targetTokens = const [],
    this.sentenceWithBlank,
    this.sentenceVi,
  });

  final LearningItem item;
  final QuestionType type;
  final List<QuizChoice> choices;
  final int correctChoiceIndex;
  final ScrambleMode? scrambleMode;
  final List<ScrambleTile> scrambleTiles;
  final List<String> targetTokens;
  final String? sentenceWithBlank;
  final String? sentenceVi;

  String get correctAnswerDisplay {
    switch (type) {
      case QuestionType.listenAndChoose:
        return '${item.enText} — ${item.viMeaning}';
      case QuestionType.wordScramble:
        return item.enText;
      case QuestionType.sentenceFill:
        return item.blankWord?.trim() ?? item.enText;
    }
  }
}

/// Kết quả chấm một câu hỏi trong phiên học.
class QuestionAttempt {
  const QuestionAttempt({
    required this.itemId,
    required this.type,
    required this.firstTryCorrect,
    required this.tooFast,
    required this.answerDuration,
  });

  final String itemId;
  final QuestionType type;
  final bool firstTryCorrect;
  final bool tooFast;
  final Duration answerDuration;
}

/// Hàm thuần xử lý tách thẻ, xáo trộn và chấm điểm cho dạng Ghép chữ.
///
/// - Một từ đơn: ghép theo từng ký tự (giữ nguyên dấu nháy `'`, gạch nối `-`, chữ hoa).
/// - Cụm nhiều từ (có dấu cách): ghép theo từng thẻ từ.
/// - Mỗi thẻ có `id` riêng nên chữ trùng nhau (như hai chữ `p` trong `apple`) không bị lẫn.
abstract final class ScrambleHelper {
  static String normalizeText(String input) {
    return input
        .trim()
        .replaceAll('’', "'")
        .replaceAll('‘', "'")
        .replaceAll('–', '-')
        .replaceAll('—', '-')
        .replaceAll(RegExp(r'\s+'), ' ');
  }

  static ScrambleMode modeFor(String enText) {
    final normalized = normalizeText(enText);
    return normalized.contains(' ') ? ScrambleMode.words : ScrambleMode.letters;
  }

  static List<String> tokenize(String enText) {
    final normalized = normalizeText(enText);
    if (normalized.isEmpty) return const [];
    if (normalized.contains(' ')) {
      return normalized.split(' ').where((w) => w.isNotEmpty).toList();
    }
    return [for (final rune in normalized.runes) String.fromCharCode(rune)];
  }

  /// Chỉ hỗ trợ Ghép chữ khi có ít nhất 2 thẻ và ít nhất 2 giá trị thẻ khác nhau.
  static bool supportsScramble(String enText) {
    final tokens = tokenize(enText);
    if (tokens.length < 2) return false;
    final uniqueLower = tokens.map((t) => t.toLowerCase()).toSet();
    return uniqueLower.length >= 2;
  }

  static List<ScrambleTile> createShuffledTiles(
    String enText, {
    Random? random,
  }) {
    final rng = random ?? Random();
    final tokens = tokenize(enText);
    final ordered = [
      for (var i = 0; i < tokens.length; i++)
        ScrambleTile(id: i, text: tokens[i]),
    ];
    if (ordered.length < 2) return ordered;

    final shuffled = [...ordered];
    final targetJoined = joinTokens(tokens, modeFor(enText)).toLowerCase();

    for (var attempt = 0; attempt < 12; attempt++) {
      shuffled.shuffle(rng);
      final candidate = joinTokens(
        shuffled.map((t) => t.text).toList(),
        modeFor(enText),
      ).toLowerCase();
      if (candidate != targetJoined) {
        return shuffled;
      }
    }

    // Đảm bảo khác thứ tự gốc nếu xáo ngẫu nhiên vẫn trùng.
    final rotated = [...ordered.sublist(1), ordered.first];
    return rotated;
  }

  static String joinTokens(List<String> tokens, ScrambleMode mode) {
    return mode == ScrambleMode.words ? tokens.join(' ') : tokens.join();
  }

  /// Kiểm tra đáp án ghép từ danh sách thẻ đã chọn.
  ///
  /// So sánh không phân biệt chữ hoa/thường để trẻ không bị phạt nếu đổi vị trí
  /// hai chữ giống nhau khác hoa/thường (vd `A` và `a` trong `America`), nhưng vẫn
  /// giữ đúng dấu nháy `'`, gạch nối `-` và thứ tự ký tự/từ.
  static bool isAnswerCorrect({
    required String targetEnText,
    required List<ScrambleTile> selectedTiles,
  }) {
    final normalizedTarget = normalizeText(targetEnText);
    final mode = modeFor(normalizedTarget);
    final assembled = normalizeText(
      joinTokens(selectedTiles.map((t) => t.text).toList(), mode),
    );
    return assembled.toLowerCase() == normalizedTarget.toLowerCase();
  }
}

/// Hàm thuần tạo câu có chỗ trống `_____` cho dạng Điền từ vào câu.
abstract final class SentenceFillHelper {
  static const blankPlaceholder = '_____';

  static String? buildSentenceWithBlank({
    required String? exampleEn,
    required String? blankWord,
  }) {
    final sentence = exampleEn?.trim();
    final blank = blankWord?.trim();
    if (sentence == null || sentence.isEmpty) return null;
    if (blank == null || blank.isEmpty) return null;

    final escaped = RegExp.escape(blank);
    final boundaryPattern = RegExp(
      '(?<![\\w-])$escaped(?![\\w-])',
      caseSensitive: false,
    );
    final boundaryMatch = boundaryPattern.firstMatch(sentence);
    if (boundaryMatch != null) {
      return sentence.replaceRange(
        boundaryMatch.start,
        boundaryMatch.end,
        blankPlaceholder,
      );
    }

    final lowerSentence = sentence.toLowerCase();
    final lowerBlank = blank.toLowerCase();
    final idx = lowerSentence.indexOf(lowerBlank);
    if (idx < 0) return null;
    return sentence.replaceRange(idx, idx + blank.length, blankPlaceholder);
  }

  /// Kiểm tra vị trí chỗ trống có nằm ngay đầu câu (để viết hoa đồng đều các đáp án nhiễu).
  static bool isBlankAtSentenceStart({
    required String exampleEn,
    required String blankWord,
  }) {
    final trimmedSentence = exampleEn.trimLeft();
    final trimmedBlank = blankWord.trim();
    if (trimmedSentence.isEmpty || trimmedBlank.isEmpty) return false;
    return trimmedSentence.toLowerCase().startsWith(trimmedBlank.toLowerCase());
  }

  static String matchStartCapitalization(
    String text, {
    required bool capitalize,
  }) {
    if (!capitalize || text.isEmpty) return text;
    return text[0].toUpperCase() + text.substring(1);
  }
}
