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

  test('đọc lastResetDate và GuardPermissions từ map', () {
    final parsed = GuardState.fromMap({
      'remainingSeconds': 60,
      'earnedTodaySeconds': 120,
      'usedTodaySeconds': 60,
      'isForceLocked': false,
      'lastResetDate': '2026-12-31',
    });
    expect(parsed.lastResetDate, '2026-12-31');

    final perms = GuardPermissions.fromMap({
      'usageStats': true,
      'overlay': true,
      'notifications': false,
      'batteryOptimization': true,
    });
    expect(perms.allGranted, isFalse);
    expect(perms.grantedCount, 3);
    expect(perms.missingCount, 1);
  });
}
