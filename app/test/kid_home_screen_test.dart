import 'package:beartime/app.dart';
import 'package:beartime/core/guard/guard_state.dart';
import 'package:beartime/features/home/kid_home_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_guard_bridge.dart';

void main() {
  testWidgets(
    'hiển thị đồng hồ từ Kotlin, nhắc thiếu quyền và không còn dòng Bản khung',
    (tester) async {
      final guard = FakeGuardBridge(
        initialState: const GuardState(
          remainingSeconds: 125,
          earnedTodaySeconds: 300,
          usedTodaySeconds: 175,
          isForceLocked: false,
        ),
        initialPermissions: const GuardPermissions(
          usageStats: true,
          overlay: false,
          notifications: true,
          batteryOptimization: false,
        ),
      );
      addTearDown(guard.dispose);

      await tester.pumpWidget(
        MaterialApp(
          routes: {
            Routes.home: (_) => KidHomeScreen(guard: guard, debugMode: true),
            Routes.onboarding: (_) => const Scaffold(body: Text('Onboarding')),
            Routes.quiz: (_) => const Scaffold(body: Text('Quiz')),
            Routes.parent: (_) => const Scaffold(body: Text('Parent')),
          },
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('02:05'), findsOneWidget);
      expect(find.textContaining('Thiếu 2/4 quyền'), findsOneWidget);
      expect(find.textContaining('Bản khung'), findsNothing);

      // Cập nhật trực tiếp khi Kotlin đẩy trạng thái mới.
      guard.emitState(
        const GuardState(
          remainingSeconds: 124,
          earnedTodaySeconds: 300,
          usedTodaySeconds: 176,
          isForceLocked: false,
        ),
      );
      await tester.pump();
      expect(find.text('02:04'), findsOneWidget);

      // Nút debug chỉ có ở bản debug và gọi đúng lệnh đặt 120 giây.
      await tester.tap(find.text('Debug: Đặt ví 120 giây'));
      await tester.pump();
      expect(guard.debugRemainingCalls, [120]);
      expect(find.text('02:00'), findsOneWidget);
    },
  );

  testWidgets('ẩn nút debug 120 giây khi chạy ở bản release', (tester) async {
    final guard = FakeGuardBridge(
      initialPermissions: const GuardPermissions.all(),
    );
    addTearDown(guard.dispose);

    await tester.pumpWidget(
      MaterialApp(home: KidHomeScreen(guard: guard, debugMode: false)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Debug: Đặt ví 120 giây'), findsNothing);
    expect(find.textContaining('Thiếu'), findsNothing);
    expect(guard.startServiceCalls, 1);
  });
}
