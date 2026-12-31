import 'package:beartime/app.dart';
import 'package:beartime/core/guard/guard_bridge.dart';
import 'package:beartime/core/guard/guard_state.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeGuard implements GuardBridge {
  @override
  Stream<GuardState> watchState() => Stream.value(
    const GuardState(
      remainingSeconds: 120,
      earnedTodaySeconds: 0,
      usedTodaySeconds: 0,
      isForceLocked: false,
    ),
  );
}

void main() {
  testWidgets('màn hình chính hiện số phút và mở được các màn hình khác', (
    tester,
  ) async {
    await tester.pumpWidget(BearTimeApp(guard: FakeGuard()));
    await tester.pump();
    expect(find.text('02:00'), findsOneWidget);

    for (final (open, phase) in [
      (find.text('Học ngay'), 'Phase 3'),
      (find.byTooltip('Cấp quyền'), 'Phase 2'),
      (find.byTooltip('Phụ huynh'), 'Phase 4'),
    ]) {
      await tester.tap(open);
      await tester.pumpAndSettle();
      expect(find.textContaining(phase), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
  });
}
