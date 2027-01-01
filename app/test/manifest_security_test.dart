import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('AndroidManifest chính và release đáp ứng yêu cầu bảo mật Phase 4', () {
    final mainManifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    final releaseManifest = File('android/app/src/release/AndroidManifest.xml')
        .readAsStringSync();

    expect(mainManifest, contains('android.permission.INTERNET'));
    expect(mainManifest, contains('android:allowBackup="false"'));
    expect(mainManifest, contains('android:usesCleartextTraffic="false"'));
    expect(mainManifest, contains('android.intent.action.OPEN_DOCUMENT'));

    expect(releaseManifest, isNot(contains('tools:node="remove"')));
  });
}
