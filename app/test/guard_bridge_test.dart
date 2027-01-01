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
          final args = call.arguments as Map<Object?, Object?>?;
          switch (call.method) {
            case 'getState':
              return {
                'remainingSeconds': 180,
                'earnedTodaySeconds': 900,
                'usedTodaySeconds': 720,
                'isForceLocked': false,
                'lastResetDate': '2026-12-31',
              };
            case 'addRewardSeconds':
              final seconds = args!['seconds']! as int;
              return {
                'remainingSeconds': seconds,
                'earnedTodaySeconds': seconds,
                'usedTodaySeconds': 0,
                'isForceLocked': false,
                'lastResetDate': '2026-12-31',
              };
            case 'adjustRemainingSeconds':
              final delta = args!['delta']! as int;
              final next = (180 + delta).clamp(0, 86400);
              return {
                'remainingSeconds': next,
                'earnedTodaySeconds': 900,
                'usedTodaySeconds': 720,
                'isForceLocked': false,
                'lastResetDate': '2026-12-31',
                'appliedSeconds': next - 180,
              };
            case 'setForceLocked':
              return {
                'remainingSeconds': 60,
                'earnedTodaySeconds': 60,
                'usedTodaySeconds': 0,
                'isForceLocked': args!['locked']! as bool,
                'lastResetDate': '2026-12-31',
              };
            case 'setDebugRemainingSeconds':
              return {
                'remainingSeconds': args!['seconds']! as int,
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

    final current = await bridge.getState();
    expect(current.earnedTodaySeconds, 900);
    expect(current.lastResetDate, '2026-12-31');

    final rewarded = await bridge.addRewardSeconds(300);
    expect(rewarded.remainingSeconds, 300);

    final adjusted = await bridge.adjustRemainingSeconds(-600);
    expect(adjusted.state.remainingSeconds, 0);
    expect(adjusted.state.earnedTodaySeconds, 900);
    expect(adjusted.appliedSeconds, -180);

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
      'getState',
      'addRewardSeconds',
      'adjustRemainingSeconds',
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
        debugBridge.adjustRemainingSeconds(0),
        throwsArgumentError,
      );
      await expectLater(
        debugBridge.adjustRemainingSeconds(3601),
        throwsArgumentError,
      );
      await expectLater(
        debugBridge.adjustRemainingSeconds(-3601),
        throwsArgumentError,
      );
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
      ServicesBinding.instance.channelBuffers.push(
        ChannelGuardBridge.controlChannelName,
        codec.encodeMethodCall(
          const MethodCall('openRoute', {'route': '/quiz'}),
        ),
        (_) {},
      );
      expect(await routeFuture, '/quiz');
    },
  );

  test('watchState dùng chung một luồng EventChannel: đóng listener thứ hai không làm đứng listener đầu và listener mới nhận ngay giá trị cuối', () async {
    var listenCount = 0;
    var cancelCount = 0;
    MockStreamHandlerEventSink? activeSink;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
          const EventChannel(stateChannelName),
          MockStreamHandler.inline(
            onListen: (arguments, events) {
              listenCount += 1;
              activeSink = events;
            },
            onCancel: (arguments) {
              cancelCount += 1;
              activeSink = null;
            },
          ),
        );

    final bridge = ChannelGuardBridge(isDebugMode: true);
    final received1 = <GuardState>[];
    final received2 = <GuardState>[];

    final sub1 = bridge.watchState().listen(received1.add);
    await Future<void>.delayed(Duration.zero);
    expect(listenCount, 1);
    expect(activeSink, isNotNull);

    activeSink!.success({
      'remainingSeconds': 120,
      'earnedTodaySeconds': 0,
      'usedTodaySeconds': 0,
      'isForceLocked': false,
      'lastResetDate': '2026-12-31',
    });
    await Future<void>.delayed(Duration.zero);
    expect(received1.map((s) => s.remainingSeconds), [120]);

    // Listener thứ hai (như QuizScreen) dùng chung luồng và nhận ngay giá trị cuối 120.
    final sub2 = bridge.watchState().listen(received2.add);
    await Future<void>.delayed(Duration.zero);
    expect(listenCount, 1);
    expect(received2.map((s) => s.remainingSeconds), [120]);

    // Đóng listener thứ hai không được gọi onCancel xuống Kotlin.
    await sub2.cancel();
    await Future<void>.delayed(Duration.zero);
    expect(cancelCount, 0);
    expect(activeSink, isNotNull);

    // Sự kiện tiếp theo vẫn tới listener đầu (đồng hồ màn hình chính không bị đứng).
    activeSink!.success({
      'remainingSeconds': 119,
      'earnedTodaySeconds': 0,
      'usedTodaySeconds': 1,
      'isForceLocked': false,
      'lastResetDate': '2026-12-31',
    });
    await Future<void>.delayed(Duration.zero);
    expect(received1.map((s) => s.remainingSeconds), [120, 119]);

    // Chỉ khi listener cuối cùng hủy mới hủy xuống EventChannel.
    await sub1.cancel();
    await Future<void>.delayed(Duration.zero);
    expect(cancelCount, 1);
  });
}
