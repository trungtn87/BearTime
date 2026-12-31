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
  });

  factory GuardState.fromMap(Map<Object?, Object?> map) => GuardState(
    remainingSeconds: map['remainingSeconds']! as int,
    earnedTodaySeconds: map['earnedTodaySeconds']! as int,
    usedTodaySeconds: map['usedTodaySeconds']! as int,
    isForceLocked: map['isForceLocked']! as bool,
  );

  final int remainingSeconds;
  final int earnedTodaySeconds;
  final int usedTodaySeconds;
  final bool isForceLocked;

  bool get isLocked => isForceLocked || remainingSeconds <= 0;

  /// Dạng `mm:ss`, phút có thể vượt quá 59.
  String get remainingLabel {
    final seconds = remainingSeconds < 0 ? 0 : remainingSeconds;
    final mm = (seconds ~/ 60).toString().padLeft(2, '0');
    final ss = (seconds % 60).toString().padLeft(2, '0');
    return '$mm:$ss';
  }
}
