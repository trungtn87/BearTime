import 'package:beartime/app.dart';
import 'package:beartime/features/home/kid_home_screen.dart';
import 'package:beartime/features/parent/parent_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_guard_bridge.dart';
import 'fake_parent_bridge.dart';

void main() {
  testWidgets(
    'màn hình chính nhắc chưa đặt mã PIN cho tới khi phụ huynh đặt xong',
    (tester) async {
      final guard = FakeGuardBridge();
      final parent = FakeParentBridge(initialPin: null);
      addTearDown(guard.dispose);

      await tester.pumpWidget(
        MaterialApp(
          routes: {
            Routes.home: (_) => KidHomeScreen(guard: guard, parent: parent),
            Routes.parent: (_) => ParentScreen(guard: guard, parent: parent),
          },
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Phụ huynh chưa đặt mã PIN'), findsOneWidget);

      await tester.tap(find.byTooltip('Phụ huynh'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Tạo mã PIN'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('pin_create_input')), '2468');
      await tester.enterText(
        find.byKey(const Key('pin_confirm_input')),
        '2468',
      );
      await tester.tap(find.byKey(const Key('pin_create_submit')));
      await tester.pumpAndSettle();

      expect(parent.isPinSet, isTrue);
      expect(find.textContaining('Bảng điều khiển'), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(find.textContaining('Phụ huynh chưa đặt mã PIN'), findsNothing);
      expect(parent.lockSessionCalls, greaterThanOrEqualTo(1));
    },
  );

  testWidgets(
    'nhập sai 5 lần bị khóa 120 giây, vào bằng openRoute vẫn qua PIN và khóa lại khi xuống nền',
    (tester) async {
      final guard = FakeGuardBridge();
      final parent = FakeParentBridge(initialPin: '1357');
      addTearDown(guard.dispose);

      await tester.pumpWidget(BearTimeApp(guard: guard, parent: parent));
      await tester.pumpAndSettle();

      // Vào /parent qua openRoute cũng phải qua chốt PIN.
      guard.emitNavigation(Routes.parent);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pin_verify_input')), findsOneWidget);

      // Nhập sai 5 lần liên tiếp -> bị khóa 120 giây.
      for (var i = 0; i < 5; i++) {
        await tester.enterText(
          find.byKey(const Key('pin_verify_input')),
          '0000',
        );
        await tester.tap(find.byKey(const Key('pin_verify_submit')));
        await tester.pump();
      }

      expect(find.textContaining('120'), findsOneWidget);
      final submitButton = tester.widget<FilledButton>(
        find.byKey(const Key('pin_verify_submit')),
      );
      expect(submitButton.onPressed, isNull);

      // Hết thời gian khóa -> nhập đúng PIN để mở.
      parent.advanceTime(const Duration(seconds: 120));
      await tester.pump(const Duration(seconds: 120));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('pin_verify_input')), '1357');
      await tester.tap(find.byKey(const Key('pin_verify_submit')));
      await tester.pumpAndSettle();

      expect(find.textContaining('Bảng điều khiển'), findsOneWidget);

      // App xuống nền theo đúng chuỗi chuyển trạng thái của Android -> khóa lại ngay lập tức.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(parent.unlocked, isFalse);
      expect(parent.lockSessionCalls, greaterThanOrEqualTo(1));

      // Khi mở lại app từ nền, bắt buộc nhập lại PIN.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('pin_verify_input')), findsOneWidget);
      expect(find.textContaining('Bảng điều khiển'), findsNothing);
    },
  );

  testWidgets('đổi mã PIN thành công và sai PIN cũ bị trừ lượt thử', (
    tester,
  ) async {
    final guard = FakeGuardBridge();
    final parent = FakeParentBridge(initialPin: '1234');
    addTearDown(guard.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: ParentScreen(guard: guard, parent: parent),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('pin_verify_input')), '1234');
    await tester.tap(find.byKey(const Key('pin_verify_submit')));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.byKey(const Key('pin_change_submit')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('pin_old_input')), '9999');
    await tester.enterText(find.byKey(const Key('pin_new_input')), '5678');
    await tester.enterText(
      find.byKey(const Key('pin_new_confirm_input')),
      '5678',
    );
    await tester.ensureVisible(find.byKey(const Key('pin_change_submit')));
    await tester.tap(find.byKey(const Key('pin_change_submit')));
    await tester.pumpAndSettle();

    expect(find.textContaining('Còn 4 lần thử'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('pin_old_input')), '1234');
    await tester.enterText(find.byKey(const Key('pin_new_input')), '5678');
    await tester.enterText(
      find.byKey(const Key('pin_new_confirm_input')),
      '5678',
    );
    await tester.ensureVisible(find.byKey(const Key('pin_change_submit')));
    await tester.tap(find.byKey(const Key('pin_change_submit')));
    await tester.pumpAndSettle();

    expect(find.textContaining('Đã đổi mã PIN thành công'), findsOneWidget);
    expect((await parent.verifyPin('5678')).verified, isTrue);
  });

  testWidgets('giao diện PIN không tràn trên màn hình nhỏ 320x568', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final guard = FakeGuardBridge();
    final parent = FakeParentBridge(initialPin: null);
    addTearDown(guard.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: ParentScreen(guard: guard, parent: parent),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
