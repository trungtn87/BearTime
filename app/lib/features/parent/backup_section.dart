import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/backup/progress_backup.dart';
import '../../core/learning/learning_repository.dart';
import '../../core/parent/parent_bridge.dart';

/// Sao lưu tiến độ học ra file/Telegram và khôi phục khi đổi máy (sau PIN).
class BackupSection extends StatefulWidget {
  const BackupSection({
    super.key,
    required this.repository,
    required this.parent,
    required this.runWithFilePicker,
    required this.onRestored,
  });

  final LearningRepository? repository;
  final ParentBridge parent;

  /// Chạy một thao tác mở trình chọn/lưu file của máy mà không bị khóa màn hình phụ huynh.
  final Future<T?> Function<T>(Future<T?> Function() action) runWithFilePicker;
  final VoidCallback onRestored;

  @override
  State<BackupSection> createState() => _BackupSectionState();
}

class _BackupSectionState extends State<BackupSection> {
  bool _busy = false;
  String? _message;
  bool _isError = false;
  ProgressBackup? _preview;

  /// [action] trả câu báo kết quả, hoặc `null` khi phụ huynh hủy giữa chừng.
  Future<void> _run(
    Future<String?> Function(LearningRepository repository) action,
  ) async {
    final repository = widget.repository;
    if (_busy || repository == null) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    String? message;
    var isError = true;
    try {
      message = await action(repository);
      isError = false;
    } on ProgressBackupException catch (e) {
      message = e.message;
    } on PlatformException catch (e) {
      message = e.message ?? 'Không thực hiện được. Hãy thử lại.';
    } catch (_) {
      message = 'Không thực hiện được. Dữ liệu trên máy vẫn giữ nguyên.';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = message;
      _isError = isError;
    });
  }

  Future<void> _saveToFile() => _run((repository) async {
    final backup = await repository.exportProgress();
    final saved = await widget.runWithFilePicker(
      () => widget.parent.saveBackupFile(
        fileName: backup.fileName,
        bytes: backup.toBytes(),
      ),
    );
    return saved == true ? 'Đã lưu file ${backup.fileName}.' : null;
  });

  Future<void> _sendToTelegram() => _run((repository) async {
    final backup = await repository.exportProgress();
    await widget.parent.sendBackupToTelegram(
      fileName: backup.fileName,
      bytes: backup.toBytes(),
    );
    return 'Đã gửi bản sao lưu vào Telegram của bạn.';
  });

  Future<void> _pickBackup() => _run((_) async {
    _preview = null;
    final path = await widget.runWithFilePicker(widget.parent.pickZipFile);
    if (path == null || path.isEmpty) return null;
    final file = File(path);
    try {
      _preview = ProgressBackup.parse(file.readAsBytesSync());
    } finally {
      // Kotlin đã chép file vào cache riêng của app, đọc xong thì bỏ.
      if (file.existsSync()) file.deleteSync();
    }
    return null;
  });

  Future<void> _restore(ProgressBackup backup) => _run((repository) async {
    final result = await repository.restoreProgress(backup);
    _preview = null;
    widget.onRestored();
    if (result.changedNothing) {
      return 'Máy này đã có đủ tiến độ trong bản sao lưu.';
    }
    return 'Đã khôi phục: thêm ${result.addedSessions} buổi học và '
        '${result.updatedWords} từ.'
        '${repository.allUnits.isEmpty ? ' Hãy nhập gói bài học để bé học tiếp.' : ''}';
  });

  static String _formatTime(int ms) {
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(t.hour)}:${two(t.minute)} ngày ${two(t.day)}/${two(t.month)}/${t.year}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final canAct = !_busy && widget.repository != null;
    final preview = _preview;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Sao lưu và đổi máy',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Lưu buổi học, số sao, tuần đã qua và sổ câu sai của bé. '
              'Không gồm số phút còn lại, mã PIN và cấu hình Telegram.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              key: const Key('backup_save_btn'),
              onPressed: canAct ? _saveToFile : null,
              icon: const Icon(Icons.save_alt_outlined),
              label: const Text('Lưu ra file'),
            ),
            const SizedBox(height: 8),
            FilledButton.tonalIcon(
              key: const Key('backup_telegram_btn'),
              onPressed: canAct ? _sendToTelegram : null,
              icon: const Icon(Icons.send_outlined),
              label: const Text('Gửi vào Telegram'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const Key('backup_pick_btn'),
              onPressed: canAct ? _pickBackup : null,
              icon: const Icon(Icons.restore),
              label: const Text('Khôi phục từ file'),
            ),
            if (_busy) ...[
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
            ],
            if (preview != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colorScheme.secondaryContainer.withAlpha(140),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Bản sao lưu lúc ${_formatTime(preview.createdAtMs)}: '
                      '${preview.sessions.length} buổi học, '
                      '${preview.reviews.length} từ đã học.',
                      key: const Key('backup_preview'),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Tiến độ sẽ được gộp vào máy này, không xóa gì đang có.',
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton(
                          key: const Key('backup_restore_btn'),
                          onPressed: canAct ? () => _restore(preview) : null,
                          child: const Text('Khôi phục'),
                        ),
                        OutlinedButton(
                          onPressed: _busy
                              ? null
                              : () => setState(() => _preview = null),
                          child: const Text('Hủy'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
            if (_message case final message?) ...[
              const SizedBox(height: 10),
              Text(
                message,
                key: const Key('backup_message'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: _isError ? colorScheme.error : colorScheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
