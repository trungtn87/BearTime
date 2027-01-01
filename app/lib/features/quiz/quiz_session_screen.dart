import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/audio/lesson_audio_player.dart';
import '../../core/content/lesson_planner.dart';
import '../../core/guard/guard_bridge.dart';
import '../../core/learning/learning_repository.dart';
import '../../core/learning/quiz_models.dart';
import '../../core/parent/parent_bridge.dart';
import '../../core/policy/reward_policy.dart';

/// Màn hình làm bài học 6–8 câu trộn 3 dạng (Nghe và chọn, Ghép chữ, Điền từ vào câu)
/// và màn hình tổng kết cộng phút cuối phiên.
class QuizSessionScreen extends StatefulWidget {
  const QuizSessionScreen({
    super.key,
    required this.lesson,
    required this.questions,
    required this.sessionId,
    required this.repository,
    required this.guard,
    this.parent,
    required this.audioPlayer,
    this._now,
  });

  final StudyLesson lesson;
  final List<QuizQuestion> questions;
  final String sessionId;
  final LearningRepository repository;
  final GuardBridge guard;
  final ParentBridge? parent;
  final LessonAudioPlayer audioPlayer;
  final DateTime Function()? _now;

  DateTime _currentTime() => (_now ?? DateTime.now)();

  @override
  State<QuizSessionScreen> createState() => _QuizSessionScreenState();
}

class _QuizSessionScreenState extends State<QuizSessionScreen> {
  late final DateTime _startedAt = widget._currentTime();
  late DateTime _questionReadyAt = widget._currentTime();

  int _currentIndex = 0;
  final _attempts = <QuestionAttempt>[];

  // Trạng thái câu hỏi hiện tại (khóa ngay sau lần gửi đầu để chặn chạm 2 lần).
  bool _answeredCurrent = false;
  bool _advancing = false;
  int? _selectedChoiceIndex;
  final _selectedScrambleIds = <int>[];
  QuestionAttempt? _currentAttempt;

  // Trạng thái tổng kết cuối phiên.
  bool _finished = false;
  bool _settling = false;
  SessionSettlementResult? _settlement;
  String? _settlementError;

  QuizQuestion get _currentQuestion => widget.questions[_currentIndex];

  @override
  void initState() {
    super.initState();
    _prepareCurrentQuestion();
  }

  @override
  void dispose() {
    unawaited(widget.audioPlayer.stop());
    super.dispose();
  }

  void _prepareCurrentQuestion() {
    _questionReadyAt = widget._currentTime();
    _answeredCurrent = false;
    _advancing = false;
    _selectedChoiceIndex = null;
    _selectedScrambleIds.clear();
    _currentAttempt = null;

    if (_currentQuestion.type == QuestionType.listenAndChoose) {
      unawaited(_playCurrentAudio());
    }
  }

  Future<void> _playCurrentAudio() async {
    final item = _currentQuestion.item;
    await widget.audioPlayer.playItem(
      localAudioPath: item.audioPath,
      fallbackEnglishText: item.enText,
    );
  }

  void _submitMultipleChoice(int index) {
    if (_answeredCurrent || _finished) return;
    final elapsed = widget._currentTime().difference(_questionReadyAt);
    final tooFast = widget.repository.rewardPolicy.isTooFast(elapsed);
    final isChoiceRight = index == _currentQuestion.correctChoiceIndex;
    final countedCorrect = !tooFast && isChoiceRight;

    final attempt = QuestionAttempt(
      itemId: _currentQuestion.item.id,
      type: _currentQuestion.type,
      firstTryCorrect: countedCorrect,
      tooFast: tooFast,
      answerDuration: elapsed,
    );

    setState(() {
      _answeredCurrent = true;
      _selectedChoiceIndex = index;
      _currentAttempt = attempt;
      _attempts.add(attempt);
    });
  }

  void _toggleScrambleBankTile(ScrambleTile tile) {
    if (_answeredCurrent || _finished) return;
    if (_selectedScrambleIds.contains(tile.id)) return;
    setState(() {
      _selectedScrambleIds.add(tile.id);
    });
  }

  void _removeScrambleSelectedAt(int slotIndex) {
    if (_answeredCurrent || _finished) return;
    if (slotIndex < 0 || slotIndex >= _selectedScrambleIds.length) return;
    setState(() {
      _selectedScrambleIds.removeAt(slotIndex);
    });
  }

