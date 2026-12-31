import 'package:material_ui/material_ui.dart';

import 'core/guard/guard_bridge.dart';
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

class BearTimeApp extends StatelessWidget {
  const BearTimeApp({super.key, required this.guard});

  final GuardBridge guard;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'BearTime',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF8D5A2B)),
      ),
      routes: {
        Routes.home: (_) => KidHomeScreen(guard: guard),
        Routes.onboarding: (_) => const OnboardingScreen(),
        Routes.quiz: (_) => const QuizScreen(),
        Routes.parent: (_) => const ParentScreen(),
      },
    );
  }
}
