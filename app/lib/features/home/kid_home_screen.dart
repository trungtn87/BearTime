import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/guard/guard_bridge.dart';
import '../../core/guard/guard_state.dart';
import '../../core/parent/parent_bridge.dart';
import '../../core/policy/reward_policy.dart';
import '../kid_ui/bear.dart';
import '../kid_ui/kid_theme.dart';
import '../kid_ui/scene.dart';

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
    return Theme(
      data: kidThemeData,
      child: StreamBuilder<GuardState>(
        stream: _state,
        builder: (context, snapshot) {
          final state = snapshot.data;
          final isDay = state == null || !state.isLocked;
          return Scaffold(
            body: ForestScene(
              isDay: isDay,
              child: SafeArea(
                bottom: false,
                // Thẻ dưới luôn ghim ở đáy để nút "Học ngay" không bị khuất.
                child: Column(
                  children: [
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, box) => SingleChildScrollView(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              minHeight: box.maxHeight,
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Column(
                                  children: [
                                    _buildTopBar(isDay),
                                    ..._buildNotices(),
                                  ],
                                ),
                                _buildWallet(snapshot, isDay),
                                _buildBear(
                                  state,
                                  (box.maxHeight * 0.38).clamp(96, 216),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    _buildSheet(state),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildTopBar(bool isDay) {
    final ink = isDay ? KidColors.ink : Colors.white;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 6, 8, 0),
      child: Row(
        children: [
          Expanded(
            child: Text('BearTime', style: KidType.display(24, color: ink)),
          ),
          IconButton(
            tooltip: 'Cấp quyền',
            icon: Icon(Icons.verified_user_outlined, color: ink),
            onPressed: _openOnboarding,
          ),
          IconButton(
            tooltip: 'Phụ huynh',
            icon: Icon(Icons.lock_outline, color: ink),
            onPressed: _openParent,
          ),
        ],
      ),
    );
  }

  List<Widget> _buildNotices() {
    final permissions = _permissions;
    return [
      if (_pinStatus != null && !_pinStatus!.isSet)
        _Notice(
          icon: Icons.shield_outlined,
          text: 'Phụ huynh chưa đặt mã PIN',
          action: 'Đặt PIN',
          onPressed: _openParent,
        ),
      if (permissions != null && !permissions.allGranted)
        _Notice(
          icon: Icons.warning_amber_rounded,
          text:
              'Thiếu ${permissions.missingCount}/4 quyền hệ thống. '
              'Cần cấp đủ quyền để BearTime đếm giờ và khóa máy.',
          action: 'Cấp quyền',
          onPressed: _openOnboarding,
        ),
    ];
  }

  Widget _buildWallet(AsyncSnapshot<GuardState> snapshot, bool isDay) {
    final state = snapshot.data;
    final ink = isDay ? KidColors.ink : Colors.white;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
      child: Column(
        children: [
          Text(
            'Thời gian còn lại',
            style: KidType.body(16, color: ink, weight: FontWeight.w600),
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              snapshot.hasError
                  ? 'Không đọc được ví phút'
                  : state?.remainingLabel ?? '--:--',
              style: KidType.display(
                snapshot.hasError ? 28 : 84,
                color: ink,
                weight: 800,
                height: 1.1,
              ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
            ),
          ),
          Text(
            _statusSummary(state),
            textAlign: TextAlign.center,
            style: KidType.body(16, color: ink, weight: FontWeight.w600),
          ),
        ],
      ),
    );
  }

  /// Gấu và hũ mật ngồi ngay trên mép tấm thẻ dưới.
  Widget _buildBear(GuardState? state, double size) {
    final awake = state == null || !state.isLocked;
    final mood = awake ? BearMood.happy : BearMood.sleepy;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        PopIn(
          key: ValueKey(mood),
          from: 0.85,
          child: Bear(mood: mood, size: size),
        ),
        Transform.translate(
          offset: const Offset(-10, 0),
          child: HoneyJar(
            size: size * 0.55,
            level:
                (state?.remainingSeconds ?? 0) /
                RewardPolicy.defaultDailyCapSeconds,
          ),
        ),
      ],
    );
  }

  Widget _buildSheet(GuardState? state) {
    final earned = state?.earnedTodaySeconds ?? 0;
    const perCell = RewardPolicy.defaultRewardSeconds;
    const cap = RewardPolicy.defaultDailyCapSeconds;
    const cells = cap ~/ perCell;
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: KidColors.card,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(20, 20, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Mật hôm nay', style: KidType.display(20)),
                      Text(
                        '${earned ~/ 60} trên ${cap ~/ 60} phút',
                        style: KidType.body(15, color: KidColors.inkSoft),
                      ),
                    ],
                  ),
                ),
                for (var i = 0; i < cells; i++)
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: HoneyCell(
                      size: 46,
                      fill: (earned - i * perCell) / perCell,
                      emptyColor: KidColors.paper,
                      edgeColor: earned > i * perCell
                          ? KidColors.honeyDeep
                          : KidColors.cardEdge,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 18),
            ChunkyButton.label(
              onPressed: () => Navigator.pushNamed(context, Routes.quiz),
              icon: Icons.headphones_rounded,
              label: 'Học ngay',
              fontSize: 24,
              minHeight: 68,
            ),
            if (widget.debugMode) ...[
              const SizedBox(height: 8),
              TextButton(
                onPressed: _setDebug120Seconds,
                child: const Text('Debug: Đặt ví 120 giây'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _statusSummary(GuardState? state) {
    if (state == null) return 'Đang kết nối bộ đếm giờ...';
    if (state.isForceLocked) return 'Phụ huynh đang khóa máy.';
    if (state.remainingSeconds <= 0) {
      return 'Hết phút rồi, gấu ngủ gật. Học một bài để đánh thức gấu nhé!';
    }
    return 'Hôm nay đã dùng ${state.usedTodaySeconds ~/ 60} phút';
  }
}

class _Notice extends StatelessWidget {
  const _Notice({
    required this.icon,
    required this.text,
    required this.action,
    required this.onPressed,
  });

  final IconData icon;
  final String text;
  final String action;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: KidPanel(
        padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
        child: Row(
          children: [
            Icon(icon, color: KidColors.coralDeep),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                text,
                style: KidType.body(14, weight: FontWeight.w600),
              ),
            ),
            TextButton(onPressed: onPressed, child: Text(action)),
          ],
        ),
      ),
    );
  }
}
