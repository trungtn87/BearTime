import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/guard/guard_bridge.dart';
import '../../core/guard/guard_state.dart';

/// Màn hình kiểm tra và hướng dẫn cấp 4 quyền hệ thống cho BearTime.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key, required this.guard});

  final GuardBridge guard;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen>
    with WidgetsBindingObserver {
  GuardPermissions _permissions = const GuardPermissions.none();
  bool _loading = true;
  bool _serviceStarted = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refreshPermissions());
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
    }
  }

  Future<void> _refreshPermissions() async {
    try {
      final status = await widget.guard.getPermissionsStatus();
      var started = _serviceStarted;
      if (status.allGranted) {
        started = await widget.guard.startGuardService();
      } else {
        started = false;
      }
      if (!mounted) return;
      setState(() {
        _permissions = status;
        _serviceStarted = started;
        _loading = false;
        _error = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Không kiểm tra được trạng thái quyền trên thiết bị này.';
      });
    }
  }

  Future<void> _openPermission(GuardPermissionType permission) async {
    try {
      await widget.guard.openPermissionSettings(permission);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Không mở được trang cài đặt quyền trên máy này.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Cấp quyền hệ thống'),
        actions: [
          IconButton(
            tooltip: 'Kiểm tra lại',
            icon: const Icon(Icons.refresh),
            onPressed: _refreshPermissions,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _buildStatusBanner(colorScheme, textTheme),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: TextStyle(color: colorScheme.error)),
          ],
          const SizedBox(height: 16),
          Text('4 quyền cần cấp', style: textTheme.titleMedium),
          const SizedBox(height: 8),
          _PermissionTile(
            icon: Icons.bar_chart_outlined,
            title: 'Truy cập dữ liệu sử dụng',
            description: 'Nhận biết ứng dụng đang mở để trừ phút chính xác, kể cả khi xem video dài.',
            granted: _permissions.usageStats,
            onOpen: () => _openPermission(GuardPermissionType.usageStats),
          ),
          _PermissionTile(
            icon: Icons.layers_outlined,
            title: 'Hiển thị trên ứng dụng khác',
            description: 'Hiện màn hình khóa toàn màn hình khi hết phút hoặc khi phụ huynh khóa máy.',
            granted: _permissions.overlay,
            onOpen: () => _openPermission(GuardPermissionType.overlay),
          ),
          _PermissionTile(
            icon: Icons.notifications_outlined,
            title: 'Thông báo',
            description: 'Giữ dịch vụ đếm giờ chạy liên tục ở nền và hiển thị số phút còn lại.',
            granted: _permissions.notifications,
            onOpen: () => _openPermission(GuardPermissionType.notifications),
          ),
          _PermissionTile(
            icon: Icons.battery_saver_outlined,
            title: 'Bỏ tối ưu pin',
            description: 'Tránh việc hệ thống tự tắt dịch vụ đếm giờ khi bé đang dùng ứng dụng khác.',
            granted: _permissions.batteryOptimization,
            onOpen: () =>
                _openPermission(GuardPermissionType.batteryOptimization),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.info_outline, color: colorScheme.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'APK cài ngoài: Cho phép cài đặt bị hạn chế',
                          style: textTheme.titleSmall,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Trên Android 13–15, nếu mục "Truy cập dữ liệu sử dụng" hoặc '
                    '"Hiển thị trên ứng dụng khác" bị mờ và báo Cài đặt bị hạn chế:\n'
                    '1. Mở Thông tin ứng dụng của BearTime.\n'
                    '2. Nhấn biểu tượng menu (⋮) ở góc trên bên phải.\n'
                    '3. Chọn "Cho phép cài đặt bị hạn chế", xác nhận mật khẩu máy rồi quay lại bật quyền.',
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: () =>
                        _openPermission(GuardPermissionType.appDetails),
                    icon: const Icon(Icons.settings_applications_outlined),
                    label: const Text('Mở thông tin ứng dụng'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.family_restroom_outlined,
                        color: colorScheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Phối hợp với Google Family Link',
                          style: textTheme.titleSmall,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    '• Đặt khung giờ được dùng máy, giờ đi ngủ và cho phép/chặn từng ứng dụng trong Google Family Link.\n'
                    '• Đặt BearTime ở chế độ "Luôn cho phép" trong Family Link để bé vẫn mở được BearTime làm bài học đổi phút.\n'
                    '• BearTime chỉ kiểm soát số phút sử dụng bên trong khung giờ đó.',
                  ),
                ],
              ),
            ),
          ),
          if (_permissions.allGranted && Navigator.canPop(context)) ...[
            const SizedBox(height: 20),
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Xong, về màn hình chính'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildStatusBanner(ColorScheme colorScheme, TextTheme textTheme) {
    if (_loading) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(16),
          child: Row(
            children: [
              SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              SizedBox(width: 12),
              Text('Đang kiểm tra trạng thái quyền...'),
            ],
          ),
        ),
      );
    }

    final ready = _permissions.allGranted;
    return Card(
      color: ready
          ? colorScheme.primaryContainer
          : colorScheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Icon(
              ready ? Icons.verified_user : Icons.shield_outlined,
              color: ready
                  ? colorScheme.onPrimaryContainer
                  : colorScheme.onSecondaryContainer,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                ready
                    ? (_serviceStarted
                          ? 'Đã đủ 4/4 quyền — dịch vụ đếm giờ đang chạy.'
                          : 'Đã đủ 4/4 quyền — sẵn sàng khởi động dịch vụ đếm giờ.')
                    : 'Đã cấp ${_permissions.grantedCount}/4 quyền. Cấp đủ cả 4 quyền để BearTime tự đếm giờ và khóa máy.',
                style: textTheme.bodyMedium?.copyWith(
                  color: ready
                      ? colorScheme.onPrimaryContainer
                      : colorScheme.onSecondaryContainer,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PermissionTile extends StatelessWidget {
  const _PermissionTile({
    required this.icon,
    required this.title,
    required this.description,
    required this.granted,
    required this.onOpen,
  });

  final IconData icon;
  final String title;
  final String description;
  final bool granted;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: colorScheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                Chip(
                  label: Text(granted ? 'Đã cấp' : 'Chưa cấp'),
                  backgroundColor: granted
                      ? colorScheme.primaryContainer
                      : colorScheme.errorContainer,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(description),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: granted
                  ? OutlinedButton(
                      onPressed: onOpen,
                      child: const Text('Mở cài đặt'),
                    )
                  : FilledButton(
                      onPressed: onOpen,
                      child: const Text('Cấp quyền'),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