  void _clearScrambleSelection() {
    if (_answeredCurrent || _finished) return;
    setState(() {
      _selectedScrambleIds.clear();
    });
  }

  void _submitScramble() {
    if (_answeredCurrent || _finished) return;
    if (_selectedScrambleIds.length < _currentQuestion.scrambleTiles.length) {
      return;
    }
    final elapsed = widget._currentTime().difference(_questionReadyAt);
    final tooFast = widget.repository.rewardPolicy.isTooFast(elapsed);

    final tileById = {for (final t in _currentQuestion.scrambleTiles) t.id: t};
    final selectedTiles = [
      for (final id in _selectedScrambleIds)
        if (tileById[id] != null) tileById[id]!,
    ];
    final isWordRight = ScrambleHelper.isAnswerCorrect(
      targetEnText: _currentQuestion.item.enText,
      selectedTiles: selectedTiles,
    );
    final countedCorrect = !tooFast && isWordRight;

    final attempt = QuestionAttempt(
      itemId: _currentQuestion.item.id,
      type: _currentQuestion.type,
      firstTryCorrect: countedCorrect,
      tooFast: tooFast,
      answerDuration: elapsed,
    );

    setState(() {
      _answeredCurrent = true;
      _currentAttempt = attempt;
      _attempts.add(attempt);
    });
  }

  Future<void> _goToNext() async {
    if (!_answeredCurrent || _advancing) return;
    _advancing = true;
    await widget.audioPlayer.stop();

    if (_currentIndex + 1 < widget.questions.length) {
      if (!mounted) return;
      setState(() {
        _currentIndex += 1;
        _prepareCurrentQuestion();
      });
      return;
    }

    if (!mounted) return;
    setState(() {
      _finished = true;
      _settling = true;
    });
    await _settleReward();
  }

  Future<void> _settleReward() async {
    if (!mounted) return;
    setState(() {
      _settling = true;
      _settlementError = null;
    });

    // Chụp sẵn dữ liệu cần báo cáo Telegram trước khi await để không đọc `widget` sau `dispose`.
    final parent = widget.parent;
    final lessonTitle = widget.lesson.title;
    final itemTextById = {
      for (final q in widget.questions) q.item.id: q.item.enText,
    };
    final attemptsSnapshot = List<QuestionAttempt>.unmodifiable(_attempts);
    final nowFn = widget._currentTime;

    try {
      final result = await widget.repository.settleCompletedSession(
        sessionId: widget.sessionId,
        lesson: widget.lesson,
        attempts: attemptsSnapshot,
        startedAt: _startedAt,
        guard: widget.guard,
      );

      // Gửi báo cáo Telegram TRƯỚC khi kiểm tra `mounted` để rời màn hình sớm không bị mất báo cáo.
      // Lỗi ví còn thử lại được thì chưa gửi; lỗi kênh Telegram bị nuốt hoàn toàn.
      final isRetryableWalletError =
          result.walletError && result.canRetryCredit;
      if (!isRetryableWalletError && parent != null) {
        unawaited(
          _sendTelegramSessionReport(
            parent: parent,
            result: result,
            lessonTitle: lessonTitle,
            itemTextById: itemTextById,
            attempts: attemptsSnapshot,
            now: nowFn(),
          ),
        );
      }

      if (!mounted) return;
      setState(() {
        _settling = false;
        _settlement = result;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _settling = false;
        _settlementError = 'Không lưu được kết quả học tập: $error';
      });
    }
  }

