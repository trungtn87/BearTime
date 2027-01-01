import 'dart:async';

import 'package:beartime/core/guard/guard_bridge.dart';
import 'package:beartime/core/guard/guard_state.dart';

class FakeGuardBridge implements GuardBridge {
  FakeGuardBridge({
    GuardState initialState = const GuardState(
      remainingSeconds: 120,
      earnedTodaySeconds: 0,
      usedTodaySeconds: 0,
      isForceLocked: false,
    ),
    GuardPermissions initialPermissions = const GuardPermissions.all(),
  }) : _state = initialState,
       permissions = initialPermissions;

  GuardState _state;
  GuardPermissions permissions;
  final openedPermissions = <GuardPermissionType>[];
  final debugRemainingCalls = <int>[];
  final rewardCalls = <int>[];
  final adjustCalls = <int>[];
  final forceLockCalls = <bool>[];
  int startServiceCalls = 0;
  Object? nextRewardError;
  Object? nextGetStateError;
  Future<void>? rewardDelayGate;

  final _stateController = StreamController<GuardState>.broadcast(sync: true);
  final _navController = StreamController<String>.broadcast(sync: true);

  void emitState(GuardState next) {
    _state = next;
    _stateController.add(next);
  }

  void emitNavigation(String route) {
    _navController.add(route);
  }

  void dispose() {
    _stateController.close();
    _navController.close();
  }

  @override
  Stream<GuardState> watchState() => Stream<GuardState>.multi((controller) {
    controller.add(_state);
    final sub = _stateController.stream.listen(
      controller.addSync,
      onError: controller.addErrorSync,
      onDone: controller.closeSync,
    );
    controller.onCancel = sub.cancel;
  }, isBroadcast: true);

  @override
  Stream<String> watchNavigationRequests() => _navController.stream;

  @override
  Future<GuardState> getState() async {
    final err = nextGetStateError;
    if (err != null) {
      nextGetStateError = null;
      throw err;
    }
    return _state;
  }

  @override
  Future<GuardState> addRewardSeconds(int seconds) async {
    final gate = rewardDelayGate;
    if (gate != null) {
      rewardDelayGate = null;
      await gate;
    }
    final err = nextRewardError;
    if (err != null) {
      nextRewardError = null;
      throw err;
    }
    rewardCalls.add(seconds);
    final next = GuardState(
      remainingSeconds: _state.remainingSeconds + seconds,
      earnedTodaySeconds: _state.earnedTodaySeconds + seconds,
      usedTodaySeconds: _state.usedTodaySeconds,
      isForceLocked: _state.isForceLocked,
      lastResetDate: _state.lastResetDate,
    );
    emitState(next);
    return next;
  }

  @override
  Future<GuardAdjustmentResult> adjustRemainingSeconds(int delta) async {
    if (delta == 0 || delta < -3600 || delta > 3600) {
      throw ArgumentError.value(delta, 'delta');
    }
    adjustCalls.add(delta);
    final oldRemaining = _state.remainingSeconds;
    final newRemaining = (oldRemaining + delta).clamp(0, 86400);
    final applied = newRemaining - oldRemaining;
    final next = GuardState(
      remainingSeconds: newRemaining,
      earnedTodaySeconds: _state.earnedTodaySeconds,
      usedTodaySeconds: _state.usedTodaySeconds,
      isForceLocked: _state.isForceLocked,
      lastResetDate: _state.lastResetDate,
    );
    emitState(next);
    return GuardAdjustmentResult(state: next, appliedSeconds: applied);
  }

  @override
  Future<GuardState> setForceLocked(bool locked) async {
    forceLockCalls.add(locked);
    final next = GuardState(
      remainingSeconds: _state.remainingSeconds,
      earnedTodaySeconds: _state.earnedTodaySeconds,
      usedTodaySeconds: _state.usedTodaySeconds,
      isForceLocked: locked,
      lastResetDate: _state.lastResetDate,
    );
    emitState(next);
    return next;
  }

  @override
  Future<GuardState> setDebugRemainingSeconds(int seconds) async {
    debugRemainingCalls.add(seconds);
    final next = GuardState(
      remainingSeconds: seconds,
      earnedTodaySeconds: _state.earnedTodaySeconds,
      usedTodaySeconds: _state.usedTodaySeconds,
      isForceLocked: _state.isForceLocked,
      lastResetDate: _state.lastResetDate,
    );
    emitState(next);
    return next;
  }

  @override
  Future<GuardPermissions> getPermissionsStatus() async => permissions;

  @override
  Future<bool> openPermissionSettings(GuardPermissionType permission) async {
    openedPermissions.add(permission);
    return true;
  }

  @override
  Future<bool> startGuardService() async {
    startServiceCalls += 1;
    return true;
  }
}
