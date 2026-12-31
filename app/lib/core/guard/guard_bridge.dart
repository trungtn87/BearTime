import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'guard_state.dart';

/// Cổng duy nhất để Flutter nói chuyện với lõi khóa Kotlin.
abstract interface class GuardBridge {
  Stream<GuardState> watchState();

  Stream<String> watchNavigationRequests();

  Future<GuardState> getState();

  Future<GuardState> addRewardSeconds(int seconds);

  Future<GuardState> setForceLocked(bool locked);

  Future<GuardState> setDebugRemainingSeconds(int seconds);

  Future<GuardPermissions> getPermissionsStatus();

  Future<bool> openPermissionSettings(GuardPermissionType permission);

  Future<bool> startGuardService();
}

class ChannelGuardBridge implements GuardBridge {
  ChannelGuardBridge({@visibleForTesting bool? isDebugMode})
    : _isDebugMode = isDebugMode ?? kDebugMode {
    _control.setMethodCallHandler(_handleIncomingCall);
  }

  /// Tên kênh phải khớp với `GuardMethodHandler.kt`.
  static const controlChannelName = 'vn.kidguard/control';
  static const stateChannelName = 'vn.kidguard/state';
  static const maxSecondsPerCall = 86400;

  static const _control = MethodChannel(controlChannelName);
  static const _state = EventChannel(stateChannelName);

  final bool _isDebugMode;
  final _navigationController = StreamController<String>.broadcast();

  Future<void> _handleIncomingCall(MethodCall call) async {
    if (call.method == 'openRoute') {
      final args = call.arguments as Map<Object?, Object?>?;
      final route = args?['route'] as String?;
      if (route != null && route.isNotEmpty) {
        _navigationController.add(route);
      }
    }
  }

  @override
  Stream<GuardState> watchState() => _state.receiveBroadcastStream().map(
    (event) => GuardState.fromMap(event as Map<Object?, Object?>),
  );

  @override
  Stream<String> watchNavigationRequests() => _navigationController.stream;

  @override
  Future<GuardState> getState() async {
    final result = await _control.invokeMapMethod<Object?, Object?>('getState');
    return GuardState.fromMap(result!);
  }

  @override
  Future<GuardState> addRewardSeconds(int seconds) async {
    if (seconds <= 0 || seconds > maxSecondsPerCall) {
      throw ArgumentError.value(
        seconds,
        'seconds',
        'Must be between 1 and $maxSecondsPerCall',
      );
    }
    final result = await _control.invokeMapMethod<Object?, Object?>(
      'addRewardSeconds',
      {'seconds': seconds},
    );
    return GuardState.fromMap(result!);
  }

  @override
  Future<GuardState> setForceLocked(bool locked) async {
    final result = await _control.invokeMapMethod<Object?, Object?>(
      'setForceLocked',
      {'locked': locked},
    );
    return GuardState.fromMap(result!);
  }

  @override
  Future<GuardState> setDebugRemainingSeconds(int seconds) async {
    if (!_isDebugMode) {
      throw UnsupportedError(
        'setDebugRemainingSeconds is only available in debug builds',
      );
    }
    if (seconds < 0 || seconds > maxSecondsPerCall) {
      throw ArgumentError.value(
        seconds,
        'seconds',
        'Must be between 0 and $maxSecondsPerCall',
      );
    }
    final result = await _control.invokeMapMethod<Object?, Object?>(
      'setDebugRemainingSeconds',
      {'seconds': seconds},
    );
    return GuardState.fromMap(result!);
  }

  @override
  Future<GuardPermissions> getPermissionsStatus() async {
    final result = await _control.invokeMapMethod<Object?, Object?>(
      'getPermissionsStatus',
    );
    if (result == null) return const GuardPermissions.none();
    return GuardPermissions.fromMap(result);
  }

  @override
  Future<bool> openPermissionSettings(GuardPermissionType permission) async {
    final result = await _control.invokeMethod<bool>('openPermissionSettings', {
      'permission': permission.channelValue,
    });
    return result ?? false;
  }

  @override
  Future<bool> startGuardService() async {
    final result = await _control.invokeMethod<bool>('startGuardService');
    return result ?? false;
  }
}
