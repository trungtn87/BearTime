import 'package:beartime/core/guard/guard_state.dart';
import 'package:flutter_test/flutter_test.dart';

GuardState state(int remaining, {bool forceLocked = false}) =>
    GuardState.fromMap({
      'remainingSeconds': remaining,
      'earnedTodaySeconds': 0,
      'usedTodaySeconds': 0,
      'isForceLocked': forceLocked,
    });

void main() {
  test('khóa khi hết phút hoặc khi phụ huynh khóa ngay', () {
    expect(state(1).isLocked, isFalse);
    expect(state(0).isLocked, isTrue);
    expect(state(600, forceLocked: true).isLocked, isTrue);
  });

  test('hiển thị mm:ss', () {
    expect(state(125).remainingLabel, '02:05');
    expect(state(3700).remainingLabel, '61:40');
    expect(state(-3).remainingLabel, '00:00');
  });
}
