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

  Future<void> _startLesson(StudyLesson lesson) async {
    final repo = _repository;
    if (repo == null || _launchingSession) return;
    _launchingSession = true;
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
      await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          settings: const RouteSettings(name: Routes.quizSession),
          builder: (_) => QuizSessionScreen(
            lesson: lesson,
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
    // Bài tiếp theo: bài đầu tiên chưa từng đạt (dưới 2 sao).
    final nextIndex = lessons.indexWhere(
      (l) => (catalog.bestStars[l.id] ?? 0) < 2,
    );
    final earnedStars = lessons.fold<int>(
      0,
      (sum, l) => sum + (catalog.bestStars[l.id] ?? 0),
    );
    if (nextIndex > 0) _scrollToNextLessonOnce(catalog.selectedGrade);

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
                if (catalog.wrongBookCountInGrade > 0) ...[
                  _buildWrongBookPanel(catalog),
                  const SizedBox(height: 8),
                ],
                for (var i = 0; i < lessons.length; i++)
                  _LessonStop(
                    key: i == nextIndex ? _nextLessonKey : null,
                    lesson: lessons[i],
                    index: i,
                    count: lessons.length,
                    stars: catalog.bestStars[lessons[i].id] ?? 0,
                    isNext: i == nextIndex,
                    priorCompletionsToday:
                        catalog.todayCompletionCounts[lessons[i].id] ?? 0,
                    policy: policy,
                    onTap: () => _startLesson(lessons[i]),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildWrongBookPanel(LessonCatalogSnapshot catalog) {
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
                      'Sổ câu sai: ${catalog.wrongBookCountInGrade} từ cần ôn',
                      style: KidType.display(18),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Đúng ngay lần đầu ở 2 phiên liên tiếp để đưa từ ra khỏi sổ.',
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
            label: 'Ôn sổ câu sai ngay',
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
