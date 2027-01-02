import 'dart:async';
import 'dart:math';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/audio/lesson_audio_player.dart';
import '../../core/content/lesson_planner.dart';
import '../../core/guard/guard_bridge.dart';
import '../../core/guard/guard_state.dart';
import '../../core/learning/learning_repository.dart';
import '../../core/learning/quiz_generator.dart';
import '../../core/parent/parent_bridge.dart';
import '../../core/policy/reward_policy.dart';
import '../kid_ui/bear.dart';
import '../kid_ui/kid_theme.dart';
import '../kid_ui/scene.dart';
import 'quiz_session_screen.dart';

/// Màn hình chọn lớp và chọn bài học (route `/quiz`).
class QuizScreen extends StatefulWidget {
  const QuizScreen({
    super.key,
    required this.guard,
    this.parent,
    this.repository,
    this.repositoryLoader,
    this.audioPlayer,
    this.now,
    this.random,
  });

  final GuardBridge guard;
  final ParentBridge? parent;
  final LearningRepository? repository;
  final Future<LearningRepository> Function()? repositoryLoader;
  final LessonAudioPlayer? audioPlayer;
  final DateTime Function()? now;
  final Random? random;

  @override
  State<QuizScreen> createState() => _QuizScreenState();
}

class _QuizScreenState extends State<QuizScreen> {
  LearningRepository? _repository;
  late final LessonAudioPlayer _audioPlayer;
  bool _ownsAudioPlayer = false;
  late final Stream<GuardState> _guardStream = widget.guard.watchState();

  LessonCatalogSnapshot? _catalog;
  bool _loading = true;
  bool _launchingSession = false;
  final _nextLessonKey = GlobalKey();
  int? _scrolledGrade;

