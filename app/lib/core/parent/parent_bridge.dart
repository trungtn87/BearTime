import 'package:flutter/services.dart';

/// Trạng thái mã PIN phụ huynh đọc từ Kotlin (`vn.kidguard/parent`).
class PinStatus {
  const PinStatus({
    required this.isSet,
    required this.lockedRemainingMs,
    required this.attemptsLeft,
  });

  factory PinStatus.fromMap(Map<Object?, Object?> map) => PinStatus(
    isSet: (map['isSet'] as bool?) ?? false,
    lockedRemainingMs: ((map['lockedRemainingMs'] as num?) ?? 0).toInt(),
    attemptsLeft: ((map['attemptsLeft'] as num?) ?? 5).toInt(),
  );

  final bool isSet;
  final int lockedRemainingMs;
  final int attemptsLeft;

  bool get isLocked => lockedRemainingMs > 0;
}

class PinVerifyResult {
  const PinVerifyResult({required this.verified, required this.status});

  factory PinVerifyResult.fromMap(Map<Object?, Object?> map) => PinVerifyResult(
    verified: (map['verified'] as bool?) ?? false,
    status: PinStatus.fromMap(map),
  );

  final bool verified;
  final PinStatus status;
}

class PinChangeResult {
  const PinChangeResult({required this.changed, required this.status});

  factory PinChangeResult.fromMap(Map<Object?, Object?> map) => PinChangeResult(
    changed: (map['changed'] as bool?) ?? false,
    status: PinStatus.fromMap(map),
  );

  final bool changed;
  final PinStatus status;
}

class FilePickSessionInfo {
  const FilePickSessionInfo({
    required this.allowed,
    required this.packageName,
    required this.ttlMs,
  });

  factory FilePickSessionInfo.fromMap(Map<Object?, Object?> map) =>
      FilePickSessionInfo(
        allowed: (map['allowed'] as bool?) ?? false,
        packageName: (map['packageName'] as String?) ?? '',
        ttlMs: ((map['ttlMs'] as num?) ?? 180000).toInt(),
      );

  final bool allowed;
  final String packageName;
  final int ttlMs;
}

class FilePickActiveStatus {
  const FilePickActiveStatus({
    required this.active,
    required this.expired,
    required this.remainingMs,
  });

  factory FilePickActiveStatus.fromMap(Map<Object?, Object?> map) =>
      FilePickActiveStatus(
        active: (map['active'] as bool?) ?? false,
        expired: (map['expired'] as bool?) ?? false,
        remainingMs: ((map['remainingMs'] as num?) ?? 0).toInt(),
      );

  final bool active;
  final bool expired;
  final int remainingMs;
}

/// Cổng giao tiếp giữa Flutter và Kotlin cho khu vực phụ huynh (`vn.kidguard/parent`).
abstract interface class ParentBridge {
  Future<PinStatus> getPinStatus();

  Future<PinStatus> setPin(String pin);

  Future<PinVerifyResult> verifyPin(String pin);

  Future<PinChangeResult> changePin({
    required String oldPin,
    required String newPin,
  });

  Future<void> lockParentSession();

  Future<FilePickSessionInfo> beginFilePick();

  /// Kết thúc miễn trừ trình chọn file; trả `true` nếu phiên miễn trừ đã hết hạn 3 phút.
  Future<bool> endFilePick();

  Future<FilePickActiveStatus> isFilePickActive();

  /// Mở trình chọn file `ACTION_OPEN_DOCUMENT` và trả về đường dẫn file `.zip` tạm (hoặc `null` nếu hủy).
  Future<String?> pickZipFile();
}

class ChannelParentBridge implements ParentBridge {
  static const parentChannelName = 'vn.kidguard/parent';
  static const _channel = MethodChannel(parentChannelName);

  @override
  Future<PinStatus> getPinStatus() async {
    final map = await _channel.invokeMapMethod<Object?, Object?>(
      'getPinStatus',
    );
    return PinStatus.fromMap(map!);
  }

  @override
  Future<PinStatus> setPin(String pin) async {
    final map = await _channel.invokeMapMethod<Object?, Object?>('setPin', {
      'pin': pin,
    });
    return PinStatus.fromMap(map!);
  }

  @override
  Future<PinVerifyResult> verifyPin(String pin) async {
    final map = await _channel.invokeMapMethod<Object?, Object?>('verifyPin', {
      'pin': pin,
    });
    return PinVerifyResult.fromMap(map!);
  }

  @override
  Future<PinChangeResult> changePin({
    required String oldPin,
    required String newPin,
  }) async {
    final map = await _channel.invokeMapMethod<Object?, Object?>('changePin', {
      'oldPin': oldPin,
      'newPin': newPin,
    });
    return PinChangeResult.fromMap(map!);
  }

  @override
  Future<void> lockParentSession() async {
    await _channel.invokeMethod<Object?>('lockParentSession');
  }

  @override
  Future<FilePickSessionInfo> beginFilePick() async {
    final map = await _channel.invokeMapMethod<Object?, Object?>(
      'beginFilePick',
    );
    return FilePickSessionInfo.fromMap(map ?? const {});
  }

  @override
  Future<bool> endFilePick() async {
    final map = await _channel.invokeMapMethod<Object?, Object?>('endFilePick');
    return (map?['expired'] as bool?) ?? false;
  }

  @override
  Future<FilePickActiveStatus> isFilePickActive() async {
    final map = await _channel.invokeMapMethod<Object?, Object?>(
      'isFilePickActive',
    );
    return FilePickActiveStatus.fromMap(map ?? const {});
  }

  @override
  Future<String?> pickZipFile() async {
    return _channel.invokeMethod<String>('pickZipFile');
  }
}
