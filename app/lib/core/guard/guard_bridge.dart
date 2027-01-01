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

  Future<GuardAdjustmentResult> adjustRemainingSeconds(int delta);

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
  static const minAdjustDeltaSeconds = -3600;
  static const maxAdjustDeltaSeconds = 3600;

  static const _control = MethodChannel(controlChannelName);
  static const _state = EventChannel(stateChannelName);

  final bool _isDebugMode;
  final _navigationController = StreamController<String>.broadcast();
  final _stateController = StreamController<GuardState>.broadcast();
  StreamSubscription<Object?>? _stateChannelSubscription;
  GuardState? _lastState;
  int _stateListenerCount = 0;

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
  Stream<GuardState> watchState() {
    return Stream<GuardState>.multi((controller) {
      final cached = _lastState;
      if (cached != null) {
        controller.add(cached);
      }
      final sub = _stateController.stream.listen(
        controller.add,
        onError: controller.addError,
        onDone: controller.close,
      );
      _attachStateChannel();
      controller.onCancel = () async {
        await sub.cancel();
        await _detachStateChannel();
      };
    }, isBroadcast: true);
  }

  void _attachStateChannel() {
    _stateListenerCount += 1;
    if (_stateChannelSubscription != null) return;
    _stateChannelSubscription = _state.receiveBroadcastStream().listen(
      (event) {
        final state = GuardState.fromMap(event as Map<Object?, Object?>);
        _lastState = state;
        if (!_stateController.isClosed) {
          _stateController.add(state);
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        if (!_stateController.isClosed) {
          _stateController.addError(error, stackTrace);
        }
      },
      onDone: () {
        _stateChannelSubscription = null;
      },
    );
  }

  Future<void> _detachStateChannel() async {
    if (_stateListenerCount > 0) {
      _stateListenerCount -= 1;
    }
    if (_stateListenerCount == 0 && _stateChannelSubscription != null) {
      final sub = _stateChannelSubscription;
      _stateChannelSubscription = null;
      await sub?.cancel();
    }
  }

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
  Future<GuardAdjustmentResult> adjustRemainingSeconds(int delta) async {
    if (delta == 0 ||
        delta < minAdjustDeltaSeconds ||
        delta > maxAdjustDeltaSeconds) {
      throw ArgumentError.value(
        delta,
        'delta',
        'Must be non-zero and between $minAdjustDeltaSeconds and $maxAdjustDeltaSeconds',
      );
    }
    final result = await _control.invokeMapMethod<Object?, Object?>(
      'adjustRemainingSeconds',
      {'delta': delta},
    );
    return GuardAdjustmentResult.fromMap(result!);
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
