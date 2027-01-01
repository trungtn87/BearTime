import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/guard/guard_bridge.dart';
import '../../core/parent/parent_bridge.dart';

/// Khu vực phụ huynh được bảo vệ trực tiếp bằng mã PIN.
///
/// Vào `/parent` bằng bất kỳ đường nào cũng phải qua chốt PIN tại chính màn hình này.
/// Khi rời màn hình hoặc app xuống nền, khu vực phụ huynh khóa lại ngay lập tức.
class ParentScreen extends StatefulWidget {
  const ParentScreen({super.key, required this.guard, required this.parent});

  final GuardBridge guard;
  final ParentBridge parent;

  @override
  State<ParentScreen> createState() => _ParentScreenState();
}

class _ParentScreenState extends State<ParentScreen>
    with WidgetsBindingObserver {
  final _pinCreateController = TextEditingController();
  final _pinConfirmController = TextEditingController();
  final _pinVerifyController = TextEditingController();

  final _oldPinController = TextEditingController();
  final _newPinController = TextEditingController();
  final _confirmNewPinController = TextEditingController();

  PinStatus? _pinStatus;
  bool _loadingStatus = true;
  bool _submittingPin = false;
  bool _unlocked = false;
  String? _pinError;

  bool _changingPin = false;
  String? _changePinMessage;
  bool _changePinIsError = false;

  Timer? _lockoutTimer;
  int _lockoutDisplaySeconds = 0;

  // Sẽ mở rộng ở Mục 4 khi mở trình chọn file hệ thống.
  final bool _isPickingFile = false;

  static final _pinDigitsRegex = RegExp(r'^[0-9]{4,6}$');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_loadPinStatus());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _lockoutTimer?.cancel();
    _pinCreateController.dispose();
    _pinConfirmController.dispose();
    _pinVerifyController.dispose();
    _oldPinController.dispose();
    _newPinController.dispose();
    _confirmNewPinController.dispose();
    unawaited(_lockSessionQuietly());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      if (!_isPickingFile) {
        _lockImmediately();
      }
    } else if (state == AppLifecycleState.resumed && !_unlocked) {
      unawaited(_loadPinStatus());
    }
  }

  Future<void> _lockSessionQuietly() async {
    try {
      await widget.parent.lockParentSession();
    } catch (_) {
      // Bỏ qua nếu kênh đã đóng khi thoát màn hình.
    }
  }

  void _lockImmediately() {
    final wasUnlocked = _unlocked;
    _unlocked = false;
    _pinVerifyController.clear();
    _oldPinController.clear();
    _newPinController.clear();
    _confirmNewPinController.clear();
    unawaited(_lockSessionQuietly());
    if (mounted && wasUnlocked) {
      setState(() {
        _pinError = null;
      });
      unawaited(_loadPinStatus());
    }
  }

  Future<void> _loadPinStatus() async {
    try {
      final status = await widget.parent.getPinStatus();
      if (!mounted) return;
      _applyPinStatus(status);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingStatus = false;
        _pinError = 'Không đọc được trạng thái mã PIN từ hệ thống.';
      });
    }
  }

  void _applyPinStatus(PinStatus status) {
    _lockoutTimer?.cancel();
    final remainingSec = status.lockedRemainingMs > 0
        ? ((status.lockedRemainingMs + 999) ~/ 1000)
        : 0;
    setState(() {
      _pinStatus = status;
      _loadingStatus = false;
      _lockoutDisplaySeconds = remainingSec;
    });
    if (remainingSec > 0) {
      _lockoutTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted) {
          timer.cancel();
          return;
        }
        if (_lockoutDisplaySeconds <= 1) {
          timer.cancel();
          setState(() {
            _lockoutDisplaySeconds = 0;
          });
          unawaited(_loadPinStatus());
        } else {
          setState(() {
            _lockoutDisplaySeconds -= 1;
          });
        }
      });
    }
  }

  Future<void> _handleCreatePin() async {
    if (_submittingPin) return;
    final pin = _pinCreateController.text.trim();
    final confirm = _pinConfirmController.text.trim();

    if (!_pinDigitsRegex.hasMatch(pin)) {
      setState(() {
        _pinError = 'Mã PIN phải gồm 4 đến 6 chữ số.';
      });
      return;
    }
    if (pin != confirm) {
      setState(() {
        _pinError = 'Hai lần nhập mã PIN chưa khớp.';
      });
      return;
    }

    setState(() {
      _submittingPin = true;
      _pinError = null;
    });

    try {
      final status = await widget.parent.setPin(pin);
      if (!mounted) return;
      _pinCreateController.clear();
      _pinConfirmController.clear();
      _applyPinStatus(status);
      setState(() {
        _submittingPin = false;
        _unlocked = true;
      });
    } on PlatformException catch (e) {
      if (!mounted) return;
      setState(() {
        _submittingPin = false;
        _pinError = e.message ?? 'Không đặt được mã PIN.';
      });
      unawaited(_loadPinStatus());
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _submittingPin = false;
        _pinError = 'Không đặt được mã PIN.';
      });
    }
  }

  Future<void> _handleVerifyPin() async {
    if (_submittingPin) return;
    if (_lockoutDisplaySeconds > 0) return;

    final pin = _pinVerifyController.text.trim();
    if (!_pinDigitsRegex.hasMatch(pin)) {
      setState(() {
        _pinError = 'Mã PIN phải gồm 4 đến 6 chữ số.';
      });
      return;
    }

    setState(() {
      _submittingPin = true;
      _pinError = null;
    });

    try {
      final res = await widget.parent.verifyPin(pin);
      if (!mounted) return;
      _pinVerifyController.clear();
      _applyPinStatus(res.status);
      setState(() {
        _submittingPin = false;
        if (res.verified) {
          _unlocked = true;
          _pinError = null;
        } else if (res.status.isLocked) {
          _pinError = 'Sai quá 5 lần. Tạm khóa nhập mã PIN.';
        } else {
          _pinError =
              'Mã PIN chưa đúng. Còn ${res.status.attemptsLeft} lần thử.';
        }
      });
    } on PlatformException catch (e) {
      if (!mounted) return;
      setState(() {
        _submittingPin = false;
        _pinError = e.message ?? 'Không kiểm tra được mã PIN.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _submittingPin = false;
        _pinError = 'Không kiểm tra được mã PIN.';
      });
    }
  }

  Future<void> _handleChangePin() async {
    if (_changingPin) return;
    final oldPin = _oldPinController.text.trim();
    final newPin = _newPinController.text.trim();
    final confirmNewPin = _confirmNewPinController.text.trim();

    if (!_pinDigitsRegex.hasMatch(oldPin)) {
      setState(() {
        _changePinIsError = true;
        _changePinMessage = 'Mã PIN hiện tại phải gồm 4 đến 6 chữ số.';
      });
      return;
    }
    if (!_pinDigitsRegex.hasMatch(newPin)) {
      setState(() {
        _changePinIsError = true;
        _changePinMessage = 'Mã PIN mới phải gồm 4 đến 6 chữ số.';
      });
      return;
    }
    if (newPin != confirmNewPin) {
      setState(() {
        _changePinIsError = true;
        _changePinMessage = 'Nhập lại mã PIN mới chưa khớp.';
      });
      return;
    }

    setState(() {
      _changingPin = true;
      _changePinMessage = null;
    });

    try {
      final res = await widget.parent.changePin(oldPin: oldPin, newPin: newPin);
      if (!mounted) return;
      _oldPinController.clear();
      _newPinController.clear();
      _confirmNewPinController.clear();
      _applyPinStatus(res.status);

      if (res.changed) {
        setState(() {
          _changingPin = false;
          _changePinIsError = false;
          _changePinMessage = 'Đã đổi mã PIN thành công.';
        });
      } else if (res.status.isLocked) {
        setState(() {
          _changingPin = false;
          _unlocked = false;
          _pinError = 'Sai mã PIN cũ 5 lần. Tạm khóa nhập mã PIN.';
        });
        unawaited(_lockSessionQuietly());
      } else {
        setState(() {
          _changingPin = false;
          _changePinIsError = true;
          _changePinMessage =
              'Mã PIN cũ không đúng. Còn ${res.status.attemptsLeft} lần thử.';
        });
      }
    } on PlatformException catch (e) {
      if (!mounted) return;
      setState(() {
        _changingPin = false;
        _changePinIsError = true;
        _changePinMessage = e.message ?? 'Không đổi được mã PIN.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _changingPin = false;
        _changePinIsError = true;
        _changePinMessage = 'Không đổi được mã PIN.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Phụ huynh'),
        actions: [
          if (_unlocked)
            IconButton(
              tooltip: 'Khóa khu vực phụ huynh',
              icon: const Icon(Icons.lock_outline),
              onPressed: _lockImmediately,
            ),
        ],
      ),
      body: SafeArea(child: _buildBody(context)),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loadingStatus) {
      return const Center(child: CircularProgressIndicator());
    }

    if (!_unlocked) {
      final status = _pinStatus;
      if (status == null) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(_pinError ?? 'Không thể kiểm tra mã PIN.'),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: _loadPinStatus,
                  child: const Text('Thử lại'),
                ),
              ],
            ),
          ),
        );
      }
      return status.isSet
          ? _buildVerifyPinView(context, status)
          : _buildCreatePinView(context);
    }

    return _buildDashboardView(context);
  }

  Widget _buildCreatePinView(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Icon(Icons.shield_outlined, size: 48, color: colorScheme.primary),
          const SizedBox(height: 12),
          Text(
            'Tạo mã PIN phụ huynh',
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.bold,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            'Đặt mã PIN từ 4 đến 6 chữ số để bảo vệ khu vực phụ huynh. '
            'Lưu ý: nếu quên PIN, bạn sẽ phải xóa dữ liệu ứng dụng và mất lịch sử học.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 20),
          TextField(
            key: const Key('pin_create_input'),
            controller: _pinCreateController,
            keyboardType: TextInputType.number,
            obscureText: true,
            maxLength: 6,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(
              labelText: 'Mã PIN (4–6 chữ số)',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('pin_confirm_input'),
            controller: _pinConfirmController,
            keyboardType: TextInputType.number,
            obscureText: true,
            maxLength: 6,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(
              labelText: 'Nhập lại mã PIN',
              border: OutlineInputBorder(),
            ),
            onSubmitted: (_) => _handleCreatePin(),
          ),
          if (_pinError != null) ...[
            const SizedBox(height: 8),
            Text(
              _pinError!,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.error,
              ),
            ),
          ],
          const SizedBox(height: 16),
          SizedBox(
            height: 48,
            child: FilledButton(
              key: const Key('pin_create_submit'),
              onPressed: _submittingPin ? null : _handleCreatePin,
              child: const Text('Lưu mã PIN'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVerifyPinView(BuildContext context, PinStatus status) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isLocked = _lockoutDisplaySeconds > 0;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Icon(Icons.lock_outline, size: 48, color: colorScheme.primary),
          const SizedBox(height: 12),
          Text(
            'Nhập mã PIN phụ huynh',
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.bold,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            isLocked
                ? 'Đã khóa nhập PIN. Vui lòng thử lại sau $_lockoutDisplaySeconds giây.'
                : 'Còn ${status.attemptsLeft} lần thử trước khi tạm khóa 120 giây.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: isLocked
                  ? colorScheme.error
                  : colorScheme.onSurfaceVariant,
              fontWeight: isLocked ? FontWeight.bold : FontWeight.normal,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 20),
          TextField(
            key: const Key('pin_verify_input'),
            controller: _pinVerifyController,
            enabled: !isLocked && !_submittingPin,
            keyboardType: TextInputType.number,
            obscureText: true,
            maxLength: 6,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(
              labelText: 'Mã PIN',
              border: OutlineInputBorder(),
            ),
            onSubmitted: (_) => _handleVerifyPin(),
          ),
          if (_pinError != null) ...[
            const SizedBox(height: 8),
            Text(
              _pinError!,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.error,
              ),
            ),
          ],
          const SizedBox(height: 16),
          SizedBox(
            height: 48,
            child: FilledButton(
              key: const Key('pin_verify_submit'),
              onPressed: (isLocked || _submittingPin) ? null : _handleVerifyPin,
              child: const Text('Mở khóa'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDashboardView(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'Bảng điều khiển phụ huynh',
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Đổi mã PIN',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('pin_old_input'),
                  controller: _oldPinController,
                  keyboardType: TextInputType.number,
                  obscureText: true,
                  maxLength: 6,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(
                    labelText: 'Mã PIN hiện tại',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('pin_new_input'),
                  controller: _newPinController,
                  keyboardType: TextInputType.number,
                  obscureText: true,
                  maxLength: 6,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(
                    labelText: 'Mã PIN mới (4–6 chữ số)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('pin_new_confirm_input'),
                  controller: _confirmNewPinController,
                  keyboardType: TextInputType.number,
                  obscureText: true,
                  maxLength: 6,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(
                    labelText: 'Nhập lại mã PIN mới',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (_changePinMessage != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _changePinMessage!,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: _changePinIsError
                          ? colorScheme.error
                          : colorScheme.primary,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                FilledButton(
                  key: const Key('pin_change_submit'),
                  onPressed: _changingPin ? null : _handleChangePin,
                  child: const Text('Cập nhật mã PIN'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
