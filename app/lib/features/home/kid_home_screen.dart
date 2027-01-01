import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/guard/guard_bridge.dart';
import '../../core/guard/guard_state.dart';
import '../../core/parent/parent_bridge.dart';

class KidHomeScreen extends StatefulWidget {
  const KidHomeScreen({
    super.key,
    required this.guard,
    this.parent,
    this.debugMode = kDebugMode,
  });

  final GuardBridge guard;
  final ParentBridge? parent;
  final bool debugMode;

  @override
  State<KidHomeScreen> createState() => _KidHomeScreenState();
}

class _KidHomeScreenState extends State<KidHomeScreen>
    with WidgetsBindingObserver {
  late final Stream<GuardState> _state = widget.guard.watchState();
  GuardPermissions? _permissions;
  PinStatus? _pinStatus;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refreshPermissions());
    unawaited(_refreshPinStatus());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refreshPermissions());
      unawaited(_refreshPinStatus());
    }
  }

  Future<void> _refreshPinStatus() async {
    final parent = widget.parent;
    if (parent == null) return;
    try {
      final status = await parent.getPinStatus();
      if (!mounted) return;
      setState(() {
        _pinStatus = status;
      });
    } catch (_) {
      // Bỏ qua nếu kênh phụ huynh chưa sẵn sàng.
    }
  }

  Future<void> _openParent() async {
    await Navigator.pushNamed(context, Routes.parent);
    await _refreshPinStatus();
  }

  Future<void> _refreshPermissions() async {
    try {
      final status = await widget.guard.getPermissionsStatus();
      if (status.allGranted) {
        await widget.guard.startGuardService();
      }
      if (!mounted) return;
      setState(() {
        _permissions = status;
      });
    } catch (_) {
      // Bỏ qua nếu nền tảng chưa sẵn sàng; đồng hồ vẫn hiển thị từ stream.
    }
  }

  Future<void> _openOnboarding() async {
    await Navigator.pushNamed(context, Routes.onboarding);
    await _refreshPermissions();
  }

  Future<void> _setDebug120Seconds() async {
    try {
      await widget.guard.setDebugRemainingSeconds(120);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Không đặt được ví 120 giây.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final permissions = _permissions;

    return Scaffold(
      appBar: AppBar(
        title: const Text('BearTime'),
        actions: [
          IconButton(
            tooltip: 'Cấp quyền',
            icon: const Icon(Icons.verified_user_outlined),
            onPressed: _openOnboarding,
          ),
          IconButton(
            tooltip: 'Phụ huynh',
            icon: const Icon(Icons.lock_outline),
            onPressed: _openParent,
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            if (_pinStatus != null && !_pinStatus!.isSet)
              Card(
                color: colorScheme.secondaryContainer,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    children: [
                      Icon(
                        Icons.shield_outlined,
                        color: colorScheme.onSecondaryContainer,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Phụ huynh chưa đặt mã PIN',
                          style: text.bodyMedium?.copyWith(
                            color: colorScheme.onSecondaryContainer,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.tonal(
                        onPressed: _openParent,
                        child: const Text('Đặt PIN'),
                      ),
                    ],
                  ),
                ),
              ),
            if (permissions != null && !permissions.allGranted)
              Card(
                color: colorScheme.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        color: colorScheme.onErrorContainer,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Thiếu ${permissions.missingCount}/4 quyền hệ thống. '
                          'Cần cấp đủ quyền để BearTime đếm giờ và khóa máy.',
                          style: text.bodyMedium?.copyWith(
                            color: colorScheme.onErrorContainer,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: _openOnboarding,
                        child: const Text('Cấp quyền'),
                      ),
                    ],
                  ),
                ),
              ),
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  child: StreamBuilder<GuardState>(
                    stream: _state,
                    builder: (context, snapshot) {
                      final guardState = snapshot.data;
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text('Thời gian còn lại'),
                          const SizedBox(height: 8),
                          Text(
                            snapshot.hasError
                                ? 'Không đọc được ví phút'
                                : guardState?.remainingLabel ?? '--:--',
                            style: text.displayLarge,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _statusSummary(guardState),
                            textAlign: TextAlign.center,
                            style: text.bodyMedium,
                          ),
                          const SizedBox(height: 24),
                          SizedBox(
                            height: 56,
                            child: FilledButton.icon(
                              onPressed: () =>
                                  Navigator.pushNamed(context, Routes.quiz),
                              icon: const Icon(Icons.school_rounded, size: 24),
                              label: const Text(
                                'Học ngay',
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ),
                          if (widget.debugMode) ...[
                            const SizedBox(height: 16),
                            OutlinedButton(
                              onPressed: _setDebug120Seconds,
                              child: const Text('Debug: Đặt ví 120 giây'),
                            ),
                          ],
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _statusSummary(GuardState? state) {
    if (state == null) return 'Đang kết nối bộ đếm giờ...';
    if (state.isForceLocked) return 'Phụ huynh đang khóa máy.';
    if (state.remainingSeconds <= 0) {
      return 'Đã hết phút — học bài để mở thêm phút nhé.';
    }
    final earnedMin = state.earnedTodaySeconds ~/ 60;
    final usedMin = state.usedTodaySeconds ~/ 60;
    return 'Hôm nay đã kiếm $earnedMin phút • đã dùng $usedMin phút';
  }
}