  static Future<void> _sendTelegramSessionReport({
    required ParentBridge parent,
    required SessionSettlementResult result,
    required String lessonTitle,
    required Map<String, String> itemTextById,
    required List<QuestionAttempt> attempts,
    required DateTime now,
  }) async {
    try {
      final wrongWords = [
        for (final a in attempts)
          if (!a.firstTryCorrect) itemTextById[a.itemId] ?? a.itemId,
      ];
      final fastGuessCount = attempts.where((a) => a.tooFast).length;
      final guardState = result.updatedGuardState;
      final guardDay =
          (guardState != null && guardState.lastResetDate.isNotEmpty)
          ? guardState.lastResetDate
          : RewardPolicy.guardDayFor(now);

      await parent.recordSession(
        SessionReportPayload(
          sessionId: result.sessionId,
          lessonTitle: lessonTitle,
          guardDay: guardDay,
          totalQuestions: result.decision.totalQuestions,
          firstTryCorrect: result.decision.firstTryCorrect,
          fastGuessCount: fastGuessCount,
          wrongWords: wrongWords,
          passed: result.decision.passed,
          creditedSeconds: result.creditedSeconds,
          rewardReason: result.decision.reason.name,
          remainingSeconds: guardState?.remainingSeconds ?? 0,
        ),
      );
    } catch (_) {
      // Nuốt lỗi kênh Telegram: kết quả học và số phút thưởng không đổi.
    }
  }

