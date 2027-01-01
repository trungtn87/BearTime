/// Ảnh chụp trạng thái ví phút do Kotlin gửi lên.
///
/// Kotlin là nơi duy nhất giữ số phút đang sống. Flutter chỉ đọc để hiển thị,
/// không tự trừ hay cộng.
class GuardState {
  const GuardState({
    required this.remainingSeconds,
    required this.earnedTodaySeconds,
    required this.usedTodaySeconds,
    required this.isForceLocked,
    this.lastResetDate = '',
  });

  factory GuardState.fromMap(Map<Object?, Object?> map) => GuardState(
    remainingSeconds: map['remainingSeconds']! as int,
    earnedTodaySeconds: map['earnedTodaySeconds']! as int,
    usedTodaySeconds: map['usedTodaySeconds']! as int,
    isForceLocked: map['isForceLocked']! as bool,
    lastResetDate: (map['lastResetDate'] as String?) ?? '',
  );

  final int remainingSeconds;
  final int earnedTodaySeconds;
  final int usedTodaySeconds;
  final bool isForceLocked;
  final String lastResetDate;

  bool get isLocked => isForceLocked || remainingSeconds <= 0;

  /// Dạng `mm:ss`, phút có thể vượt quá 59.
  String get remainingLabel {
    final seconds = remainingSeconds < 0 ? 0 : remainingSeconds;
    final mm = (seconds ~/ 60).toString().padLeft(2, '0');
    final ss = (seconds % 60).toString().padLeft(2, '0');
    return '$mm:$ss';
  }
}

/// Kết quả điều chỉnh ví phút của phụ huynh (không làm thay đổi `earnedTodaySeconds`).
class GuardAdjustmentResult {
  const GuardAdjustmentResult({
    required this.state,
    required this.appliedSeconds,
  });

  factory GuardAdjustmentResult.fromMap(Map<Object?, Object?> map) =>
      GuardAdjustmentResult(
        state: GuardState.fromMap(map),
        appliedSeconds: ((map['appliedSeconds'] as num?) ?? 0).toInt(),
      );

  final GuardState state;
  final int appliedSeconds;
}

/// Trạng thái 4 quyền hệ thống cần cho lõi đếm giờ và màn hình khóa.
class GuardPermissions {
  const GuardPermissions({
    required this.usageStats,
    required this.overlay,
    required this.notifications,
    required this.batteryOptimization,
  });

  const GuardPermissions.none()
    : usageStats = false,
      overlay = false,
      notifications = false,
      batteryOptimization = false;

  const GuardPermissions.all()
    : usageStats = true,
      overlay = true,
      notifications = true,
      batteryOptimization = true;

  factory GuardPermissions.fromMap(Map<Object?, Object?> map) =>
      GuardPermissions(
        usageStats: (map['usageStats'] as bool?) ?? false,
        overlay: (map['overlay'] as bool?) ?? false,
        notifications: (map['notifications'] as bool?) ?? false,
        batteryOptimization: (map['batteryOptimization'] as bool?) ?? false,
      );

  final bool usageStats;
  final bool overlay;
  final bool notifications;
  final bool batteryOptimization;

  bool get allGranted =>
      usageStats && overlay && notifications && batteryOptimization;

  int get grantedCount =>
      (usageStats ? 1 : 0) +
      (overlay ? 1 : 0) +
      (notifications ? 1 : 0) +
      (batteryOptimization ? 1 : 0);

  int get missingCount => 4 - grantedCount;
}

/// Các trang cài đặt quyền mà Kotlin hỗ trợ mở trực tiếp.
enum GuardPermissionType {
  usageStats('usageStats'),
  overlay('overlay'),
  notifications('notifications'),
  batteryOptimization('batteryOptimization'),
  appDetails('appDetails');

  const GuardPermissionType(this.channelValue);

  final String channelValue;
}
