import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'core/audio/lesson_audio_player.dart';
import 'core/guard/guard_bridge.dart';
import 'core/learning/learning_repository.dart';
import 'core/parent/parent_bridge.dart';
import 'features/home/kid_home_screen.dart';
import 'features/onboarding/onboarding_screen.dart';
import 'features/parent/parent_screen.dart';
import 'features/quiz/quiz_screen.dart';

abstract final class Routes {
  static const home = '/';
  static const onboarding = '/onboarding';
  static const quiz = '/quiz';
  static const quizSession = '/quiz/session';
  static const parent = '/parent';
}

class _QuizFlowObserver extends NavigatorObserver {
  final _routes = <Route<dynamic>>[];

  bool get isInQuizFlow => _routes.any(
    (r) =>
        r.settings.name == Routes.quiz || r.settings.name == Routes.quizSession,
  );

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.add(route);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.remove(route);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.remove(route);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final index = oldRoute == null ? -1 : _routes.indexOf(oldRoute);
    if (index >= 0) {
      if (newRoute != null) {
        _routes[index] = newRoute;
      } else {
        _routes.removeAt(index);
      }
    } else if (newRoute != null) {
      _routes.add(newRoute);
    }
  }
}

class BearTimeApp extends StatefulWidget {
  const BearTimeApp({
    super.key,
    required this.guard,
    this.parent,
    this.learningRepository,
    this.repositoryLoader,
    this.audioPlayer,
    this.now,
    this.random,
  });

  final GuardBridge guard;
  final ParentBridge? parent;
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
  final _routeObserver = _QuizFlowObserver();
  late final ParentBridge _parentBridge =
      widget.parent ?? ChannelParentBridge();
  StreamSubscription<String>? _navSubscription;

  LearningRepository? _sharedRepository;
  Future<LearningRepository>? _pendingRepositoryFuture;
  bool _ownsRepository = false;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    _navSubscription = widget.guard.watchNavigationRequests().listen(
      _handleNavigationRequest,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _navSubscription?.cancel();
    if (_ownsRepository && _sharedRepository != null) {
      unawaited(_sharedRepository!.close());
      _sharedRepository = null;
    }
    super.dispose();
  }

  Future<LearningRepository> _getOrCreateRepository() {
    final injected = widget.learningRepository;
    if (injected != null) return Future.value(injected);
    final existing = _sharedRepository;
    if (existing != null) return Future.value(existing);
    final pending = _pendingRepositoryFuture;
    if (pending != null) return pending;

    final loader =
        widget.repositoryLoader ??
        () => LearningRepository.openDefault(now: widget.now);
    final future = _loadSharedRepository(loader);
    _pendingRepositoryFuture = future;
    return future;
  }

  Future<LearningRepository> _loadSharedRepository(
    Future<LearningRepository> Function() loader,
  ) async {
    try {
      final repo = await loader();
      if (_disposed) {
        unawaited(repo.close());
        throw StateError('BearTimeApp đã bị đóng.');
      }
      _sharedRepository = repo;
      _ownsRepository = true;
      return repo;
    } catch (_) {
      _pendingRepositoryFuture = null;
      rethrow;
    }
  }

  void _handleNavigationRequest(String route) {
    final navigator = _navigatorKey.currentState;
    if (navigator == null) return;
    if (route == Routes.home) {
      navigator.popUntil(ModalRoute.withName(Routes.home));
      return;
    }
    if (route == Routes.quiz && _routeObserver.isInQuizFlow) {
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
      navigatorObservers: [_routeObserver],
      title: 'BearTime',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF8D5A2B)),
      ),
      routes: {
        Routes.home: (_) =>
            KidHomeScreen(guard: widget.guard, parent: _parentBridge),
        Routes.onboarding: (_) => OnboardingScreen(guard: widget.guard),
        Routes.quiz: (_) => QuizScreen(
          guard: widget.guard,
          parent: _parentBridge,
          repository: widget.learningRepository ?? _sharedRepository,
          repositoryLoader: _getOrCreateRepository,
          audioPlayer: widget.audioPlayer,
          now: widget.now,
          random: widget.random,
        ),
        Routes.parent: (_) => ParentScreen(
          guard: widget.guard,
          parent: _parentBridge,
          repository: widget.learningRepository ?? _sharedRepository,
          repositoryLoader: _getOrCreateRepository,
          now: widget.now,
          random: widget.random,
        ),
      },
    );
  }
}
