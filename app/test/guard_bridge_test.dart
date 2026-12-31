import 'package:beartime/core/guard/guard_bridge.dart';
import 'package:beartime/core/guard/guard_state.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const controlChannel = MethodChannel(ChannelGuardBridge.controlChannelName);
  const stateChannelName = ChannelGuardBridge.stateChannelName;
  final recordedCalls = <MethodCall>[];

  setUp(() {
    recordedCalls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(controlChannel, (call) async {
          recordedCalls.add(call);
          switch (call.method) {
            case 'addRewardSeconds':
              return {
                'remainingSeconds': call.arguments['seconds'] as int,
                'earnedTodaySeconds': call.arguments['seconds'] as int,
                'usedTodaySeconds': 0,
                'isForceLocked': false,
                'lastResetDate': '2026-12-31',
              };
            case 'setForceLocked':
              return {
                'remainingSeconds': 60,
                'earnedTodaySeconds': 60,
                'usedTodaySeconds': 0,
                'isForceLocked': call.arguments['locked'] as bool,
                'lastResetDate': '2026-12-31',
              };
            case 'setDebugRemainingSeconds':
              return {
                'remainingSeconds': call.arguments['seconds'] as int,
                'earnedTodaySeconds': 0,
                'usedTodaySeconds': 0,
                'isForceLocked': false,
                'lastResetDate': '2026-12-31',
              };
            case 'getPermissionsStatus':
              return {
                'usageStats': true,
                'overlay': false,
                'notifications': true,
                'batteryOptimization': true,
              };
            case 'openPermissionSettings':
            case 'startGuardService':
              return true;
            default:
              return null;
          }
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(controlChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(const EventChannel(stateChannelName), null);
  });

  test('gửi đúng lệnh và đọc kết quả qua vn.kidguard/control', () async {
    final bridge = ChannelGuardBridge(isDebugMode: true);

    final rewarded = await bridge.addRewardSeconds(300);
    expect(rewarded.remainingSeconds, 300);

    final locked = await bridge.setForceLocked(true);
    expect(locked.isForceLocked, isTrue);

    final debugState = await bridge.setDebugRemainingSeconds(120);
    expect(debugState.remainingSeconds, 120);

    final perms = await bridge.getPermissionsStatus();
    expect(perms.usageStats, isTrue);
    expect(perms.overlay, isFalse);
    expect(perms.allGranted, isFalse);

    expect(
      await bridge.openPermissionSettings(GuardPermissionType.overlay),
      isTrue,
    );
    expect(await bridge.startGuardService(), isTrue);

    expect(recordedCalls.map((c) => c.method).toList(), [
      'addRewardSeconds',
      'setForceLocked',
      'setDebugRemainingSeconds',
      'getPermissionsStatus',
      'openPermissionSettings',
      'startGuardService',
    ]);
  });

  test(
    'chặn đầu vào không hợp lệ và từ chối lệnh debug ở bản release',
    () async {
      final debugBridge = ChannelGuardBridge(isDebugMode: true);
      await expectLater(debugBridge.addRewardSeconds(0), throwsArgumentError);
      await expectLater(debugBridge.addRewardSeconds(-10), throwsArgumentError);
      await expectLater(
        debugBridge.setDebugRemainingSeconds(-1),
        throwsArgumentError,
      );

      final releaseBridge = ChannelGuardBridge(isDebugMode: false);
      await expectLater(
        releaseBridge.setDebugRemainingSeconds(120),
        throwsUnsupportedError,
      );
      expect(recordedCalls, isEmpty);
    },
  );

  test(
    'nhận luồng trạng thái từ vn.kidguard/state và yêu cầu mở route',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockStreamHandler(
            const EventChannel(stateChannelName),
            MockStreamHandler.inline(
              onListen: (arguments, events) {
                events.success({
                  'remainingSeconds': 95,
                  'earnedTodaySeconds': 120,
                  'usedTodaySeconds': 25,
                  'isForceLocked': false,
                  'lastResetDate': '2026-12-31',
                });
              },
            ),
          );

      final bridge = ChannelGuardBridge(isDebugMode: true);
      final firstState = await bridge.watchState().first;
      expect(firstState.remainingLabel, '01:35');

      final routeFuture = bridge.watchNavigationRequests().first;
      const codec = StandardMethodCodec();
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            ChannelGuardBridge.controlChannelName,
            codec.encodeMethodCall(
              const MethodCall('openRoute', {'route': '/quiz'}),
            ),
            (_) {},
          );
      expect(await routeFuture, '/quiz');
    },
  );
}
