import 'package:beartime/core/parent/parent_bridge.dart';
import 'package:flutter/services.dart';

class FakeParentBridge implements ParentBridge {
  FakeParentBridge({String? initialPin}) : _pin = initialPin;

  static const _maxAttempts = 5;
  static const _lockoutDuration = Duration(seconds: 120);

  String? _pin;
  int _failedAttempts = 0;
  DateTime _clock = DateTime(2027, 1, 1, 8, 0, 0);
  DateTime? _lockedUntil;
  int lockSessionCalls = 0;
  bool unlocked = false;
  int beginFilePickCalls = 0;
  int endFilePickCalls = 0;
  bool nextEndFilePickExpired = false;
  String? nextPickedZipPath;
  void Function()? onPickFile;
  Future<String?> Function()? pickZipOverride;

  String _botToken = '';
  String _chatId = '';
  bool _sendAfterSession = false;
  bool _sendDailySummary = false;
  bool _alertWrongPin = true;
  bool _notifyParentLogin = true;
  bool _sendBackup = true;
  bool saveBackupCancelled = false;
  final savedBackups = <Uint8List>[];
  final telegramBackups = <Uint8List>[];
  final queuedBackups = <Uint8List>[];
  bool _hasCompletedInitialTest = false;
  String pausedTelegramError = '';
  int pendingTelegramQueue = 0;
  List<TelegramChatCandidate> fakeChatCandidates = const [];
  bool recordSessionThrows = false;
  final recordedSessions = <SessionReportPayload>[];

  bool get isPinSet => _pin != null;

  void advanceTime(Duration delta) {
    _clock = _clock.add(delta);
    _normalizeLockout();
  }

  void _normalizeLockout() {
    final until = _lockedUntil;
    if (until != null && !_clock.isBefore(until)) {
      _lockedUntil = null;
      _failedAttempts = 0;
    }
  }

  PinStatus _currentStatus() {
    _normalizeLockout();
    final until = _lockedUntil;
    final remainingMs = until == null
        ? 0
        : until.difference(_clock).inMilliseconds.clamp(0, 120000);
    return PinStatus(
      isSet: _pin != null,
      lockedRemainingMs: remainingMs,
      attemptsLeft: remainingMs > 0 ? 0 : (_maxAttempts - _failedAttempts),
    );
  }

  static bool _isValidPin(String pin) => RegExp(r'^[0-9]{4,6}$').hasMatch(pin);

  @override
  Future<PinStatus> getPinStatus() async => _currentStatus();

  @override
  Future<PinStatus> setPin(String pin) async {
    if (_pin != null) {
      throw PlatformException(
        code: 'PIN_ALREADY_SET',
        message: 'Mã PIN đã được thiết lập.',
      );
    }
    if (!_isValidPin(pin)) {
      throw PlatformException(
        code: 'INVALID_PIN',
        message: 'Mã PIN phải gồm 4 đến 6 chữ số.',
      );
    }
    _pin = pin;
    _failedAttempts = 0;
    _lockedUntil = null;
    unlocked = true;
    return _currentStatus();
  }

  @override
  Future<PinVerifyResult> verifyPin(String pin) async {
    if (_pin == null) {
      throw PlatformException(code: 'PIN_NOT_SET', message: 'Chưa đặt mã PIN.');
    }
    final status = _currentStatus();
    if (status.isLocked) {
      return PinVerifyResult(verified: false, status: status);
    }
    if (!_isValidPin(pin)) {
      throw PlatformException(
        code: 'INVALID_PIN',
        message: 'Mã PIN phải gồm 4 đến 6 chữ số.',
      );
    }
    if (pin == _pin) {
      _failedAttempts = 0;
      _lockedUntil = null;
      unlocked = true;
      return PinVerifyResult(verified: true, status: _currentStatus());
    }
    _failedAttempts += 1;
    if (_failedAttempts >= _maxAttempts) {
      _failedAttempts = 0;
      _lockedUntil = _clock.add(_lockoutDuration);
    }
    return PinVerifyResult(verified: false, status: _currentStatus());
  }

  @override
  Future<PinChangeResult> changePin({
    required String oldPin,
    required String newPin,
  }) async {
    if (_pin == null) {
      throw PlatformException(code: 'PIN_NOT_SET', message: 'Chưa đặt mã PIN.');
    }
    final status = _currentStatus();
    if (status.isLocked) {
      return PinChangeResult(changed: false, status: status);
    }
    if (!_isValidPin(oldPin) || !_isValidPin(newPin)) {
      throw PlatformException(
        code: 'INVALID_PIN',
        message: 'Mã PIN phải gồm 4 đến 6 chữ số.',
      );
    }
    if (oldPin != _pin) {
      _failedAttempts += 1;
      if (_failedAttempts >= _maxAttempts) {
        _failedAttempts = 0;
        _lockedUntil = _clock.add(_lockoutDuration);
      }
      return PinChangeResult(changed: false, status: _currentStatus());
    }
    _pin = newPin;
    _failedAttempts = 0;
    _lockedUntil = null;
    return PinChangeResult(changed: true, status: _currentStatus());
  }

  @override
  Future<void> lockParentSession() async {
    lockSessionCalls += 1;
    unlocked = false;
  }

  @override
  Future<FilePickSessionInfo> beginFilePick() async {
    if (!unlocked) {
      throw PlatformException(
        code: 'FORBIDDEN',
        message: 'Khu vực phụ huynh chưa mở khóa.',
      );
    }
    beginFilePickCalls += 1;
    return const FilePickSessionInfo(
      allowed: true,
      packageName: 'com.android.documentsui',
      ttlMs: 180000,
    );
  }

