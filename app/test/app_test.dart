import 'package:beartime/app.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_guard_bridge.dart';

void main() {
  testWidgets('màn hình chính hiện số phút và mở được các màn hình khác', (
    tester,
  ) async {
    final guard = FakeGuardBridge();
    addTearDown(guard.dispose);

    await tester.pumpWidget(BearTimeApp(guard: guard));
    await tester.pumpAndSettle();
    expect(find.text('02:00'), findsOneWidget);

    for (final (open, expectedText) in [
      (find.text('Học ngay'), 'Chưa có gói bài học'),
      (find.byTooltip('Cấp quyền'), '4 quyền cần cấp'),
      (find.byTooltip('Phụ huynh'), 'Phase 4'),
    ]) {
      await tester.tap(open);
      await tester.pumpAndSettle();
      expect(find.textContaining(expectedText), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
    }

    // Khi overlay gọi mở thẳng /quiz trong lúc app đang chạy sẵn.
    guard.emitNavigation(Routes.quiz);
    await tester.pumpAndSettle();
    expect(find.textContaining('Chưa có gói bài học'), findsOneWidget);
  });
}
