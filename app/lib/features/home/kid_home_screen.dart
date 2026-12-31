import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/guard/guard_bridge.dart';
import '../../core/guard/guard_state.dart';

class KidHomeScreen extends StatefulWidget {
  const KidHomeScreen({super.key, required this.guard});

  final GuardBridge guard;

  @override
  State<KidHomeScreen> createState() => _KidHomeScreenState();
}

class _KidHomeScreenState extends State<KidHomeScreen> {
  late final Stream<GuardState> _state = widget.guard.watchState();

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('BearTime'),
        actions: [
          IconButton(
            tooltip: 'Cấp quyền',
            icon: const Icon(Icons.verified_user_outlined),
            onPressed: () => Navigator.pushNamed(context, Routes.onboarding),
          ),
          IconButton(
            tooltip: 'Phụ huynh',
            icon: const Icon(Icons.lock_outline),
            onPressed: () => Navigator.pushNamed(context, Routes.parent),
          ),
        ],
      ),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Thời gian còn lại'),
            StreamBuilder<GuardState>(
              stream: _state,
              builder: (context, snapshot) => Text(
                snapshot.hasError
                    ? 'Không đọc được ví phút'
                    : snapshot.data?.remainingLabel ?? '--:--',
                style: text.displayLarge,
              ),
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: () => Navigator.pushNamed(context, Routes.quiz),
              child: const Text('Học ngay'),
            ),
            const SizedBox(height: 24),
            const Text('Bản khung: chưa đếm giờ và chưa khóa ứng dụng.'),
          ],
        ),
      ),
    );
  }
}
