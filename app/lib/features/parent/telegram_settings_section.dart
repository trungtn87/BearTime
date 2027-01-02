import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/parent/parent_bridge.dart';

/// Mục cài đặt báo cáo Telegram trong khu vực phụ huynh (sau PIN).
class TelegramSettingsSection extends StatefulWidget {
  const TelegramSettingsSection({super.key, required this.parent});

  final ParentBridge parent;

  @override
  State<TelegramSettingsSection> createState() =>
      _TelegramSettingsSectionState();
}

class _TelegramSettingsSectionState extends State<TelegramSettingsSection> {
  final _tokenController = TextEditingController();
  final _chatIdController = TextEditingController();

  TelegramConfigSnapshot _config = const TelegramConfigSnapshot();
  List<TelegramChatCandidate> _candidates = const [];
  bool _loading = true;
  bool _busy = false;
  String? _statusMessage;
  bool _isError = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadConfig());
  }

  @override
  void dispose() {
    _tokenController.dispose();
    _chatIdController.dispose();
    super.dispose();
  }

  Future<void> _loadConfig() async {
    try {
      final cfg = await widget.parent.getTelegramConfig();
      if (!mounted) return;
      setState(() {
        _config = cfg;
        _chatIdController.text = cfg.chatId;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
      });
    }
  }

  Future<void> _findChatIds() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _statusMessage = null;
      _isError = false;
      _candidates = const [];
    });

    try {
      final list = await widget.parent.findTelegramChatIds(
        botToken: _tokenController.text.trim().isEmpty
            ? null
            : _tokenController.text.trim(),
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _candidates = list;
        if (list.isEmpty) {
          _isError = false;
          _statusMessage = 'Chưa thấy tin nhắn nào tới bot. Hãy nhắn /start cho bot từ điện thoại của bạn rồi bấm lại.';
        }
      });
    } on PlatformException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _isError = true;
        _statusMessage = e.message ?? 'Không tìm được Chat ID.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _isError = true;
        _statusMessage = 'Không tìm được Chat ID.';
      });
    }
  }

  Future<void> _sendTest() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _statusMessage = null;
      _isError = false;
    });

    try {
      final updated = await widget.parent.sendTelegramTest(
        botToken: _tokenController.text.trim().isEmpty
            ? null
            : _tokenController.text.trim(),
        chatId: _chatIdController.text.trim().isEmpty
            ? null
            : _chatIdController.text.trim(),
      );
      if (!mounted) return;
      _tokenController.clear();
      setState(() {
        _busy = false;
        _config = updated;
        _chatIdController.text = updated.chatId;
        _candidates = const [];
        _isError = false;
        _statusMessage = 'Gửi thử thành công! Đã bật báo cáo tự động.';
      });
    } on PlatformException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _isError = true;
        _statusMessage = e.message ?? 'Gửi thử Telegram thất bại.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _isError = true;
        _statusMessage = 'Gửi thử Telegram thất bại.';
      });
    }
  }

  Future<void> _saveConfig({
    bool? sendAfterSession,
    bool? sendDailySummary,
    bool? alertWrongPin,
    bool? notifyParentLogin,
    bool? sendBackup,
    bool resumePaused = true,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _statusMessage = null;
      _isError = false;
    });

    try {
      final updated = await widget.parent.saveTelegramConfig(
        botToken: _tokenController.text.trim().isEmpty
            ? null
            : _tokenController.text.trim(),
        chatId: _chatIdController.text.trim(),
        sendAfterSession: sendAfterSession ?? _config.sendAfterSession,
        sendDailySummary: sendDailySummary ?? _config.sendDailySummary,
        alertWrongPin: alertWrongPin ?? _config.alertWrongPin,
        notifyParentLogin: notifyParentLogin ?? _config.notifyParentLogin,
        sendBackup: sendBackup ?? _config.sendBackup,
        resumePaused: resumePaused,
      );
      if (!mounted) return;
      _tokenController.clear();
      setState(() {
        _busy = false;
        _config = updated;
        _chatIdController.text = updated.chatId;
        _isError = false;
        _statusMessage = 'Đã lưu cấu hình Telegram.';
      });
    } on PlatformException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _isError = true;
        _statusMessage = e.message ?? 'Không lưu được cấu hình Telegram.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _isError = true;
        _statusMessage = 'Không lưu được cấu hình Telegram.';
      });
    }
  }

  Future<void> _clearConfig() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _statusMessage = null;
      _isError = false;
    });

    try {
      final cleared = await widget.parent.clearTelegramConfig();
      if (!mounted) return;
      _tokenController.clear();
      _chatIdController.clear();
      setState(() {
        _busy = false;
        _config = cleared;
        _candidates = const [];
        _isError = false;
        _statusMessage = 'Đã xóa cấu hình Telegram.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _isError = true;
        _statusMessage = 'Không xóa được cấu hình Telegram.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Báo cáo Telegram',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Tự gửi báo cáo khi máy có mạng (kể cả khi ứng dụng đã đóng). '
              'Không gửi tên bé hay danh sách ứng dụng.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            if (_loading) ...[
              const SizedBox(height: 12),
              const Center(child: CircularProgressIndicator()),
            ] else ...[
              if (_config.pausedError.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    'Hàng đợi đang tạm dừng: ${_config.pausedError} '
                    'Hãy kiểm tra lại cấu hình và bấm Lưu hoặc Gửi thử để gửi tiếp.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onErrorContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
              if (_config.hasBotToken) ...[
                const SizedBox(height: 10),
                Text(
                  'Bot Token đã lưu: ${_config.maskedToken}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colorScheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                key: const Key('telegram_token_input'),
                controller: _tokenController,
                enabled: !_busy,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: _config.hasBotToken
                      ? 'Bot Token mới (để trống nếu giữ nguyên)'
                      : 'Bot Token',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                key: const Key('telegram_chat_id_input'),
                controller: _chatIdController,
                enabled: !_busy,
                keyboardType: const TextInputType.numberWithOptions(
                  signed: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Chat ID',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    key: const Key('telegram_find_chat_btn'),
                    onPressed: _busy ? null : _findChatIds,
                    icon: const Icon(Icons.search),
                    label: const Text('Tìm chat id'),
                  ),
                  FilledButton.icon(
                    key: const Key('telegram_test_btn'),
                    onPressed: _busy ? null : _sendTest,
                    icon: const Icon(Icons.send_outlined),
                    label: const Text('Gửi thử'),
                  ),
                  OutlinedButton(
                    key: const Key('telegram_save_btn'),
                    onPressed: _busy ? null : () => _saveConfig(),
                    child: const Text('Lưu'),
                  ),
                  TextButton(
                    key: const Key('telegram_clear_btn'),
                    onPressed: _busy ? null : _clearConfig,
                    child: const Text('Xóa cấu hình'),
                  ),
                ],
              ),
              if (_candidates.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  'Chọn người nhắn gần đây:',
                  style: theme.textTheme.labelMedium,
                ),
                const SizedBox(height: 4),
                for (final c in _candidates)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.person_outline),
                    title: Text(c.displayName),
                    subtitle: Text(
                      c.username.isNotEmpty
                          ? '@${c.username} • ID: ${c.chatId}'
                          : 'ID: ${c.chatId}',
                    ),
                    onTap: () {
                      setState(() {
                        _chatIdController.text = c.chatId;
                        _candidates = const [];
                      });
                    },
                  ),
              ],
              const SizedBox(height: 8),
              SwitchListTile(
                key: const Key('telegram_after_session_switch'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Sau mỗi phiên học'),
                value: _config.sendAfterSession,
                onChanged: _busy
                    ? null
                    : (val) => _saveConfig(
                        sendAfterSession: val,
                        resumePaused: false,
                      ),
              ),
              SwitchListTile(
                key: const Key('telegram_daily_summary_switch'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Tóm tắt cuối ngày (21:00)'),
                value: _config.sendDailySummary,
                onChanged: _busy
                    ? null
                    : (val) => _saveConfig(
                        sendDailySummary: val,
                        resumePaused: false,
                      ),
              ),
              SwitchListTile(
                key: const Key('telegram_backup_switch'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Gửi bản sao lưu tiến độ (21:00)'),
                subtitle: const Text(
                  'Ngày nào bé có học thì gửi file mới nhất, không kêu chuông',
                ),
                value: _config.sendBackup,
                onChanged: _busy
                    ? null
                    : (val) =>
                          _saveConfig(sendBackup: val, resumePaused: false),
              ),
              SwitchListTile(
                key: const Key('telegram_wrong_pin_switch'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Cảnh báo khi bé mò PIN hoặc gỡ app'),
                subtitle: const Text(
                  'Nhập sai 3 lần, bị khóa nhập, thử gỡ hoặc tắt quyền',
                ),
                value: _config.alertWrongPin,
                onChanged: _busy
                    ? null
                    : (val) =>
                          _saveConfig(alertWrongPin: val, resumePaused: false),
              ),
              SwitchListTile(
                key: const Key('telegram_parent_login_switch'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Báo khi mở khu vực phụ huynh'),
                subtitle: const Text(
                  'Gồm cả khi đổi mã PIN hoặc mở khóa gỡ app',
                ),
                value: _config.notifyParentLogin,
                onChanged: _busy
                    ? null
                    : (val) => _saveConfig(
                        notifyParentLogin: val,
                        resumePaused: false,
                      ),
              ),
              if (_config.pendingQueueCount > 0)
                Text(
                  'Đang chờ gửi: ${_config.pendingQueueCount} tin trong hàng đợi.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              if (_statusMessage != null) ...[
                const SizedBox(height: 8),
                Text(
                  _statusMessage!,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: _isError ? colorScheme.error : colorScheme.primary,
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
