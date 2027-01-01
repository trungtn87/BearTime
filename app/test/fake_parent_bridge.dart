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
    onPickFile?.call();
    return nextPickedZipPath;
  }
}
