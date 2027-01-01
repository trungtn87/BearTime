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

  testWidgets('nút Học ngay luôn hiện đủ và không tràn trên màn hình nhỏ', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1.0;
    final guard = FakeGuardBridge(
      initialState: const GuardState(
        remainingSeconds: 0,
        earnedTodaySeconds: 1800,
        usedTodaySeconds: 1800,
        isForceLocked: false,
      ),
      initialPermissions: const GuardPermissions.none(),
    );
    addTearDown(guard.dispose);
    for (final size in const [Size(320, 568), Size(640, 360)]) {
      tester.view.physicalSize = size;
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery.withClampedTextScaling(
            minScaleFactor: 1.3,
            child: child!,
          ),
          home: KidHomeScreen(
            key: ValueKey(size),
            guard: guard,
            debugMode: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Học ngay').hitTestable(), findsOneWidget);
    }
  });

  testWidgets('kiếm quá 60 phút vẫn hiện đủ tổng, không có mức tối đa', (
    tester,
  ) async {
    final guard = FakeGuardBridge(
      initialState: const GuardState(
        remainingSeconds: 5400,
        earnedTodaySeconds: 5400,
        usedTodaySeconds: 0,
        isForceLocked: false,
      ),
      initialPermissions: const GuardPermissions.all(),
    );
    addTearDown(guard.dispose);
    await tester.pumpWidget(
      MaterialApp(home: KidHomeScreen(guard: guard, debugMode: false)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Đã kiếm 90 phút'), findsOneWidget);
    expect(find.textContaining('trên 60 phút'), findsNothing);
  });
}
