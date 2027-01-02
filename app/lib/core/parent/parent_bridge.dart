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

class TelegramConfigSnapshot {
  const TelegramConfigSnapshot({
    this.isConfigured = false,
    this.hasBotToken = false,
    this.maskedToken = '',
    this.chatId = '',
    this.sendAfterSession = false,
    this.sendDailySummary = false,
    this.alertWrongPin = true,
    this.notifyParentLogin = true,
    this.sendBackup = true,
    this.pausedError = '',
    this.pendingQueueCount = 0,
  });

  factory TelegramConfigSnapshot.fromMap(Map<Object?, Object?> map) =>
      TelegramConfigSnapshot(
        isConfigured: (map['isConfigured'] as bool?) ?? false,
        hasBotToken: (map['hasBotToken'] as bool?) ?? false,
        maskedToken: (map['maskedToken'] as String?) ?? '',
        chatId: (map['chatId'] as String?) ?? '',
        sendAfterSession: (map['sendAfterSession'] as bool?) ?? false,
        sendDailySummary: (map['sendDailySummary'] as bool?) ?? false,
        alertWrongPin: (map['alertWrongPin'] as bool?) ?? true,
        notifyParentLogin: (map['notifyParentLogin'] as bool?) ?? true,
        sendBackup: (map['sendBackup'] as bool?) ?? true,
        pausedError: (map['pausedError'] as String?) ?? '',
        pendingQueueCount: ((map['pendingQueueCount'] as num?) ?? 0).toInt(),
      );

  final bool isConfigured;
  final bool hasBotToken;
  final String maskedToken;
  final String chatId;
  final bool sendAfterSession;
  final bool sendDailySummary;
  final bool alertWrongPin;
  final bool notifyParentLogin;
  final bool sendBackup;
  final String pausedError;
  final int pendingQueueCount;
}

class TelegramChatCandidate {
  const TelegramChatCandidate({
    required this.chatId,
    required this.displayName,
    this.username = '',
  });

  factory TelegramChatCandidate.fromMap(Map<Object?, Object?> map) =>
      TelegramChatCandidate(
        chatId: (map['chatId'] as String?) ?? '',
        displayName: (map['displayName'] as String?) ?? '',
        username: (map['username'] as String?) ?? '',
      );

  final String chatId;
  final String displayName;
  final String username;
}

class SessionReportPayload {
  const SessionReportPayload({
    required this.sessionId,
    required this.lessonTitle,
    required this.guardDay,
    required this.totalQuestions,
    required this.firstTryCorrect,
    required this.fastGuessCount,
    required this.wrongWords,
    required this.passed,
    required this.creditedSeconds,
    required this.rewardReason,
    required this.remainingSeconds,
  });

  final String sessionId;
  final String lessonTitle;
  final String guardDay;
  final int totalQuestions;
  final int firstTryCorrect;
  final int fastGuessCount;
  final List<String> wrongWords;
  final bool passed;
  final int creditedSeconds;
  final String rewardReason;
  final int remainingSeconds;

  Map<String, Object?> toMap() => {
    'sessionId': sessionId,
    'lessonTitle': lessonTitle,
    'guardDay': guardDay,
    'totalQuestions': totalQuestions,
    'firstTryCorrect': firstTryCorrect,
    'fastGuessCount': fastGuessCount,
    'wrongWords': wrongWords,
    'passed': passed,
    'creditedSeconds': creditedSeconds,
    'rewardReason': rewardReason,
    'remainingSeconds': remainingSeconds,
  };
}

/// Trạng thái khóa gỡ cài đặt (quyền quản trị thiết bị).
class UninstallGuardStatus {
  const UninstallGuardStatus({this.active = false, this.wanted = false});

  factory UninstallGuardStatus.fromMap(Map<Object?, Object?> map) =>
      UninstallGuardStatus(
        active: (map['active'] as bool?) ?? false,
        wanted: (map['wanted'] as bool?) ?? false,
      );

  final bool active;

  /// Phụ huynh đã bật và chưa tự tắt; `wanted && !active` nghĩa là bị tắt trộm.
  final bool wanted;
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

  /// Mở trình lưu file `ACTION_CREATE_DOCUMENT`; trả `false` nếu phụ huynh hủy.
  Future<bool> saveBackupFile({
    required String fileName,
    required Uint8List bytes,
  });

  /// Gửi ngay bản sao lưu vào Telegram của phụ huynh (cần đã mở khóa PIN).
  Future<void> sendBackupToTelegram({
    required String fileName,
    required Uint8List bytes,
  });

  /// Để dành bản sao lưu mới nhất, Kotlin tự gửi lúc 21:00 nếu Telegram đang bật.
  Future<void> queueDailyBackup({
    required String fileName,
    required Uint8List bytes,
  });

  Future<TelegramConfigSnapshot> getTelegramConfig();

  Future<TelegramConfigSnapshot> saveTelegramConfig({
    String? botToken,
    String? chatId,
    bool? sendAfterSession,
    bool? sendDailySummary,
    bool? alertWrongPin,
    bool? notifyParentLogin,
    bool? sendBackup,
    bool resumePaused = true,
  });

