import 'package:flutter/services.dart';

import 'guard_state.dart';

/// Cổng duy nhất để Flutter nói chuyện với lõi khóa Kotlin.
///
/// Phase 2 bổ sung các lệnh ghi (cộng phút, khóa ngay, đồng bộ cấu hình).
abstract interface class GuardBridge {
  Stream<GuardState> watchState();
}

class ChannelGuardBridge implements GuardBridge {
  /// Tên kênh phải khớp với `GuardMethodHandler.kt`.
  static const _state = EventChannel('vn.kidguard/state');

  @override
  Stream<GuardState> watchState() => _state.receiveBroadcastStream().map(
    (event) => GuardState.fromMap(event as Map<Object?, Object?>),
  );
}
