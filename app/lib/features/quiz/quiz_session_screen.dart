import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/audio/lesson_audio_player.dart';
import '../../core/content/lesson_planner.dart';
import '../../core/guard/guard_bridge.dart';
import '../../core/learning/learning_repository.dart';
import '../../core/learning/quiz_models.dart';
import '../../core/parent/parent_bridge.dart';
import '../../core/policy/reward_policy.dart';
import '../kid_ui/bear.dart';
import '../kid_ui/kid_theme.dart';
import '../kid_ui/scene.dart';

/// Việc bé chọn làm tiếp khi rời màn hình kết quả.
enum QuizExit { chooseLesson, reviewWords, retryTest, nextWeek }

/// Thông tin tuần khi phiên này là bài kiểm tra cuối tuần.
class WeekTestInfo {
  const WeekTestInfo({
    required this.weekNumber,
    required this.grade,
    required this.unlocksWeekNumber,
    required this.isLastWeek,
  });

  final int weekNumber;
  final int grade;

  /// Tuần sẽ mở khóa nếu qua; `null` khi không còn tuần nào đang khóa kế tiếp.
  final int? unlocksWeekNumber;
  final bool isLastWeek;
}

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
    this.weekTest,
    this._now,
  });

  final StudyLesson lesson;
  final List<QuizQuestion> questions;
  final String sessionId;
  final LearningRepository repository;
  final GuardBridge guard;
  final ParentBridge? parent;
  final LessonAudioPlayer audioPlayer;
  final WeekTestInfo? weekTest;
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

  /// Tổng số lần sai từ trước tới nay, chỉ đọc cho bài kiểm tra cuối tuần.
  Map<String, int> _wrongCounts = const {};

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
    _vibrateFor(attempt);
  }

  void _vibrateFor(QuestionAttempt attempt) {
    unawaited(
      attempt.firstTryCorrect
          ? HapticFeedback.lightImpact()
          : HapticFeedback.heavyImpact(),
    );
  }

  /// Số câu đúng liên tiếp tính từ câu vừa làm ngược về trước.
  int get _streak =>
      _attempts.reversed.takeWhile((a) => a.firstTryCorrect).length;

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
    _vibrateFor(attempt);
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
    final repository = widget.repository;
    final lessonTitle = widget.lesson.title;
    final isWeekTest = widget.weekTest != null;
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
            lessonTitle: !isWeekTest
                ? lessonTitle
                : result.decision.passed
                ? '$lessonTitle: đã qua'
                : '$lessonTitle: chưa qua',
            itemTextById: itemTextById,
            attempts: attemptsSnapshot,
            now: nowFn(),
          ).then((_) => _queueDailyBackup(parent, repository)),
        );
      }

      final wrongCounts = isWeekTest
          ? await _loadWrongCounts(itemTextById.keys)
          : const <String, int>{};
      if (!mounted) return;
      setState(() {
        _settling = false;
        _wrongCounts = wrongCounts;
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

  Future<Map<String, int>> _loadWrongCounts(Iterable<String> itemIds) async {
    try {
      final records = await widget.repository.getReviewRecordsByItemIds(
        itemIds,
      );
      return records.map((id, r) => MapEntry(id, r.totalWrongCount));
    } catch (_) {
      // Chỉ để hiển thị thêm; kết quả đã lưu xong nên không báo lỗi.
      return const {};
    }
  }

  static Future<void> _queueDailyBackup(
    ParentBridge parent,
    LearningRepository repository,
  ) async {
    try {
      final backup = await repository.exportProgress();
      await parent.queueDailyBackup(
        fileName: backup.fileName,
        bytes: backup.toBytes(),
      );
    } catch (_) {
      // Sao lưu lỗi không được ảnh hưởng buổi học; buổi sau sẽ tạo lại bản đầy đủ.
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
      builder: (context) => Theme(
        data: kidThemeData,
        child: AlertDialog(
          icon: const Bear(mood: BearMood.thinking, size: 92),
          title: Text('Thoát giữa bài?', style: KidType.display(23)),
          content: const Text(
            'Nếu thoát lúc này, bài học chưa hoàn thành và sẽ không được cộng phút.',
            textAlign: TextAlign.center,
          ),
          actionsAlignment: MainAxisAlignment.center,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Thoát'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Học tiếp'),
            ),
          ],
        ),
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
      child: Theme(
        data: kidThemeData,
        child: Scaffold(
          appBar: AppBar(
            title: Text(
              !_finished
                  ? widget.lesson.title
                  : widget.weekTest == null
                  ? 'Kết quả học bài'
                  : 'Kết quả kiểm tra',
              overflow: TextOverflow.ellipsis,
              style: KidType.display(18),
            ),
          ),
          body: _finished
              ? SafeArea(child: _buildSummary())
              : _buildQuestionBody(),
        ),
      ),
    );
  }

  Widget _buildQuestionBody() {
    final question = _currentQuestion;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildProgress(),
        Expanded(
          child: SingleChildScrollView(
            key: ValueKey(_currentIndex),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
            child: switch (question.type) {
              QuestionType.listenAndChoose => _buildListenAndChoose(question),
              QuestionType.wordScramble => _buildWordScramble(question),
              QuestionType.sentenceFill => _buildSentenceFill(question),
            },
          ),
        ),
        // Khay dưới cố định để bé không phải cuộn tìm nút.
        if (_answeredCurrent && _currentAttempt != null)
          _buildFeedbackDock(_currentAttempt!, question)
        else if (question.type == QuestionType.wordScramble)
          _buildScrambleDock(question),
      ],
    );
  }

  Widget _buildProgress() {
    final total = widget.questions.length;
    final streak = _streak;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
      child: Row(
        children: [
          Expanded(
            // Bài kiểm tra 20 câu thì xếp ô thành nhiều hàng cho khỏi bé tí.
            child: total > 10
                ? Wrap(
                    spacing: 3,
                    runSpacing: 3,
                    children: [
                      for (var i = 0; i < total; i++)
                        _buildProgressCell(i, size: 21),
                    ],
                  )
                : FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Row(
                      children: [
                        for (var i = 0; i < total; i++)
                          Padding(
                            padding: const EdgeInsets.only(right: 3),
                            child: _buildProgressCell(i),
                          ),
                      ],
                    ),
                  ),
          ),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                'Câu ${_currentIndex + 1} / $total',
                style: KidType.display(17),
              ),
              Text(
                streak >= 2 ? '$streak câu liên tiếp!' : 'Đúng từ lần đầu nhé',
                style: KidType.body(
                  12,
                  color: streak >= 2 ? KidColors.leafDeep : KidColors.inkSoft,
                  weight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildProgressCell(int i, {double size = 30}) {
    final attempt = i < _attempts.length ? _attempts[i] : null;
    final (face, edge, icon) = attempt == null
        ? (
            KidColors.card,
            i == _currentIndex ? KidColors.leafDeep : const Color(0xFFA9CAD2),
            null,
          )
        : attempt.firstTryCorrect
        ? (KidColors.honey, KidColors.honeyDeep, Icons.check_rounded)
        : (KidColors.coralPale, KidColors.coral, Icons.close_rounded);
    return HoneyCell(
      size: size,
      emptyColor: face,
      edgeColor: edge,
      child: icon == null
          ? null
          : Icon(icon, size: size * 0.53, color: KidColors.ink),
    );
  }

  /// Gấu và bong bóng lời thoại chứa đề bài.
  Widget _buildPrompt({
    required String label,
    required String prompt,
    Widget? extra,
  }) {
    final attempt = _currentAttempt;
    final mood = attempt == null
        ? BearMood.happy
        : attempt.firstTryCorrect
        ? BearMood.cheer
        : BearMood.thinking;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        PopIn(
          key: ValueKey(mood),
          from: 0.85,
          child: Bear(mood: mood, size: 104),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: KidPanel(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: KidType.body(
                    14,
                    color: KidColors.leafDeep,
                    weight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(prompt, style: KidType.display(20, height: 1.25)),
                ?extra,
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildListenAndChoose(QuizQuestion question) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildPrompt(label: 'Nghe và chọn', prompt: 'Từ này nghĩa là gì?'),
        const SizedBox(height: 14),
        Center(
          child: ChunkyButton(
            key: const Key('quiz_replay_audio_button'),
            onPressed: _playCurrentAudio,
            radius: 32,
            padding: const EdgeInsets.symmetric(horizontal: 30, vertical: 12),
            child: const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.volume_up_rounded, size: 46),
                Text('Nghe lại', style: TextStyle(fontSize: 18)),
              ],
            ),
          ),
        ),
        const SizedBox(height: 18),
        _buildChoiceGrid(question),
      ],
    );
  }

  Widget _buildSentenceFill(QuizQuestion question) {
    final vi = question.sentenceVi;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildPrompt(
          label: 'Điền từ vào câu',
          prompt: question.sentenceWithBlank ?? question.item.exampleEn ?? '',
          extra: vi == null || vi.isEmpty
              ? null
              : Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    vi,
                    style: KidType.body(15, color: KidColors.inkSoft),
                  ),
                ),
        ),
        const SizedBox(height: 20),
        _buildChoiceGrid(question),
      ],
    );
  }

  Widget _buildWordScramble(QuizQuestion question) {
    final isWordMode = question.scrambleMode == ScrambleMode.words;
    final tileById = {for (final t in question.scrambleTiles) t.id: t};
    final selectedTiles = [
      for (final id in _selectedScrambleIds)
        if (tileById[id] != null) tileById[id]!,
    ];
    final attempt = _currentAttempt;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildPrompt(
          label: isWordMode ? 'Ghép cụm từ' : 'Ghép chữ',
          prompt: question.item.viMeaning,
          extra: TextButton.icon(
            style: TextButton.styleFrom(
              padding: const EdgeInsets.only(right: 12),
            ),
            onPressed: _playCurrentAudio,
            icon: const Icon(Icons.volume_up_rounded),
            label: const Text('Nghe phát âm'),
          ),
        ),
        const SizedBox(height: 16),
        Container(
          key: const Key('scramble_answer_box'),
          constraints: const BoxConstraints(minHeight: 78),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: attempt == null
                ? KidColors.card
                : attempt.firstTryCorrect
                ? KidColors.leafPale
                : KidColors.coralPale,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0xFFA9CAD2), width: 2),
          ),
          child: selectedTiles.isEmpty
              ? Center(
                  child: Text(
                    isWordMode
                        ? 'Chạm vào thẻ từ bên dưới để ghép'
                        : 'Chạm vào chữ cái bên dưới để ghép',
                    style: KidType.body(15, color: KidColors.inkSoft),
                    textAlign: TextAlign.center,
                  ),
                )
              : Wrap(
                  spacing: 6,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    for (var i = 0; i < selectedTiles.length; i++)
                      _LetterTile(
                        key: Key('scramble_slot_$i'),
                        text: selectedTiles[i].text,
                        tone: ChunkyTone.honey,
                        onPressed: _answeredCurrent
                            ? null
                            : () => _removeScrambleSelectedAt(i),
                      ),
                  ],
                ),
        ),
        const SizedBox(height: 18),
        Wrap(
          spacing: 8,
          runSpacing: 10,
          alignment: WrapAlignment.center,
          children: [
            for (final tile in question.scrambleTiles)
              _LetterTile(
                key: Key('scramble_tile_${tile.id}'),
                text: tile.text,
                used: _selectedScrambleIds.contains(tile.id),
                onPressed:
                    _answeredCurrent || _selectedScrambleIds.contains(tile.id)
                    ? null
                    : () => _toggleScrambleBankTile(tile),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildScrambleDock(QuizQuestion question) {
    final canCheck =
        _selectedScrambleIds.length == question.scrambleTiles.length;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
        child: Row(
          children: [
            Expanded(
              child: ChunkyButton.label(
                onPressed: _selectedScrambleIds.isEmpty
                    ? null
                    : _clearScrambleSelection,
                tone: ChunkyTone.plain,
                label: 'Xóa hết',
                fontSize: 18,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 2,
              child: ChunkyButton.label(
                key: const Key('scramble_submit_button'),
                onPressed: canCheck ? _submitScramble : null,
                label: 'Kiểm tra',
                fontSize: 20,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildChoiceGrid(QuizQuestion question) {
    final rows = <Widget>[];
    for (var i = 0; i < question.choices.length; i += 2) {
      if (i > 0) rows.add(const SizedBox(height: 12));
      rows.add(
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: _buildChoice(question, i)),
              const SizedBox(width: 12),
              Expanded(
                child: i + 1 < question.choices.length
                    ? _buildChoice(question, i + 1)
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      );
    }
    return Column(children: rows);
  }

  Widget _buildChoice(QuizQuestion question, int i) {
    final isCorrect = i == question.correctChoiceIndex;
    final isSelected = _selectedChoiceIndex == i;
    final showRight = _answeredCurrent && isCorrect;
    final showWrong = _answeredCurrent && isSelected && !isCorrect;
    final (face, edge) = showRight
        ? (KidColors.leafPale, KidColors.leaf)
        : showWrong
        ? (KidColors.coralPale, KidColors.coral)
        : (null, null);

    return ChunkyButton(
      key: Key('quiz_choice_$i'),
      onPressed: _answeredCurrent ? null : () => _submitMultipleChoice(i),
      tone: ChunkyTone.plain,
      face: face,
      edge: edge,
      dimWhenDisabled: false,
      minHeight: 98,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showRight || showWrong)
            Icon(
              showRight ? Icons.check_circle_rounded : Icons.cancel_rounded,
              color: showRight ? KidColors.leafDeep : KidColors.coralDeep,
            ),
          Text(
            question.choices[i].label,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 19),
          ),
        ],
      ),
    );
  }

  Widget _buildFeedbackDock(QuestionAttempt attempt, QuizQuestion question) {
    final (bg, ink, tone, headline, detail) = attempt.tooFast
        ? (
            KidColors.honeyPale,
            KidColors.honeyInk,
            ChunkyTone.honey,
            'Từ từ thôi nào!',
            'Bấm dưới 1,2 giây nên câu này tính là sai. '
                'Đáp án đúng: ${question.correctAnswerDisplay}',
          )
        : attempt.firstTryCorrect
        ? (
            KidColors.leafPale,
            const Color(0xFF0B5535),
            ChunkyTone.leaf,
            'Chính xác!',
            '${question.item.enText} — ${question.item.viMeaning}',
          )
        : (
            KidColors.coralPale,
            const Color(0xFF842519),
            ChunkyTone.coral,
            'Chưa đúng rồi!',
            'Đáp án đúng: ${question.correctAnswerDisplay}',
          );
    final isLast = _currentIndex + 1 >= widget.questions.length;

    return Container(
      key: const Key('quiz_feedback_banner'),
      color: bg,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(headline, style: KidType.display(23, color: ink)),
                        Text(
                          detail,
                          style: KidType.body(
                            16,
                            color: ink,
                            weight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Nghe lại từ này',
                    iconSize: 30,
                    onPressed: _playCurrentAudio,
                    icon: Icon(Icons.volume_up_rounded, color: ink),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              ChunkyButton.label(
                key: const Key('quiz_next_button'),
                onPressed: _goToNext,
                tone: tone,
                label: isLast ? 'Xem kết quả' : 'Câu tiếp theo',
                fontSize: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSummary() {
    if (_settling) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Bear(mood: BearMood.thinking, size: 140),
              const SizedBox(height: 16),
              Text(
                'Đang tính điểm và cộng phút vào ví...',
                style: KidType.display(20),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              const CircularProgressIndicator(),
            ],
          ),
        ),
      );
    }

    final settlement = _settlement;
    if (_settlementError != null || settlement == null) {
      return _buildSummaryLayout(
        isDay: false,
        mood: BearMood.thinking,
        stars: null,
        headline: 'Không lưu được kết quả',
        bodyKey: const Key('summary_error_text'),
        body: _settlementError ?? 'Đã xảy ra lỗi không xác định.',
        retry: ChunkyButton.label(
          key: const Key('summary_retry_settle_button'),
          onPressed: _settleReward,
          icon: Icons.refresh_rounded,
          label: 'Thử lại',
        ),
      );
    }

    final decision = settlement.decision;
    final policy = widget.repository.rewardPolicy;
    final isRetryableWalletError =
        settlement.walletError && settlement.canRetryCredit;
    final isLedgerSyncError =
        settlement.walletError && !settlement.canRetryCredit;
    final walletLabel = settlement.updatedGuardState?.remainingLabel;

    final weekTest = widget.weekTest;
    if (weekTest != null && !settlement.walletError) {
      return _buildTestSummary(weekTest, settlement);
    }

    return _buildSummaryLayout(
      isDay: !isRetryableWalletError,
      mood: isRetryableWalletError
          ? BearMood.thinking
          : decision.passed
          ? BearMood.cheer
          : BearMood.happy,
      stars: policy.starsFor(
        firstTryCorrect: decision.firstTryCorrect,
        totalQuestions: decision.totalQuestions,
      ),
      celebrate: settlement.creditedSeconds > 0,
      headline: isRetryableWalletError
          ? 'Chưa cộng được phút'
          : '+${RewardPolicy.formatDurationVi(settlement.creditedSeconds)}',
      headlineKey: const Key('summary_reward_text'),
      bodyKey: const Key('summary_reason_text'),
      body: isRetryableWalletError
          ? 'Không cộng được phút vào ví phút của máy. Phiên học chưa được ghi là đã cộng; bé có thể bấm "Thử cộng lại".'
          : isLedgerSyncError
          ? settlement.walletErrorMessage ?? 'Ví đã được cộng phút nhưng không lưu được sổ cái cục bộ. Không cộng lại để tránh trùng.'
          : decision.explanationVi(),
      walletLabel: isRetryableWalletError ? null : walletLabel,
      retry: isRetryableWalletError
          ? ChunkyButton.label(
              key: const Key('summary_retry_credit_button'),
              onPressed: _settleReward,
              icon: Icons.refresh_rounded,
              label: 'Thử cộng lại',
            )
          : null,
    );
  }

  /// Kết quả bài kiểm tra cuối tuần: nói trước hết là đã qua hay chưa.
  Widget _buildTestSummary(
    WeekTestInfo info,
    SessionSettlementResult settlement,
  ) {
    final decision = settlement.decision;
    final policy = widget.repository.rewardPolicy;
    final required = policy.requiredCorrectFor(decision.totalQuestions);
    final next = info.unlocksWeekNumber;
    final earned =
        '+${RewardPolicy.formatDurationVi(settlement.creditedSeconds)}';
    // Làm lại trong ngày được ít phút hơn: nói rõ để bé không thắc mắc.
    final repeatNote = switch (decision.reason) {
      RewardReason.reducedByRepeat =>
        ' Làm lại lần 2 trong ngày nên được 30% số phút.',
      RewardReason.repeatLimitReached =>
        ' Từ lần thứ 3 trong ngày không được thêm phút.',
      _ => '',
    };

    return _buildSummaryLayout(
      isDay: true,
      mood: decision.passed ? BearMood.cheer : BearMood.thinking,
      stars: policy.starsFor(
        firstTryCorrect: decision.firstTryCorrect,
        totalQuestions: decision.totalQuestions,
      ),
      celebrate: decision.passed,
      headline: !decision.passed
          ? 'Chưa qua, cố thêm nhé!'
          : next != null
          ? 'Mở khóa Tuần $next!'
          : info.isLastWeek
          ? 'Học xong Lớp ${info.grade}!'
          : 'Qua bài kiểm tra!',
      headlineKey: const Key('summary_reward_text'),
      bodyKey: const Key('summary_reason_text'),
      body: decision.passed
          ? 'Giỏi lắm! Cần đúng $required câu, bé đúng '
                '${decision.firstTryCorrect} câu.$repeatNote'
          : 'Cần đúng $required câu để qua. Bé ôn lại các từ sai rồi làm lại, '
                'lúc nào cũng được.$repeatNote',
      earnedLabel: earned,
      walletLabel: settlement.updatedGuardState?.remainingLabel,
      actions: [
        if (!decision.passed) ...[
          ChunkyButton.label(
            key: const Key('summary_review_words_button'),
            onPressed: () => Navigator.of(context).pop(QuizExit.reviewWords),
            tone: ChunkyTone.coral,
            label: 'Ôn từ hay sai',
            fontSize: 20,
          ),
          ChunkyButton.label(
            key: const Key('summary_retry_test_button'),
            onPressed: () => Navigator.of(context).pop(QuizExit.retryTest),
            label: 'Làm lại bài kiểm tra',
            fontSize: 20,
          ),
        ] else if (next != null)
          ChunkyButton.label(
            key: const Key('summary_next_week_button'),
            onPressed: () => Navigator.of(context).pop(QuizExit.nextWeek),
            label: 'Vào Tuần $next',
            fontSize: 20,
          ),
      ],
    );
  }

  Widget _buildSummaryLayout({
    required bool isDay,
    required BearMood mood,
    required int? stars,
    required String headline,
    Key? headlineKey,
    required String body,
    required Key bodyKey,
    String? walletLabel,
    String? earnedLabel,
    bool celebrate = false,
    Widget? retry,
    List<Widget> actions = const [],
  }) {
    final total = _attempts.length;
    final correct = _attempts.where((a) => a.firstTryCorrect).length;
    final fastCount = _attempts.where((a) => a.tooFast).length;
    final ink = isDay ? KidColors.ink : Colors.white;

    return Stack(
      children: [
        SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ForestScene(
                isDay: isDay,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                  child: Column(
                    children: [
                      PopIn(
                        from: 0.5,
                        child: Text(
                          headline,
                          key: headlineKey,
                          textAlign: TextAlign.center,
                          style: KidType.display(
                            headline.startsWith('+') ? 56 : 30,
                            color: ink,
                            weight: 800,
                          ),
                        ),
                      ),
                      if (stars != null) _BigStars(stars: stars),
                      const SizedBox(height: 4),
                      Text(
                        'Đúng ngay lần đầu: $correct / $total câu',
                        key: const Key('summary_score_text'),
                        textAlign: TextAlign.center,
                        style: KidType.body(
                          17,
                          color: ink,
                          weight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 10),
                      PopIn(child: Bear(mood: mood, size: 168)),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    KidPanel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(body, key: bodyKey, style: KidType.body(16)),
                          if (fastCount > 0) ...[
                            const SizedBox(height: 6),
                            Text(
                              'Có $fastCount câu bấm dưới 1,2 giây (tính là sai).',
                              style: KidType.body(14, color: KidColors.inkSoft),
                            ),
                          ],
                          if (earnedLabel != null) ...[
                            const SizedBox(height: 8),
                            Text(
                              earnedLabel,
                              key: const Key('summary_earned_text'),
                              style: KidType.display(
                                26,
                                color: KidColors.leafDeep,
                              ),
                            ),
                          ],
                          if (walletLabel != null) ...[
                            const SizedBox(height: 8),
                            Text(
                              'Ví hiện có: $walletLabel',
                              style: KidType.display(
                                20,
                                color: KidColors.leafDeep,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    // Nút làm tiếp đứng trước danh sách từ, kẻo sai nhiều từ
                    // thì bé phải cuộn mới thấy nút.
                    for (final action in actions) ...[
                      const SizedBox(height: 12),
                      action,
                    ],
                    ..._buildWordsToReview(),
                    const SizedBox(height: 18),
                    if (retry != null) ...[retry, const SizedBox(height: 12)],
                    ChunkyButton.label(
                      onPressed: () =>
                          Navigator.of(context).pop(QuizExit.chooseLesson),
                      tone: retry == null && actions.isEmpty
                          ? ChunkyTone.honey
                          : ChunkyTone.plain,
                      label: 'Chọn bài khác',
                      fontSize: 20,
                    ),
                    const SizedBox(height: 12),
                    ChunkyButton.label(
                      onPressed: () =>
                          Navigator.of(context)
                              .popUntil(ModalRoute.withName(Routes.home)),
                      tone: ChunkyTone.plain,
                      label: 'Về màn hình chính',
                      fontSize: 18,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (celebrate) const Positioned.fill(child: HoneyConfetti()),
      ],
    );
  }

  /// Các từ trả lời chưa đúng, chạm để nghe lại.
  List<Widget> _buildWordsToReview() {
    final wrongIds = {
      for (final a in _attempts)
        if (!a.firstTryCorrect) a.itemId,
    };
    final itemById = {for (final q in widget.questions) q.item.id: q.item};
    final items = [for (final id in wrongIds) ?itemById[id]];
    if (items.isEmpty) return const [];
    return [
      const SizedBox(height: 16),
      Text('Từ cần nghe lại', style: KidType.display(19)),
      const SizedBox(height: 6),
      for (final item in items)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: ChunkyButton(
            tone: ChunkyTone.plain,
            minHeight: 52,
            onPressed: () => unawaited(
              widget.audioPlayer.playItem(
                localAudioPath: item.audioPath,
                fallbackEnglishText: item.enText,
              ),
            ),
            child: Row(
              children: [
                const Icon(Icons.volume_up_rounded, color: KidColors.leafDeep),
                const SizedBox(width: 12),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      text: item.enText,
                      children: [
                        TextSpan(
                          text: '  ${item.viMeaning}',
                          style: KidType.body(15, color: KidColors.inkSoft),
                        ),
                      ],
                    ),
                  ),
                ),
                if ((_wrongCounts[item.id] ?? 0) > 1)
                  Text(
                    'sai ${_wrongCounts[item.id]} lần',
                    style: KidType.body(
                      14,
                      color: KidColors.coralDeep,
                      weight: FontWeight.w600,
                    ),
                  ),
              ],
            ),
          ),
        ),
    ];
  }
}

class _LetterTile extends StatelessWidget {
  const _LetterTile({
    super.key,
    required this.text,
    required this.onPressed,
    this.tone = ChunkyTone.plain,
    this.used = false,
  });

  final String text;
  final VoidCallback? onPressed;
  final ChunkyTone tone;
  final bool used;

  @override
  Widget build(BuildContext context) => Opacity(
    opacity: used ? 0.3 : 1,
    child: ChunkyButton(
      onPressed: onPressed,
      tone: tone,
      dimWhenDisabled: false,
      minHeight: 54,
      minWidth: 48,
      radius: 14,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      child: Text(text, style: const TextStyle(fontSize: 24)),
    ),
  );
}

class _BigStars extends StatelessWidget {
  const _BigStars({required this.stars});

  final int stars;

  @override
  Widget build(BuildContext context) => Semantics(
    label: '$stars trên 3 sao',
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 0; i < 3; i++)
          Padding(
            padding: EdgeInsets.fromLTRB(
              4,
              i == 1 ? 0 : 10,
              4,
              i == 1 ? 10 : 0,
            ),
            child: HoneyCell(
              size: 54,
              fill: i < stars ? 1 : 0,
              emptyColor: const Color(0x66FFFFFF),
              edgeColor: i < stars ? KidColors.honeyDeep : Colors.white,
              child: Icon(
                Icons.star_rounded,
                size: 32,
                color: i < stars ? Colors.white : const Color(0x99FFFFFF),
              ),
            ),
          ),
      ],
    ),
  );
}
