import 'package:beartime/core/guard/guard_state.dart';
import 'package:beartime/features/onboarding/onboarding_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_guard_bridge.dart';

void main() {
  testWidgets(
    'hiện đủ 4 quyền, hướng dẫn cài đặt bị hạn chế và nhắc Google Family Link',
    (tester) async {
      final guard = FakeGuardBridge(
        initialPermissions: const GuardPermissions.none(),
      );
      addTearDown(guard.dispose);

      await tester.pumpWidget(
        MaterialApp(home: OnboardingScreen(guard: guard)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Truy cập dữ liệu sử dụng'), findsOneWidget);
      expect(find.text('Hiển thị trên ứng dụng khác'), findsOneWidget);
      expect(guard.startServiceCalls, 0);

      // Nhấn cấp quyền đầu tiên (Truy cập dữ liệu sử dụng).
      await tester.tap(find.text('Cấp quyền').first);
      await tester.pump();
      expect(guard.openedPermissions, [GuardPermissionType.usageStats]);

      // Cuộn kiểm tra hai quyền tiếp theo.
      await tester.scrollUntilVisible(find.text('Thông báo'), 200);
      expect(find.text('Thông báo'), findsOneWidget);

      await tester.scrollUntilVisible(find.text('Bỏ tối ưu pin'), 200);
      expect(find.text('Bỏ tối ưu pin'), findsOneWidget);

      // Cuộn tới nút mở thông tin ứng dụng và đảm bảo nút nằm trong khung nhìn trước khi nhấn.
      final appDetailsButton = find.text('Mở thông tin ứng dụng');
      await tester.scrollUntilVisible(appDetailsButton, 200);
      await tester.ensureVisible(appDetailsButton);
      await tester.pumpAndSettle();
      expect(find.textContaining('Cho phép cài đặt bị hạn chế'), findsWidgets);
      await tester.tap(appDetailsButton);
      await tester.pump();
      expect(guard.openedPermissions.last, GuardPermissionType.appDetails);

      await tester.scrollUntilVisible(
        find.text('Phối hợp với Google Family Link'),
        200,
      );
      await tester.scrollUntilVisible(
        find.textContaining('Luôn cho phép'),
        200,
      );
      expect(find.textContaining('Luôn cho phép'), findsOneWidget);
    },
  );

  testWidgets(
    'tự cập nhật khi quay lại app và khởi động service khi đủ quyền',
    (tester) async {
      final guard = FakeGuardBridge(
        initialPermissions: const GuardPermissions(
          usageStats: true,
          overlay: true,
          notifications: true,
          batteryOptimization: false,
        ),
      );
      addTearDown(guard.dispose);

      await tester.pumpWidget(
        MaterialApp(home: OnboardingScreen(guard: guard)),
      );
      await tester.pumpAndSettle();
      expect(guard.startServiceCalls, 0);
      expect(find.textContaining('Đã cấp 3/4 quyền'), findsOneWidget);

      // Giả lập phụ huynh cấp nốt quyền rồi quay lại app.
      guard.permissions = const GuardPermissions.all();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(guard.startServiceCalls, 1);
      expect(
        find.text('Đã đủ 4/4 quyền — dịch vụ đếm giờ đang chạy.'),
        findsOneWidget,
      );
    },
  );
}