  @override
  Future<bool> endFilePick() async {
    endFilePickCalls += 1;
    final expired = nextEndFilePickExpired;
    if (expired) {
      unlocked = false;
    }
    return expired;
  }

  @override
  Future<FilePickActiveStatus> isFilePickActive() async {
    return FilePickActiveStatus(
      active: !nextEndFilePickExpired,
      expired: nextEndFilePickExpired,
      remainingMs: nextEndFilePickExpired ? 0 : 120000,
    );
  }

  @override
  Future<String?> pickZipFile() async {
    if (!unlocked) {
      throw PlatformException(
        code: 'FORBIDDEN',
        message: 'Khu vực phụ huynh chưa mở khóa.',
      );
    }
    final override = pickZipOverride;
    if (override != null) {
      return override();
    }
    onPickFile?.call();
    return nextPickedZipPath;
  }

  @override
  Future<bool> saveBackupFile({
    required String fileName,
    required Uint8List bytes,
  }) async {
    if (saveBackupCancelled) return false;
    savedBackups.add(bytes);
    return true;
  }

  @override
  Future<void> sendBackupToTelegram({
    required String fileName,
    required Uint8List bytes,
  }) async {
    telegramBackups.add(bytes);
  }

  @override
  Future<void> queueDailyBackup({
    required String fileName,
    required Uint8List bytes,
  }) async {
    queuedBackups.add(bytes);
  }

  TelegramConfigSnapshot _telegramSnapshot() {
    final masked = _botToken.isEmpty
        ? ''
        : (_botToken.length <= 4
              ? '••••'
              : '••••${_botToken.substring(_botToken.length - 4)}');
    return TelegramConfigSnapshot(
      isConfigured: _botToken.isNotEmpty && _chatId.isNotEmpty,
      hasBotToken: _botToken.isNotEmpty,
      maskedToken: masked,
      chatId: _chatId,
      sendAfterSession: _sendAfterSession,
      sendDailySummary: _sendDailySummary,
      alertWrongPin: _alertWrongPin,
      notifyParentLogin: _notifyParentLogin,
      sendBackup: _sendBackup,
      pausedError: pausedTelegramError,
      pendingQueueCount: pendingTelegramQueue,
    );
  }

  @override
  Future<TelegramConfigSnapshot> getTelegramConfig() async =>
      _telegramSnapshot();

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
    final credentialsChanged =
        (botToken != null &&
            botToken.trim().isNotEmpty &&
            botToken.trim() != _botToken) ||
        (chatId != null && chatId.trim() != _chatId);
    if (botToken != null && botToken.trim().isNotEmpty) {
      _botToken = botToken.trim();
    }
    if (chatId != null) {
      _chatId = chatId.trim();
    }
    if (credentialsChanged || resumePaused) {
      pausedTelegramError = '';
    }
    if (sendAfterSession != null) _sendAfterSession = sendAfterSession;
    if (sendDailySummary != null) _sendDailySummary = sendDailySummary;
    if (alertWrongPin != null) _alertWrongPin = alertWrongPin;
    if (notifyParentLogin != null) _notifyParentLogin = notifyParentLogin;
    if (sendBackup != null) _sendBackup = sendBackup;
    return _telegramSnapshot();
  }

  @override
  Future<TelegramConfigSnapshot> clearTelegramConfig() async {
    _botToken = '';
    _chatId = '';
    _sendAfterSession = false;
    _sendDailySummary = false;
    _alertWrongPin = true;
    _notifyParentLogin = true;
    _hasCompletedInitialTest = false;
    pausedTelegramError = '';
    pendingTelegramQueue = 0;
    return _telegramSnapshot();
  }

  @override
  Future<List<TelegramChatCandidate>> findTelegramChatIds({
    String? botToken,
  }) async {
    final token = (botToken ?? '').trim().isNotEmpty
        ? botToken!.trim()
        : _botToken;
    if (token.isEmpty) {
      throw PlatformException(
        code: 'MISSING_TOKEN',
        message: 'Vui lòng nhập Bot Token trước.',
      );
    }
    return fakeChatCandidates;
  }

  @override
  Future<TelegramConfigSnapshot> sendTelegramTest({
    String? botToken,
    String? chatId,
  }) async {
    final token = (botToken ?? '').trim().isNotEmpty
        ? botToken!.trim()
        : _botToken;
    final chat = (chatId ?? '').trim().isNotEmpty ? chatId!.trim() : _chatId;
    if (token.isEmpty || chat.isEmpty) {
      throw PlatformException(
        code: 'MISSING_CONFIG',
        message: 'Vui lòng nhập đủ Bot Token và Chat ID.',
      );
    }
    _botToken = token;
    _chatId = chat;
    if (!_hasCompletedInitialTest) {
      _sendAfterSession = true;
      _sendDailySummary = true;
      _hasCompletedInitialTest = true;
    }
    pausedTelegramError = '';
    return _telegramSnapshot();
  }

  @override
  Future<void> recordSession(SessionReportPayload payload) async {
    recordedSessions.add(payload);
    if (recordSessionThrows) {
      throw PlatformException(code: 'CHANNEL_ERROR', message: 'Offline');
    }
  }

  UninstallGuardStatus uninstallGuard = const UninstallGuardStatus();

  @override
  Future<UninstallGuardStatus> getUninstallGuardStatus() async =>
      uninstallGuard;

  @override
  Future<void> enableUninstallGuard() async {
    uninstallGuard = const UninstallGuardStatus(active: true, wanted: true);
  }

  @override
  Future<void> disableUninstallGuard() async {
    uninstallGuard = const UninstallGuardStatus();
  }
}
