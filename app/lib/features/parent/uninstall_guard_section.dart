import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/parent/parent_bridge.dart';

/// Bật/tắt khóa gỡ cài đặt trong khu vực phụ huynh (sau PIN).
class UninstallGuardSection extends StatefulWidget {
  const UninstallGuardSection({super.key, required this.parent});

  final ParentBridge parent;

  @override
  State<UninstallGuardSection> createState() => _UninstallGuardSectionState();
}

class _UninstallGuardSectionState extends State<UninstallGuardSection> {
  UninstallGuardStatus _status = const UninstallGuardStatus();
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final status = await widget.parent.getUninstallGuardStatus();
      if (mounted) setState(() => _status = status);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Không đọc được trạng thái khóa gỡ cài đặt.');
      }
    }
  }

  Future<void> _toggle(bool enable) async {
    setState(() => _error = null);
    try {
      if (enable) {
        await widget.parent.enableUninstallGuard();
      } else {
        await widget.parent.disableUninstallGuard();
      }
    } on PlatformException catch (e) {
      if (mounted) {
        setState(() => _error = e.message ?? 'Không đổi được khóa gỡ cài đặt.');
      }
      return;
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final removed = _status.wanted && !_status.active;
    final problem =
        _error ??
        (removed ? 'Khóa đã bị tắt mà không có mã PIN. Hãy bật lại.' : null);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SwitchListTile(
              key: const Key('uninstall_guard_switch'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Khóa gỡ cài đặt'),
              subtitle: const Text(
                'Phải nhập mã PIN mới gỡ được BearTime. '
                'Khi bật, chọn "Kích hoạt" ở trang Cài đặt vừa mở.',
              ),
              value: _status.active,
              onChanged: _toggle,
            ),
            if (problem != null)
              Text(
                problem,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
