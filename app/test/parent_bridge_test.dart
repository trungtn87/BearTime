import 'package:beartime/core/parent/parent_bridge.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(ChannelParentBridge.parentChannelName);
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          switch (call.method) {
            case 'getPinStatus':
              return {'isSet': true, 'lockedRemainingMs': 0, 'attemptsLeft': 4};
            case 'setPin':
              return {'isSet': true, 'lockedRemainingMs': 0, 'attemptsLeft': 5};
            case 'verifyPin':
              final args = call.arguments as Map<Object?, Object?>;
              final ok = args['pin'] == '1234';
              return {
                'verified': ok,
                'isSet': true,
                'lockedRemainingMs': 0,
                'attemptsLeft': ok ? 5 : 3,
              };
            case 'changePin':
              final args = call.arguments as Map<Object?, Object?>;
              final ok = args['oldPin'] == '1234';
              return {
                'changed': ok,
                'isSet': true,
                'lockedRemainingMs': 0,
                'attemptsLeft': ok ? 5 : 2,
              };
            case 'lockParentSession':
              return true;
            default:
              return null;
          }
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('gửi đúng các lệnh PIN qua kênh vn.kidguard/parent', () async {
    final bridge = ChannelParentBridge();

    final status = await bridge.getPinStatus();
    expect(status.isSet, isTrue);
    expect(status.lockedRemainingMs, 0);
    expect(status.attemptsLeft, 4);

    final afterSet = await bridge.setPin('1234');
    expect(afterSet.isSet, isTrue);
    expect(afterSet.attemptsLeft, 5);

    final badVerify = await bridge.verifyPin('0000');
    expect(badVerify.verified, isFalse);
    expect(badVerify.status.attemptsLeft, 3);

    final goodVerify = await bridge.verifyPin('1234');
    expect(goodVerify.verified, isTrue);
    expect(goodVerify.status.attemptsLeft, 5);

    final changed = await bridge.changePin(oldPin: '1234', newPin: '567890');
    expect(changed.changed, isTrue);

    await bridge.lockParentSession();

    expect(calls.map((c) => c.method).toList(), [
      'getPinStatus',
      'setPin',
      'verifyPin',
      'verifyPin',
      'changePin',
      'lockParentSession',
    ]);
  });
}
