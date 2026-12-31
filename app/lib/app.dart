import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'core/audio/lesson_audio_player.dart';
import 'core/guard/guard_bridge.dart';
import 'core/learning/learning_repository.dart';
import 'features/home/kid_home_screen.dart';
import 'features/onboarding/onboarding_screen.dart';
import 'features/parent/parent_screen.dart';
import 'features/quiz/quiz_screen.dart';

abstract final class Routes {
  static const home = '/';
  static const onboarding = '/onboarding';
  static const quiz = '/quiz';
  static const parent = '/parent';
}

class BearTimeApp extends StatefulWidget {
  const BearTimeApp({
    super.key,
    required this.guard,
    this.learningRepository,
    this.repositoryLoader,
    this.audioPlayer,
    this.now,
    this.random,
  });

  final GuardBridge guard;
  final LearningRepository? learningRepository;
  final Future<LearningRepository> Function()? repositoryLoader;
  final LessonAudioPlayer? audioPlayer;
  final DateTime Function()? now;
  final Random? random;

  @override
  State<BearTimeApp> createState() => _BearTimeAppState();
}

class _BearTimeAppState extends State<BearTimeApp> {
  final _navigatorKey = GlobalKey<NavigatorState>();
  StreamSubscription<String>? _navSubscription;

  @override
  void initState() {
    super.initState();
    _navSubscription = widget.guard.watchNavigationRequests().listen(
      _handleNavigationRequest,
    );
  }

  @override
  void dispose() {
    _navSubscription?.cancel();
    super.dispose();
  }

  void _handleNavigationRequest(String route) {
    final navigator = _navigatorKey.currentState;
    if (navigator == null) return;
    if (route == Routes.home) {
      navigator.popUntil(ModalRoute.withName(Routes.home));
      return;
    }
    if (route == Routes.quiz ||
        route == Routes.onboarding ||
        route == Routes.parent) {
      navigator.pushNamedAndRemoveUntil(
        route,
        ModalRoute.withName(Routes.home),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _navigatorKey,
      title: 'BearTime',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF8D5A2B)),
      ),
      routes: {
        Routes.home: (_) => KidHomeScreen(guard: widget.guard),
        Routes.onboarding: (_) => OnboardingScreen(guard: widget.guard),
        Routes.quiz: (_) => QuizScreen(
          guard: widget.guard,
          repository: widget.learningRepository,
          repositoryLoader: widget.repositoryLoader,
          audioPlayer: widget.audioPlayer,
          now: widget.now,
          random: widget.random,
        ),
        Routes.parent: (_) => const ParentScreen(),
      },
    );
  }
}