  /// Các tuần bé đã bấm để mở ra hoặc thu lại, khác với mặc định.
  final _toggledWeekIds = <String>{};
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    if (widget.audioPlayer != null) {
      _audioPlayer = widget.audioPlayer!;
    } else {
      _audioPlayer = DefaultLessonAudioPlayer();
      _ownsAudioPlayer = true;
    }
    unawaited(_loadInitial());
  }

  @override
  void dispose() {
    if (_ownsAudioPlayer) {
      unawaited(_audioPlayer.dispose());
    }
    super.dispose();
  }

  Future<void> _loadInitial() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _errorMessage = null;
      });
    }
    try {
      if (widget.repository != null) {
        _repository = widget.repository;
      } else if (widget.repositoryLoader != null) {
        _repository = await widget.repositoryLoader!();
      } else {
        _repository = await LearningRepository.openDefault(now: widget.now);
      }

      if (!_repository!.isInitialized) {
        await _repository!.initialize();
      }
      await _refreshCatalog();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _catalog = null;
        _errorMessage = 'Không thể mở dữ liệu bài học: $error';
      });
    }
  }

  Future<void> _refreshCatalog({int? gradeOverride}) async {
    final repo = _repository;
    if (repo == null) return;
    String? guardDayOverride;
    try {
      final state = await widget.guard.getState();
      if (state.lastResetDate.isNotEmpty) {
        guardDayOverride = state.lastResetDate;
      }
    } catch (_) {
      // Dự phòng tính ngày 05:00 theo đồng hồ máy nếu kênh Kotlin chưa sẵn sàng.
    }

    try {
      final snapshot = await repo.loadCatalogSnapshot(
        gradeOverride: gradeOverride,
        guardDayOverride: guardDayOverride,
      );
      if (!mounted) return;
      setState(() {
        _catalog = snapshot;
        _loading = false;
        _errorMessage = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _errorMessage = 'Không tải được danh sách bài học: $error';
      });
    }
  }

  Future<void> _selectGrade(int grade) async {
    final repo = _repository;
    if (repo == null) return;
    await repo.setSelectedGrade(grade);
    await _refreshCatalog(gradeOverride: grade);
  }

  Future<void> _startLesson(
    StudyLesson lesson, {
    WeekProgress? testedWeek,
  }) async {
    final repo = _repository;
    if (repo == null || _launchingSession) return;
    _launchingSession = true;
    QuizExit? exit;
    try {
      final sessionItems = await repo.prepareSessionItems(lesson);
      if (sessionItems.isEmpty) return;

      final generator = QuizGenerator(random: widget.random);
      final questions = generator.generateSession(
        sessionItems: sessionItems,
        distractorPool: repo.allItems,
      );
      final sessionId = repo.generateSessionId(
        lesson.id,
        random: widget.random,
      );

      if (!mounted) return;
      exit = await Navigator.of(context).push<QuizExit>(
        MaterialPageRoute(
          settings: const RouteSettings(name: Routes.quizSession),
          builder: (_) => QuizSessionScreen(
            lesson: lesson,
            weekTest: testedWeek == null ? null : _weekTestInfo(testedWeek),
            questions: questions,
            sessionId: sessionId,
            repository: repo,
            guard: widget.guard,
            parent: widget.parent,
            audioPlayer: _audioPlayer,
            now: widget.now,
          ),
        ),
      );
      if (mounted) {
        await _refreshCatalog(gradeOverride: _catalog?.selectedGrade);
      }
    } finally {
      _launchingSession = false;
    }
    if (!mounted) return;
    switch (exit) {
      case QuizExit.reviewWords:
        await _startWrongBookReview(lesson.grade);
      case QuizExit.retryTest when testedWeek != null:
        await _startWeeklyTest(testedWeek);
      case QuizExit.nextWeek:
        setState(() => _scrolledGrade = null);
      case _:
        break;
    }
  }

  WeekTestInfo _weekTestInfo(WeekProgress progress) {
    final number = progress.week.number;
    final weeks = _catalog?.weeks ?? const <WeekProgress>[];
    final next = number < weeks.length ? weeks[number] : null;
    return WeekTestInfo(
      weekNumber: number,
      grade: progress.week.grade,
      // Tuần sau đã mở sẵn (thi lại cho vui) thì không báo "mở khóa" lần nữa.
      unlocksWeekNumber: next == null || next.unlocked
          ? null
          : next.week.number,
      isLastWeek: next == null,
    );
  }

  Future<void> _startWeeklyTest(WeekProgress progress) async {
    final repo = _repository;
    if (repo == null) return;
    final test = await repo.buildWeeklyTest(progress, random: widget.random);
    if (test == null) return;
    await _startLesson(test, testedWeek: progress);
  }

  Future<void> _startWrongBookReview(int grade) async {
    final repo = _repository;
    if (repo == null) return;
    final lesson = await repo.buildWrongBookLesson(grade);
    if (lesson == null) return;
    await _startLesson(lesson);
  }

  /// Cuộn tới bài tiếp theo một lần mỗi khi mở màn hình hoặc đổi lớp.
  void _scrollToNextLessonOnce(int grade) {
    if (_scrolledGrade == grade) return;
    _scrolledGrade = grade;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _nextLessonKey.currentContext;
      if (target == null || !target.mounted) return;
      unawaited(Scrollable.ensureVisible(target, alignment: 0.35));
    });
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: kidThemeData,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Đường mật ong'),
          actions: [
            StreamBuilder<GuardState>(
              stream: _guardStream,
              builder: (context, snapshot) {
                final state = snapshot.data;
                return Padding(
                  padding: const EdgeInsets.only(right: 16),
                  child: Row(
                    children: [
                      HoneyJar(
                        size: 30,
                        level:
                            (state?.remainingSeconds ?? 0) /
                            honeyJarFullSeconds,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        state?.remainingLabel ?? '--:--',
                        style: KidType.display(20),
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
        body: SafeArea(child: _buildBody()),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const _BearMessage(
        mood: BearMood.thinking,
        title: 'Đang chuẩn bị bài học...',
        footer: CircularProgressIndicator(),
      );
    }

    if (_errorMessage != null) {
      return _BearMessage(
        mood: BearMood.thinking,
        title: 'Chưa mở được bài học',
        detail: _errorMessage,
        footer: ChunkyButton.label(onPressed: _loadInitial, label: 'Thử lại'),
      );
    }

    final catalog = _catalog;
    if (catalog == null || !catalog.hasLessons) {
      return _buildNoPackagesView(
        allUnitsDisabled: catalog?.hasAnyUnitsInDb ?? false,
      );
    }

    final lessons = catalog.currentGradeLessons;
    final policy = _repository?.rewardPolicy ?? const RewardPolicy();
    final currentWeek = catalog.weeks
        .where((w) => w.unlocked && !w.passed)
        .firstOrNull;
    final nextLessonId = currentWeek == null
        ? null
        : _nextLessonId(catalog, currentWeek);
    final earnedStars = lessons.fold<int>(
      0,
      (sum, l) => sum + (catalog.bestStars[l.id] ?? 0),
    );
    if (currentWeek != null &&
        nextLessonId != catalog.weeks.first.week.lessons.first.id) {
      _scrollToNextLessonOnce(catalog.selectedGrade);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Chọn lớp',
                  style: KidType.body(15, weight: FontWeight.w600),
                ),
              ),
              const Icon(Icons.star_rounded, color: KidColors.honeyDeep),
              const SizedBox(width: 4),
              Text(
                '$earnedStars/${lessons.length * 3}',
                style: KidType.display(18),
              ),
            ],
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              for (final grade in catalog.availableGrades)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Semantics(
                    selected: catalog.selectedGrade == grade,
                    child: ChunkyButton(
                      key: Key('grade_chip_$grade'),
                      onPressed: () => _selectGrade(grade),
                      tone: catalog.selectedGrade == grade
                          ? ChunkyTone.leaf
                          : ChunkyTone.plain,
                      minHeight: 48,
                      radius: 14,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      child: Text(
                        'Lớp $grade',
                        style: const TextStyle(fontSize: 17),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: SingleChildScrollView(
            key: ValueKey(catalog.selectedGrade),
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (catalog.troubleWords.isNotEmpty) ...[
                  _buildTroublePanel(catalog),
                  const SizedBox(height: 12),
                ],
                for (final progress in catalog.weeks) ...[
                  ..._buildWeek(
                    catalog: catalog,
                    progress: progress,
                    isCurrent: identical(progress, currentWeek),
                    nextLessonId: nextLessonId,
                    policy: policy,
                  ),
                  const SizedBox(height: 12),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// Bài nên học tiếp: bài chưa học bao giờ, rồi tới bài hôm nay chưa học.
  /// Khi bài kiểm tra đã mở thì không chỉ vào bài nào nữa.
  String? _nextLessonId(LessonCatalogSnapshot catalog, WeekProgress progress) {
    if (progress.testOpen) return null;
    final lessons = progress.week.lessons;
    final next =
        lessons
            .where((l) => !progress.studiedLessonIds.contains(l.id))
            .firstOrNull ??
        lessons
            .where((l) => (catalog.todayCompletionCounts[l.id] ?? 0) == 0)
            .firstOrNull;
    return next?.id;
  }

  List<Widget> _buildWeek({
    required LessonCatalogSnapshot catalog,
    required WeekProgress progress,
    required bool isCurrent,
    required String? nextLessonId,
    required RewardPolicy policy,
  }) {
    final week = progress.week;
    final openLessons = week.lessons.where(progress.isLessonOpen).toList();
    final canToggle = !isCurrent && openLessons.isNotEmpty;
    final expanded = isCurrent || _toggledWeekIds.contains(week.id);

    return [
      _WeekHeader(
        key: Key('week_header_${week.number}'),
        progress: progress,
        isCurrent: isCurrent,
        expanded: expanded,
        maxDailySeconds: week.wordCount * policy.secondsPerCorrect,
        onTap: canToggle
            ? () => setState(() {
                if (!_toggledWeekIds.remove(week.id)) {
                  _toggledWeekIds.add(week.id);
                }
              })
            : null,
      ),
      if (expanded) ...[
        for (var i = 0; i < openLessons.length; i++)
          _LessonStop(
            key: openLessons[i].id == nextLessonId ? _nextLessonKey : null,
            lesson: openLessons[i],
            index: i,
            count: openLessons.length,
            stars: catalog.bestStars[openLessons[i].id] ?? 0,
            isNext: openLessons[i].id == nextLessonId,
            priorCompletionsToday:
                catalog.todayCompletionCounts[openLessons[i].id] ?? 0,
            policy: policy,
            onTap: () => _startLesson(openLessons[i]),
          ),
        if (progress.unlocked) ...[
          const SizedBox(height: 4),
          KeyedSubtree(
            key: isCurrent && progress.testOpen ? _nextLessonKey : null,
            child: _buildTestPanel(progress, policy),
          ),
        ],
      ],
    ];
  }

  Widget _buildTestPanel(WeekProgress progress, RewardPolicy policy) {
    final week = progress.week;
    final wordCount = {
      for (final lesson in week.lessons)
        for (final item in lesson.items) item.id,
    }.length;
    final total = math.min(
      _repository?.weekPolicy.testQuestionCount ?? wordCount,
      wordCount,
    );
    final required = policy.requiredCorrectFor(total);
    final lessonsLeft = week.lessons.length - progress.studiedLessonIds.length;
    final daysLeft = progress.requiredStudyDays - progress.studyDays;
    final open = progress.testOpen;
    final missing = [
      if (lessonsLeft > 0) 'học thêm $lessonsLeft bài mới',
      if (daysLeft > 0) 'học thêm $daysLeft ngày',
    ].join(' và ');

    return KidPanel(
      key: Key('week_test_${week.number}'),
      color: open ? KidColors.honeyPale : KidColors.card,
      edge: open ? KidColors.honeyDeep : KidColors.cardEdge,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              HoneyCell(
                size: 64,
                fill: progress.passed ? 1 : 0,
                emptyColor: KidColors.card,
                edgeColor: open ? KidColors.honeyDeep : const Color(0xFFA9CAD2),
                child: Icon(
                  progress.passed
                      ? Icons.check_rounded
                      : open
                      ? Icons.edit_rounded
                      : Icons.lock_rounded,
                  color: open ? KidColors.ink : KidColors.inkSoft,
                  size: 30,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Kiểm tra cuối tuần', style: KidType.display(19)),
                    Text(
                      open
                          ? 'Đúng $required/$total câu là qua.'
                          : 'Bé $missing để mở. '
                                'Đúng $required/$total câu là qua.',
                      style: KidType.body(14, color: KidColors.inkSoft),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (open) ...[
            const SizedBox(height: 12),
            ChunkyButton.label(
              key: Key('week_test_button_${week.number}'),
              onPressed: () => _startWeeklyTest(progress),
              tone: progress.passed ? ChunkyTone.plain : ChunkyTone.honey,
              label: progress.passed ? 'Làm lại cho vui' : 'Làm bài kiểm tra',
              fontSize: 18,
              minHeight: 52,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildTroublePanel(LessonCatalogSnapshot catalog) {
    final words = catalog.troubleWords;
    return KidPanel(
      color: KidColors.coralPale,
      edge: const Color(0xFFF3B4A9),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Bear(mood: BearMood.thinking, size: 64),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Từ hay sai: ${words.length} từ cần ôn',
                      style: KidType.display(18),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      [
                        for (final word in words.take(3))
                          word.wrongCount > 1
                              ? '${word.item.enText} (sai ${word.wrongCount} lần)'
                              : word.item.enText,
                      ].join(', '),
                      style: KidType.body(14),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ChunkyButton.label(
            key: const Key('wrong_book_review_button'),
            onPressed: () => _startWrongBookReview(catalog.selectedGrade),
            tone: ChunkyTone.coral,
            label: 'Ôn từ hay sai',
            fontSize: 18,
            minHeight: 52,
          ),
        ],
      ),
    );
  }

  Widget _buildNoPackagesView({required bool allUnitsDisabled}) {
    return _BearMessage(
      mood: BearMood.sleepy,
      title: allUnitsDisabled
          ? 'Phụ huynh chưa bật Unit nào'
          : 'Chưa có gói bài học',
      detail: allUnitsDisabled
          ? 'Hãy nhờ phụ huynh mở khu vực Phụ huynh và bật ít nhất một Unit (tối thiểu 6 từ trong một lớp).'
          : 'Ứng dụng chưa có gói gs1.zip đến gs5.zip. '
                'Hãy nhập gói bài học trong khu vực Phụ huynh hoặc chép vào app/assets/lessons/.',
      footer: Navigator.canPop(context)
          ? ChunkyButton.label(
              onPressed: () => Navigator.of(context).pop(),
              label: 'Quay lại',
            )
          : null,
    );
  }
}

/// Gấu kèm thông báo giữa màn hình (đang tải, lỗi, chưa có bài).
class _BearMessage extends StatelessWidget {
  const _BearMessage({
    required this.mood,
    required this.title,
    this.detail,
    this.footer,
  });

  final BearMood mood;
  final String title;
  final String? detail;
  final Widget? footer;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Bear(mood: mood, size: 150),
          const SizedBox(height: 16),
          Text(title, style: KidType.display(24), textAlign: TextAlign.center),
          if (detail != null) ...[
            const SizedBox(height: 8),
            Text(
              detail!,
              textAlign: TextAlign.center,
              style: KidType.body(16, color: KidColors.inkSoft),
            ),
          ],
          if (footer != null) ...[const SizedBox(height: 20), footer!],
        ],
      ),
    ),
  );
}

/// Thẻ đầu mỗi tuần: đang học, đã qua kiểm tra, hoặc còn khóa.
class _WeekHeader extends StatelessWidget {
  const _WeekHeader({
    super.key,
    required this.progress,
    required this.isCurrent,
    required this.expanded,
    required this.maxDailySeconds,
    required this.onTap,
  });

  final WeekProgress progress;
  final bool isCurrent;
  final bool expanded;
  final int maxDailySeconds;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final week = progress.week;
    final score = progress.bestPassedScore;
    final studied = progress.studiedLessonIds.length;
    final (color, edge) = isCurrent
        ? (KidColors.honeyPale, KidColors.honeyDeep)
        : progress.passed
        ? (KidColors.leafPale, KidColors.leaf)
        : (const Color(0xFFEEF4F5), KidColors.cardEdge);
    final detail = isCurrent
        ? 'Học $studied/${week.lessons.length} bài. Mỗi ngày kiếm được tới '
              '${RewardPolicy.formatDurationVi(maxDailySeconds)}.'
        : progress.passed
        ? score == null
              ? 'Đã qua kiểm tra'
              : 'Đã qua kiểm tra, đúng ${score.correct}/${score.total} câu'
        : 'Qua kiểm tra Tuần ${week.number - 1} để mở'
              '${studied > 0 ? '. Có $studied bài đã học từ trước' : ''}';

    return Semantics(
      button: onTap != null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: KidPanel(
          color: color,
          edge: edge,
          padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Tuần ${week.number}', style: KidType.display(21)),
                    Text(
                      detail,
                      style: KidType.body(14, color: KidColors.inkSoft),
                    ),
                    if (isCurrent) ...[
                      const SizedBox(height: 8),
                      _buildStudyDays(),
                    ],
                  ],
                ),
              ),
              if (!isCurrent) ...[
                const SizedBox(width: 8),
                if (!progress.unlocked)
                  const Icon(Icons.lock_rounded, color: KidColors.inkSoft),
                if (onTap != null)
                  Icon(
                    expanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    color: KidColors.ink,
                    size: 30,
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStudyDays() {
    final needed = progress.requiredStudyDays;
    final done = math.min(progress.studyDays, needed);
    return Wrap(
      spacing: 5,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (var day = 1; day <= needed; day++)
          HoneyCell(
            size: 30,
            fill: day <= done ? 1 : 0,
            emptyColor: KidColors.card,
            edgeColor: KidColors.honeyDeep,
            child: day <= done
                ? const Icon(Icons.check_rounded, size: 16)
                : Text('$day', style: KidType.display(14)),
          ),
        const SizedBox(width: 2),
        Text(
          'Học $done/$needed ngày',
          style: KidType.body(14, weight: FontWeight.w600),
        ),
      ],
    );
  }
}

/// Một chặng trên đường mật ong: ô tổ ong nối với chặng trước và sau.
class _LessonStop extends StatelessWidget {
  const _LessonStop({
    super.key,
    required this.lesson,
    required this.index,
    required this.count,
    required this.stars,
    required this.isNext,
    required this.priorCompletionsToday,
    required this.policy,
    required this.onTap,
  });

  final StudyLesson lesson;
  final int index;
  final int count;
  final int stars;
  final bool isNext;
  final int priorCompletionsToday;
  final RewardPolicy policy;
  final VoidCallback onTap;

  static const _cell = 68.0;

  static double _offsetOf(int i) => 26 + 26 * math.sin(i * math.pi / 3);

  @override
  Widget build(BuildContext context) {
    final secondsPerCorrect = policy.rewardSecondsFor(
      correct: 1,
      priorCompletionsToday: priorCompletionsToday,
    );
    final rewardLabel = secondsPerCorrect > 0
        ? '+${RewardPolicy.formatDurationVi(secondsPerCorrect)} mỗi câu đúng'
        : '+0 phút (ôn tập)';
    final passed = stars >= 2;
    final offset = _offsetOf(index);

    return CustomPaint(
      painter: _TrailPainter(
        previous: index == 0 ? null : _offsetOf(index - 1) + _cell * 0.45,
        current: offset + _cell * 0.45,
        next: index == count - 1 ? null : _offsetOf(index + 1) + _cell * 0.45,
      ),
      child: Semantics(
        button: true,
        child: GestureDetector(
          key: Key('lesson_card_${lesson.id}'),
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.only(left: offset, top: 10, bottom: 10),
            child: Row(
              children: [
                HoneyCell(
                  size: _cell,
                  fill: passed ? 1 : 0,
                  emptyColor: isNext ? KidColors.leafDeep : KidColors.card,
                  edgeColor: passed
                      ? KidColors.honeyDeep
                      : isNext
                      ? const Color(0xFF0B5535)
                      : const Color(0xFFA9CAD2),
                  child: isNext
                      ? const Icon(
                          Icons.play_arrow_rounded,
                          color: Colors.white,
                          size: 38,
                        )
                      : Text(
                          '${lesson.indexInGrade}',
                          style: KidType.display(24),
                        ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                    decoration: BoxDecoration(
                      color: KidColors.card,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: isNext ? KidColors.leafDeep : KidColors.cardEdge,
                        width: isNext ? 3 : 2,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(lesson.title, style: KidType.display(17)),
                        const SizedBox(height: 2),
                        Text(
                          lesson.subtitle,
                          style: KidType.body(13, color: KidColors.inkSoft),
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 10,
                          runSpacing: 2,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (stars > 0) StarRow(stars: stars, size: 20),
                            Text(
                              rewardLabel,
                              style: KidType.display(
                                16,
                                color: secondsPerCorrect > 0
                                    ? KidColors.leafDeep
                                    : KidColors.inkSoft,
                              ),
                            ),
                            if (priorCompletionsToday > 0)
                              Text(
                                'Hôm nay học $priorCompletionsToday lần',
                                style: KidType.body(
                                  13,
                                  color: KidColors.inkSoft,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TrailPainter extends CustomPainter {
  const _TrailPainter({
    required this.previous,
    required this.current,
    required this.next,
  });

  final double? previous;
  final double current;
  final double? next;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = KidColors.honey
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10;
    final mid = size.height / 2;
    void half(double other, double edgeY) => canvas.drawPath(
      Path()
        ..moveTo(current, mid)
        ..quadraticBezierTo(
          current,
          edgeY + (mid - edgeY) * 0.4,
          (current + other) / 2,
          edgeY,
        ),
      paint,
    );
    if (previous != null) half(previous!, 0);
    if (next != null) half(next!, size.height);
  }

  @override
  bool shouldRepaint(_TrailPainter old) =>
      old.previous != previous || old.current != current || old.next != next;
}