  Future<bool> _confirmExitEarly() async {
    if (_finished) return true;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Thoát giữa bài?'),
        content: const Text(
          'Nếu thoát lúc này, bài học chưa hoàn thành và sẽ không được cộng phút.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Học tiếp'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Thoát'),
          ),
        ],
      ),
    );
    return confirmed ?? false;
  }

  Future<void> _handlePopAttempt() async {
    final shouldExit = await _confirmExitEarly();
    if (!shouldExit || !mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _finished,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        unawaited(_handlePopAttempt());
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            _finished ? 'Kết quả học bài' : widget.lesson.title,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        body: SafeArea(
          child: _finished
              ? _buildSummary(context)
              : _buildQuestionBody(context),
        ),
      ),
    );
  }

  Widget _buildQuestionBody(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final total = widget.questions.length;
    final progress = (_currentIndex + 1) / total;
    final correctSoFar = _attempts.where((a) => a.firstTryCorrect).length;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Câu ${_currentIndex + 1} / $total',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Chip(
                    avatar: Icon(
                      Icons.check_circle_outline,
                      size: 18,
                      color: colorScheme.primary,
                    ),
                    label: Text('Đúng: $correctSoFar'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: LinearProgressIndicator(value: progress, minHeight: 10),
              ),
            ],
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            key: ValueKey(_currentIndex),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildTypeQuestionContent(context, _currentQuestion),
                if (_answeredCurrent && _currentAttempt != null) ...[
                  const SizedBox(height: 20),
                  _buildFeedbackBanner(
                    context,
                    _currentAttempt!,
                    _currentQuestion,
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    height: 58,
                    child: FilledButton.icon(
                      key: const Key('quiz_next_button'),
                      onPressed: _goToNext,
                      icon: Icon(
                        _currentIndex + 1 < total
                            ? Icons.arrow_forward_rounded
                            : Icons.flag_rounded,
                      ),
                      label: Text(
                        _currentIndex + 1 < total
                            ? 'Câu tiếp theo'
                            : 'Xem kết quả',
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTypeQuestionContent(
    BuildContext context,
    QuizQuestion question,
  ) {
    switch (question.type) {
      case QuestionType.listenAndChoose:
        return _buildListenAndChoose(context, question);
      case QuestionType.wordScramble:
        return _buildWordScramble(context, question);
      case QuestionType.sentenceFill:
        return _buildSentenceFill(context, question);
    }
  }

  Widget _buildListenAndChoose(BuildContext context, QuizQuestion question) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _QuestionBadge(
          label: 'Nghe và chọn',
          icon: Icons.volume_up_rounded,
        ),
        const SizedBox(height: 14),
        Card(
          color: colorScheme.primaryContainer.withAlpha(140),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
            child: Column(
              children: [
                Text(
                  'Nghe từ tiếng Anh rồi chọn nghĩa đúng:',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 16),
                SizedBox(
                  height: 60,
                  child: FilledButton.icon(
                    key: const Key('quiz_replay_audio_button'),
                    onPressed: _playCurrentAudio,
                    icon: const Icon(Icons.volume_up_rounded, size: 28),
                    label: const Text(
                      'Nghe lại',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 18),
        _buildChoiceList(context, question),
      ],
    );
  }

  Widget _buildWordScramble(BuildContext context, QuizQuestion question) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isWordMode = question.scrambleMode == ScrambleMode.words;
    final tileById = {for (final t in question.scrambleTiles) t.id: t};
    final selectedTiles = [
      for (final id in _selectedScrambleIds)
        if (tileById[id] != null) tileById[id]!,
    ];
    final canCheck =
        !_answeredCurrent &&
        _selectedScrambleIds.length == question.scrambleTiles.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _QuestionBadge(
          label: isWordMode ? 'Ghép cụm từ' : 'Ghép chữ',
          icon: Icons.extension_rounded,
        ),
        const SizedBox(height: 14),
        Card(
          color: colorScheme.secondaryContainer.withAlpha(140),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              children: [
                Text(
                  isWordMode
                      ? 'Sắp xếp các thẻ từ thành cụm tiếng Anh:'
                      : 'Ghép các chữ cái thành từ tiếng Anh:',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyLarge,
                ),
                const SizedBox(height: 10),
                Text(
                  question.item.viMeaning,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: colorScheme.onSecondaryContainer,
                  ),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: _playCurrentAudio,
                  icon: const Icon(Icons.volume_up_outlined),
                  label: const Text('Nghe phát âm'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Container(
          key: const Key('scramble_answer_box'),
          constraints: const BoxConstraints(minHeight: 74),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: colorScheme.outlineVariant, width: 1.5),
          ),
          child: selectedTiles.isEmpty
              ? Center(
                  child: Text(
                    isWordMode
                        ? 'Chạm vào thẻ từ bên dưới để ghép'
                        : 'Chạm vào thẻ chữ cái bên dưới để ghép',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                    textAlign: TextAlign.center,
                  ),
                )
              : Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    for (var i = 0; i < selectedTiles.length; i++)
                      FilledButton.tonal(
                        key: Key('scramble_slot_$i'),
                        style: FilledButton.styleFrom(
                          minimumSize: Size(isWordMode ? 68 : 48, 48),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                        ),
                        onPressed: _answeredCurrent
                            ? null
                            : () => _removeScrambleSelectedAt(i),
                        child: Text(
                          selectedTiles[i].text,
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                  ],
                ),
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          alignment: WrapAlignment.center,
          children: [
            for (final tile in question.scrambleTiles)
              Builder(
                builder: (context) {
                  final used = _selectedScrambleIds.contains(tile.id);
                  return OutlinedButton(
                    key: Key('scramble_tile_${tile.id}'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: Size(isWordMode ? 72 : 52, 52),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      backgroundColor: used
                          ? colorScheme.surfaceContainerHighest
                          : colorScheme.surface,
                    ),
                    onPressed: (_answeredCurrent || used)
                        ? null
                        : () => _toggleScrambleBankTile(tile),
                    child: Text(
                      tile.text,
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: used
                            ? colorScheme.onSurfaceVariant.withAlpha(90)
                            : colorScheme.onSurface,
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
        if (!_answeredCurrent) ...[
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 54,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    onPressed: _selectedScrambleIds.isEmpty
                        ? null
                        : _clearScrambleSelection,
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text(
                      'Xóa hết',
                      style: TextStyle(fontSize: 16),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: SizedBox(
                  height: 54,
                  child: FilledButton.icon(
                    key: const Key('scramble_submit_button'),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    onPressed: canCheck ? _submitScramble : null,
                    icon: const Icon(Icons.check_rounded),
                    label: const Text(
                      'Kiểm tra',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildSentenceFill(BuildContext context, QuizQuestion question) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _QuestionBadge(
          label: 'Điền từ vào câu',
          icon: Icons.edit_note_rounded,
        ),
        const SizedBox(height: 14),
        Card(
          color: colorScheme.tertiaryContainer.withAlpha(140),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              children: [
                Text(
                  question.sentenceWithBlank ?? question.item.exampleEn ?? '',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    height: 1.35,
                  ),
                ),
                if (question.sentenceVi != null &&
                    question.sentenceVi!.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    question.sentenceVi!,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 18),
        _buildChoiceList(context, question),
      ],
    );
  }

  Widget _buildChoiceList(BuildContext context, QuizQuestion question) {
    final colorScheme = Theme.of(context).colorScheme;
    const letters = ['A', 'B', 'C', 'D'];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < question.choices.length; i++) ...[
          if (i > 0) const SizedBox(height: 12),
          Builder(
            builder: (context) {
              final choice = question.choices[i];
              final isSelected = _selectedChoiceIndex == i;
              final isCorrect = i == question.correctChoiceIndex;

              Color? bgColor;
              Color? fgColor;
              if (_answeredCurrent) {
                if (isCorrect) {
                  bgColor = const Color(0xFFD7F5DC);
                  fgColor = const Color(0xFF14532D);
                } else if (isSelected) {
                  bgColor = colorScheme.errorContainer;
                  fgColor = colorScheme.onErrorContainer;
                }
              }

              return SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  key: Key('quiz_choice_$i'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(60),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
                    backgroundColor: bgColor,
                    foregroundColor: fgColor,
                    side: BorderSide(
                      width: isSelected || (_answeredCurrent && isCorrect)
                          ? 2.2
                          : 1.2,
                      color: _answeredCurrent && isCorrect
                          ? const Color(0xFF16A34A)
                          : (_answeredCurrent && isSelected
                                ? colorScheme.error
                                : colorScheme.outline),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  onPressed: _answeredCurrent
                      ? null
                      : () => _submitMultipleChoice(i),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 16,
                        backgroundColor: colorScheme.primaryContainer,
                        foregroundColor: colorScheme.onPrimaryContainer,
                        child: Text(
                          letters[i % letters.length],
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Text(
                          choice.label,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ],
    );
  }

  Widget _buildFeedbackBanner(
    BuildContext context,
    QuestionAttempt attempt,
    QuizQuestion question,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    late final Color bg;
    late final Color fg;
    late final IconData icon;
    late final String headline;
    late final String detail;

    if (attempt.tooFast) {
      bg = const Color(0xFFFFEDD5);
      fg = const Color(0xFF9A3412);
      icon = Icons.speed_rounded;
      headline = 'Bấm nhanh quá (< 1,2 giây)!';
      detail =
          'Câu này tính là sai. Bé hãy nghe/đọc kỹ rồi chọn nhé. '
          'Đáp án đúng: ${question.correctAnswerDisplay}';
    } else if (attempt.firstTryCorrect) {
      bg = const Color(0xFFD7F5DC);
      fg = const Color(0xFF14532D);
      icon = Icons.celebration_rounded;
      headline = 'Chính xác!';
      detail = '${question.item.enText} — ${question.item.viMeaning}';
    } else {
      bg = colorScheme.errorContainer;
      fg = colorScheme.onErrorContainer;
      icon = Icons.info_outline_rounded;
      headline = 'Chưa đúng rồi!';
      detail = 'Đáp án đúng: ${question.correctAnswerDisplay}';
    }

    return Card(
      key: const Key('quiz_feedback_banner'),
      color: bg,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: fg, size: 28),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    headline,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: fg,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    detail,
                    style: theme.textTheme.bodyLarge?.copyWith(color: fg),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Nghe lại từ này',
              onPressed: _playCurrentAudio,
              icon: Icon(Icons.volume_up_rounded, color: fg),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSummary(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final total = _attempts.length;
    final correct = _attempts.where((a) => a.firstTryCorrect).length;
    final fastCount = _attempts.where((a) => a.tooFast).length;
    final percent = total == 0 ? 0 : ((correct * 100) / total).round();

    if (_settling) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 16),
              Text(
                'Đang tính điểm và cộng phút vào ví...',
                style: TextStyle(fontSize: 18),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    if (_settlementError != null || _settlement == null) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Card(
              color: colorScheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  children: [
                    Icon(
                      Icons.error_outline_rounded,
                      size: 56,
                      color: colorScheme.onErrorContainer,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Không lưu được kết quả',
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Đúng ngay lần đầu: $correct / $total câu ($percent%)',
                      key: const Key('summary_score_text'),
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  _settlementError ?? 'Đã xảy ra lỗi không xác định.',
                  key: const Key('summary_error_text'),
                  style: theme.textTheme.bodyLarge,
                ),
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 56,
              child: FilledButton.icon(
                key: const Key('summary_retry_settle_button'),
                onPressed: _settleReward,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text(
                  'Thử lại',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 56,
              child: FilledButton.icon(
                onPressed: () => Navigator.of(context).pop(true),
                icon: const Icon(Icons.menu_book_rounded),
                label: const Text(
                  'Chọn bài khác',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 54,
              child: OutlinedButton.icon(
                onPressed: () =>
                    Navigator.of(context)
                        .popUntil(ModalRoute.withName(Routes.home)),
                icon: const Icon(Icons.home_outlined),
                label: const Text(
                  'Về màn hình chính',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ],
        ),
      );
    }

    final settlement = _settlement!;
    final decision = settlement.decision;
    final creditedText = RewardPolicy.formatDurationVi(
      settlement.creditedSeconds,
    );
    final isRetryableWalletError =
        settlement.walletError && settlement.canRetryCredit;
    final isLedgerSyncError =
        settlement.walletError && !settlement.canRetryCredit;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Card(
            color: isRetryableWalletError
                ? colorScheme.errorContainer
                : (settlement.creditedSeconds > 0
                      ? const Color(0xFFD7F5DC)
                      : colorScheme.secondaryContainer),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  Icon(
                    isRetryableWalletError
                        ? Icons.warning_amber_rounded
                        : (decision.passed
                              ? Icons.emoji_events_rounded
                              : Icons.school_rounded),
                    size: 56,
                    color: isRetryableWalletError
                        ? colorScheme.onErrorContainer
                        : (settlement.creditedSeconds > 0
                              ? const Color(0xFF15803D)
                              : colorScheme.onSecondaryContainer),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    isRetryableWalletError
                        ? 'Chưa cộng được phút'
                        : '+$creditedText',
                    key: const Key('summary_reward_text'),
                    style: theme.textTheme.displaySmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Đúng ngay lần đầu: $correct / $total câu ($percent%)',
                    key: const Key('summary_score_text'),
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  if (fastCount > 0) ...[
                    const SizedBox(height: 6),
                    Text(
                      'Có $fastCount câu bấm dưới 1,2 giây (tính là sai).',
                      style: theme.textTheme.bodyMedium,
                      textAlign: TextAlign.center,
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isRetryableWalletError
                        ? 'Lỗi cộng phút vào ví'
                        : (isLedgerSyncError
                              ? 'Lưu sổ cái cục bộ bị lỗi'
                              : 'Chi tiết phần thưởng'),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    isRetryableWalletError
                        ? 'Không cộng được phút vào ví phút của máy. Phiên học chưa được ghi là đã cộng; bé có thể bấm "Thử cộng lại".'
                        : (isLedgerSyncError
                              ? (settlement.walletErrorMessage ??
                                    'Ví đã được cộng phút nhưng không lưu được sổ cái cục bộ. Không cộng lại để tránh trùng.')
                              : decision.explanationVi(
                                  fullRewardSeconds: widget
                                      .repository
                                      .rewardPolicy
                                      .rewardSeconds,
                                  dailyCapSeconds: widget
                                      .repository
                                      .rewardPolicy
                                      .dailyCapSeconds,
                                )),
                    key: const Key('summary_reason_text'),
                    style: theme.textTheme.bodyLarge,
                  ),
                  if (settlement.updatedGuardState != null &&
                      !isRetryableWalletError) ...[
                    const SizedBox(height: 10),
                    Text(
                      'Ví hiện có: ${settlement.updatedGuardState!.remainingLabel}',
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: colorScheme.primary,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (isRetryableWalletError) ...[
            const SizedBox(height: 16),
            SizedBox(
              height: 56,
              child: FilledButton.icon(
                key: const Key('summary_retry_credit_button'),
                onPressed: _settleReward,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text(
                  'Thử cộng lại',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ),
            ),
          ],
          const SizedBox(height: 20),
          SizedBox(
            height: 56,
            child: FilledButton.icon(
              onPressed: () => Navigator.of(context).pop(true),
              icon: const Icon(Icons.menu_book_rounded),
              label: const Text(
                'Chọn bài khác',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 54,
            child: OutlinedButton.icon(
              onPressed: () =>
                  Navigator.of(context)
                      .popUntil(ModalRoute.withName(Routes.home)),
              icon: const Icon(Icons.home_outlined),
              label: const Text(
                'Về màn hình chính',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _QuestionBadge extends StatelessWidget {
  const _QuestionBadge({required this.label, required this.icon});

  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Align(
      alignment: Alignment.centerLeft,
      child: Chip(
        avatar: Icon(icon, size: 18, color: colorScheme.primary),
        label: Text(
          label,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
        ),
      ),
    );
  }
}
