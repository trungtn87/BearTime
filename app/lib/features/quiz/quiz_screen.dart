import 'dart:async';
import 'dart:math';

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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Học bài'),
        actions: [
          StreamBuilder<GuardState>(
            stream: _guardStream,
            builder: (context, snapshot) {
              final label = snapshot.data?.remainingLabel ?? '--:--';
              return Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Chip(
                  avatar: const Icon(Icons.timer_outlined, size: 18),
                  label: Text(
                    label,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              );
            },
          ),
        ],
      ),
      body: SafeArea(child: _buildBody(context)),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 16),
              Text(
                'Đang chuẩn bị gói bài học...',
                style: TextStyle(fontSize: 18),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    if (_errorMessage != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 48),
              const SizedBox(height: 12),
              Text(_errorMessage!, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _loadInitial,
                child: const Text('Thử lại'),
              ),
            ],
          ),
        ),
      );
    }

    final catalog = _catalog;
    if (catalog == null || !catalog.hasLessons) {
      return _buildNoPackagesView(
        context,
        allUnitsDisabled: catalog?.hasAnyUnitsInDb ?? false,
      );
    }

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final lessons = catalog.currentGradeLessons;
    final policy = _repository?.rewardPolicy ?? const RewardPolicy();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        Text(
          'Chọn lớp',
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final grade in catalog.availableGrades)
              ChoiceChip(
                key: Key('grade_chip_$grade'),
                label: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 4,
                  ),
                  child: Text(
                    'Lớp $grade',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                selected: catalog.selectedGrade == grade,
                onSelected: (_) => _selectGrade(grade),
              ),
          ],
        ),
        const SizedBox(height: 16),
        if (catalog.wrongBookCountInGrade > 0) ...[
          Card(
            color: const Color(0xFFFFEDD5),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.auto_stories_rounded,
                        color: Color(0xFF9A3412),
                        size: 28,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Sổ câu sai: ${catalog.wrongBookCountInGrade} từ cần ôn',
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: const Color(0xFF9A3412),
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Đúng ngay lần đầu ở 2 phiên liên tiếp để đưa từ ra khỏi sổ câu sai.',
                    style: TextStyle(color: Color(0xFF7C2D12)),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: FilledButton.icon(
                      key: const Key('wrong_book_review_button'),
                      onPressed: () =>
                          _startWrongBookReview(catalog.selectedGrade),
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: const Text(
                        'Ôn sổ câu sai ngay',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
        ],
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Chọn bài (Lớp ${catalog.selectedGrade})',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            Text(
              '${lessons.length} bài',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        for (final lesson in lessons) ...[
          _LessonCard(
            lesson: lesson,
            priorPassesToday: catalog.todayPassCounts[lesson.id] ?? 0,
            policy: policy,
            onTap: () => _startLesson(lesson),
          ),
          const SizedBox(height: 10),
        ],
      ],
    );
  }

  Widget _buildNoPackagesView(
    BuildContext context, {
    required bool allUnitsDisabled,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final title = allUnitsDisabled
        ? 'Phụ huynh chưa bật Unit nào'
        : 'Chưa có gói bài học';
    final description = allUnitsDisabled
        ? 'Hãy nhờ phụ huynh mở khu vực Phụ huynh và bật ít nhất một Unit (tối thiểu 6 từ trong một lớp).'
        : 'Ứng dụng chưa có gói gs1.zip đến gs5.zip. '
              'Hãy nhập gói bài học trong khu vực Phụ huynh hoặc chép vào app/assets/lessons/.';
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              allUnitsDisabled
                  ? Icons.visibility_off_outlined
                  : Icons.menu_book_outlined,
              size: 64,
              color: colorScheme.primary,
            ),
            const SizedBox(height: 16),
            Text(
              title,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.bold,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 10),
            Text(
              description,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            if (Navigator.canPop(context)) ...[
              const SizedBox(height: 20),
              SizedBox(
                height: 52,
                child: FilledButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text(
                    'Quay lại',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _LessonCard extends StatelessWidget {
  const _LessonCard({
    required this.lesson,
    required this.priorPassesToday,
    required this.policy,
    required this.onTap,
  });

  final StudyLesson lesson;
  final int priorPassesToday;
  final RewardPolicy policy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final multiplier = policy.multiplierForPriorPasses(priorPassesToday);
    final nextSeconds = (policy.rewardSeconds * multiplier).round();
    final rewardLabel = nextSeconds > 0
        ? '+${RewardPolicy.formatDurationVi(nextSeconds)}'
        : '+0 phút (ôn tập)';

    final badgeBg = nextSeconds == policy.rewardSeconds
        ? colorScheme.primaryContainer
        : (nextSeconds > 0
              ? colorScheme.secondaryContainer
              : colorScheme.surfaceContainerHighest);
    final badgeFg = nextSeconds == policy.rewardSeconds
        ? colorScheme.onPrimaryContainer
        : (nextSeconds > 0
              ? colorScheme.onSecondaryContainer
              : colorScheme.onSurfaceVariant);

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: Key('lesson_card_${lesson.id}'),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              CircleAvatar(
                radius: 24,
                backgroundColor: colorScheme.primaryContainer,
                foregroundColor: colorScheme.onPrimaryContainer,
                child: Text(
                  '${lesson.indexInGrade}',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      lesson.title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      lesson.subtitle,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: badgeBg,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            rewardLabel,
                            style: TextStyle(
                              color: badgeFg,
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                            ),
                          ),
                        ),
                        if (priorPassesToday > 0)
                          Text(
                            'Đã đạt $priorPassesToday lần hôm nay',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.play_circle_fill_rounded,
                size: 36,
                color: colorScheme.primary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
