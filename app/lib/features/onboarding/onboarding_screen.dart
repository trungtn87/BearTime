import 'package:material_ui/material_ui.dart';

/// Phase 2: kiểm tra 4 quyền hệ thống theo thời gian thực.
class OnboardingScreen extends StatelessWidget {
  const OnboardingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Cấp quyền')),
      body: const Center(child: Text('Sẽ làm ở Phase 2')),
    );
  }
}