  Future<TelegramConfigSnapshot> clearTelegramConfig();

  Future<List<TelegramChatCandidate>> findTelegramChatIds({String? botToken});

  Future<TelegramConfigSnapshot> sendTelegramTest({
    String? botToken,
    String? chatId,
  });

  Future<void> recordSession(SessionReportPayload payload);

  Future<UninstallGuardStatus> getUninstallGuardStatus();

  /// Mở trang hệ thống để phụ huynh bật quyền quản trị thiết bị.
  Future<void> enableUninstallGuard();

  Future<void> disableUninstallGuard();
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

  @override
  Future<bool> saveBackupFile({
    required String fileName,
    required Uint8List bytes,
  }) async {
    final saved = await _channel.invokeMethod<bool>('saveBackupFile', {
      'fileName': fileName,
      'bytes': bytes,
    });
    return saved ?? false;
  }

  @override
  Future<void> sendBackupToTelegram({
    required String fileName,
    required Uint8List bytes,
  }) async {
    await _channel.invokeMethod<Object?>('sendBackupToTelegram', {
      'fileName': fileName,
      'bytes': bytes,
    });
  }

  @override
  Future<void> queueDailyBackup({
    required String fileName,
    required Uint8List bytes,
  }) async {
    await _channel.invokeMethod<Object?>('queueDailyBackup', {
      'fileName': fileName,
      'bytes': bytes,
    });
  }

  @override
  Future<TelegramConfigSnapshot> getTelegramConfig() async {
    final map = await _channel.invokeMapMethod<Object?, Object?>(
      'getTelegramConfig',
    );
    return TelegramConfigSnapshot.fromMap(map ?? const {});
  }

  @override
  Future<TelegramConfigSnapshot> saveTelegramConfig({
    String? botToken,
    String? chatId,
    bool? sendAfterSession,
    bool? sendDailySummary,
    bool? alertWrongPin,
    bool? notifyParentLogin,
    bool? sendBackup,
    bool resumePaused = true,
  }) async {
    final args = <String, Object?>{'resumePaused': resumePaused};
    if (botToken != null && botToken.trim().isNotEmpty) {
      args['botToken'] = botToken.trim();
    }
    if (chatId != null) {
      args['chatId'] = chatId.trim();
    }
    if (sendAfterSession != null) {
      args['sendAfterSession'] = sendAfterSession;
    }
    if (sendDailySummary != null) {
      args['sendDailySummary'] = sendDailySummary;
    }
    if (alertWrongPin != null) {
      args['alertWrongPin'] = alertWrongPin;
    }
    if (notifyParentLogin != null) {
      args['notifyParentLogin'] = notifyParentLogin;
    }
    if (sendBackup != null) {
      args['sendBackup'] = sendBackup;
    }
    final map = await _channel.invokeMapMethod<Object?, Object?>(
      'saveTelegramConfig',
      args,
    );
    return TelegramConfigSnapshot.fromMap(map ?? const {});
  }

  @override
  Future<TelegramConfigSnapshot> clearTelegramConfig() async {
    final map = await _channel.invokeMapMethod<Object?, Object?>(
      'clearTelegramConfig',
    );
    return TelegramConfigSnapshot.fromMap(map ?? const {});
  }

  @override
  Future<List<TelegramChatCandidate>> findTelegramChatIds({
    String? botToken,
  }) async {
    final list = await _channel.invokeListMethod<Object?>(
      'findTelegramChatIds',
      {
        if (botToken != null && botToken.trim().isNotEmpty)
          'botToken': botToken.trim(),
      },
    );
    if (list == null) return const [];
    return [
      for (final item in list)
        if (item is Map<Object?, Object?>) TelegramChatCandidate.fromMap(item),
    ];
  }

  @override
  Future<TelegramConfigSnapshot> sendTelegramTest({
    String? botToken,
    String? chatId,
  }) async {
    final map = await _channel.invokeMapMethod<Object?, Object?>(
      'sendTelegramTest',
      {
        if (botToken != null && botToken.trim().isNotEmpty)
          'botToken': botToken.trim(),
        if (chatId != null && chatId.trim().isNotEmpty) 'chatId': chatId.trim(),
      },
    );
    return TelegramConfigSnapshot.fromMap(map ?? const {});
  }

  @override
  Future<void> recordSession(SessionReportPayload payload) async {
    await _channel.invokeMethod<Object?>('recordSession', payload.toMap());
  }

  @override
  Future<UninstallGuardStatus> getUninstallGuardStatus() async {
    final map = await _channel.invokeMapMethod<Object?, Object?>(
      'getUninstallGuardStatus',
    );
    return UninstallGuardStatus.fromMap(map ?? const {});
  }

  @override
  Future<void> enableUninstallGuard() async {
    await _channel.invokeMethod<Object?>('enableUninstallGuard');
  }

  @override
  Future<void> disableUninstallGuard() async {
    await _channel.invokeMethod<Object?>('disableUninstallGuard');
  }
}
