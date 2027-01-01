import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../core/content/lesson_package_importer.dart';
import '../../core/content/lesson_zip_downloader.dart';
import '../../core/content/lesson_zip_validator.dart';
import '../../core/learning/learning_repository.dart';

/// Mục nhập gói bài `.zip` từ bộ nhớ máy hoặc từ liên kết HTTPS trong khu vực phụ huynh.
class ZipImportSection extends StatefulWidget {
  const ZipImportSection({
    super.key,
    required this.repository,
    required this.pickZipFileWithExemption,
    required this.onImportCommitted,
    this.downloader,
  });

  final LearningRepository? repository;
  final Future<String?> Function() pickZipFileWithExemption;
  final VoidCallback onImportCommitted;
  final LessonZipDownloader? downloader;

  @override
  State<ZipImportSection> createState() => _ZipImportSectionState();
}

class _ZipImportSectionState extends State<ZipImportSection> {
  final _urlController = TextEditingController();

  bool _busy = false;
  bool _downloading = false;
  bool _committing = false;
  double? _progress;
  String? _statusText;
  String? _errorText;
  String? _successText;

  ManualImportPreview? _preview;
  String? _pendingTempZipPath;
  DownloadCancelToken? _cancelToken;

  @override
  void dispose() {
    _cancelToken?.cancel();
    _urlController.dispose();
    if (!_committing) {
      _deleteTempFileQuietly(_pendingTempZipPath);
    }
    super.dispose();
  }

  void _deleteTempFileQuietly(String? path) {
    if (path == null || path.isEmpty) return;
    try {
      final f = File(path);
      if (f.existsSync()) {
        f.deleteSync();
      }
    } catch (_) {}
  }

  Future<void> _pickFromDevice() async {
    if (_busy || _committing) return;
    setState(() {
      _busy = true;
      _errorText = null;
      _successText = null;
      _preview = null;
      _progress = null;
      _statusText = 'Đang mở trình chọn file...';
    });

    String? pickedPath;
    try {
      pickedPath = await widget.pickZipFileWithExemption();
    } on PlatformException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusText = null;
        _errorText = e.message ?? 'Không mở được trình chọn file.';
      });
      return;
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusText = null;
        _errorText = 'Không chọn được file zip.';
      });
      return;
    }

    if (pickedPath == null || pickedPath.isEmpty) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusText = null;
      });
      return;
    }

    if (!mounted) {
      _deleteTempFileQuietly(pickedPath);
      return;
    }

    // Kotlin pickZipFile sao chép SAF URI vào cacheDir/beartime_pick_*.zip -> luôn xóa sau khi xem trước/lỗi/hủy.
    await _previewLocalZip(pickedPath, isOwnedTempFile: true);
  }

  Future<void> _downloadFromUrl() async {
    if (_busy || _committing) return;
    final url = _urlController.text.trim();
    if (url.isEmpty) {
      setState(() {
        _errorText = 'Vui lòng nhập liên kết https:// tới file .zip.';
      });
      return;
    }

    final repo = widget.repository;
    if (repo == null) {
      setState(() {
        _errorText = 'Kho bài học chưa sẵn sàng.';
      });
      return;
    }

    final cancelToken = DownloadCancelToken();
    _cancelToken = cancelToken;

    setState(() {
      _busy = true;
      _downloading = true;
      _errorText = null;
      _successText = null;
      _preview = null;
      _progress = 0.0;
      _statusText = 'Đang tải gói bài học...';
    });

    try {
      final downloader = widget.downloader ?? LessonZipDownloader();
      final tempDir = Directory(
        p.join(repo.lessonsStorageRoot.path, 'tmp_downloads'),
      );
      if (tempDir.existsSync()) {
        for (final entity in tempDir.listSync()) {
          if (entity is File && entity.path.endsWith('.zip')) {
            _deleteTempFileQuietly(entity.path);
          }
        }
      }
      final downloadedFile = await downloader.downloadToTempFile(
        url: url,
        tempDir: tempDir,
        cancelToken: cancelToken,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            if (total != null && total > 0) {
              _progress = (received / total).clamp(0.0, 1.0);
              _statusText =
                  'Đang tải ${(received / (1024 * 1024)).toStringAsFixed(1)} / '
                  '${(total / (1024 * 1024)).toStringAsFixed(1)} MB...';
            } else {
              _progress = null;
              _statusText =
                  'Đang tải ${(received / (1024 * 1024)).toStringAsFixed(1)} MB...';
            }
          });
        },
      );

      if (!mounted) {
        _deleteTempFileQuietly(downloadedFile.path);
        return;
      }
      setState(() {
        _downloading = false;
      });
      await _previewLocalZip(downloadedFile.path, isOwnedTempFile: true);
    } on DownloadCancelledException {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _downloading = false;
        _progress = null;
        _statusText = null;
        _errorText = 'Đã hủy tải xuống.';
      });
    } on LessonImportException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _downloading = false;
        _progress = null;
        _statusText = null;
        _errorText = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _downloading = false;
        _progress = null;
        _statusText = null;
        _errorText = 'Không tải được gói bài học từ liên kết này.';
      });
    } finally {
      _cancelToken = null;
    }
  }

  Future<void> _previewLocalZip(
    String filePath, {
    required bool isOwnedTempFile,
  }) async {
    final repo = widget.repository;
    if (repo == null) {
      if (isOwnedTempFile) _deleteTempFileQuietly(filePath);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusText = null;
        _errorText = 'Kho bài học chưa sẵn sàng.';
      });
      return;
    }

    if (mounted) {
      setState(() {
        _busy = true;
        _progress = null;
        _statusText = 'Đang kiểm tra gói bài học...';
        _errorText = null;
      });
    }

    try {
      final preview = await repo.previewManualZipFile(filePath);
      if (!mounted) {
        return;
      }
      _deleteTempFileQuietly(_pendingTempZipPath);
      _pendingTempZipPath = null;
      setState(() {
        _busy = false;
        _statusText = null;
        _preview = preview;
      });
    } on LessonImportException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusText = null;
        _errorText = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusText = null;
        _errorText = 'Gói zip không hợp lệ hoặc không đọc được.';
      });
    } finally {
      // Toàn bộ nội dung đã được đọc vào ValidatedLessonZip (hoặc đã lỗi) -> xóa ngay file tạm (tới 100 MB).
      if (isOwnedTempFile) {
        _deleteTempFileQuietly(filePath);
      }
    }
  }

  Future<void> _confirmImport() async {
    final repo = widget.repository;
    final preview = _preview;
    if (repo == null || preview == null || _committing) return;

    setState(() {
      _committing = true;
      _errorText = null;
      _successText = null;
      _progress = 0.1;
      _statusText = 'Đang nhập gói bài học...';
    });

    final tempPathToDelete = _pendingTempZipPath;
    _pendingTempZipPath = null;

    try {
      final result = await repo.commitManualImport(
        preview,
        onProgress: (p, label) {
          if (!mounted) return;
          setState(() {
            _progress = p;
            _statusText = label;
          });
        },
      );
      _deleteTempFileQuietly(tempPathToDelete);
      if (!mounted) return;
      setState(() {
        _committing = false;
        _preview = null;
        _progress = null;
        _statusText = null;
        _successText =
            'Đã nhập gói bài học Lớp ${result.grade}: thêm ${result.addedUnitCount} Unit, '
            'cập nhật ${result.updatedUnitCount} Unit (${result.totalItemCount} từ).';
      });
      widget.onImportCommitted();
    } on LessonImportException catch (e) {
      _deleteTempFileQuietly(tempPathToDelete);
      if (!mounted) return;
      setState(() {
        _committing = false;
        _progress = null;
        _statusText = null;
        _errorText = e.message;
      });
    } catch (_) {
      _deleteTempFileQuietly(tempPathToDelete);
      if (!mounted) return;
      setState(() {
        _committing = false;
        _progress = null;
        _statusText = null;
        _errorText =
            'Nhập gói bài học thất bại. Dữ liệu cũ vẫn được giữ nguyên.';
      });
    }
  }

  void _cancelDownload() {
    _cancelToken?.cancel();
  }

  void _dismissPreview() {
    if (_committing) return;
    _deleteTempFileQuietly(_pendingTempZipPath);
    _pendingTempZipPath = null;
    setState(() {
      _preview = null;
      _errorText = null;
    });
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
              'Nhập gói bài học (.zip)',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Chọn từng gói gs1.zip đến gs5.zip từ bộ nhớ máy hoặc tải qua liên kết https://. '
              'Mỗi Unit trùng ID sẽ được cập nhật, các Unit khác giữ nguyên.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              key: const Key('zip_pick_file_btn'),
              onPressed: (_busy || _committing) ? null : _pickFromDevice,
              icon: const Icon(Icons.folder_open_outlined),
              label: const Text('Chọn file .zip từ máy'),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('zip_url_input'),
              controller: _urlController,
              enabled: !_busy && !_committing,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'Hoặc nhập URL (https://...)',
                hintText: 'https://example.com/gs3.zip',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  key: const Key('zip_download_url_btn'),
                  onPressed: (_busy || _committing) ? null : _downloadFromUrl,
                  icon: const Icon(Icons.cloud_download_outlined),
                  label: const Text('Tải từ URL'),
                ),
                if (_downloading)
                  TextButton.icon(
                    key: const Key('zip_cancel_download_btn'),
                    onPressed: _cancelDownload,
                    icon: const Icon(Icons.cancel_outlined),
                    label: const Text('Hủy tải'),
                  ),
              ],
            ),
            if (_busy || _committing) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(value: _progress),
              if (_statusText != null) ...[
                const SizedBox(height: 6),
                Text(
                  _statusText!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
            if (_preview != null) ...[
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
                      'Xem trước gói bài học',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _preview!.summaryText,
                      key: const Key('zip_preview_summary'),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton(
                          key: const Key('zip_confirm_import_btn'),
                          onPressed: _committing ? null : _confirmImport,
                          child: const Text('Nhập'),
                        ),
                        OutlinedButton(
                          onPressed: _committing ? null : _dismissPreview,
                          child: const Text('Hủy'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
            if (_errorText != null) ...[
              const SizedBox(height: 10),
              Text(
                _errorText!,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.error,
                ),
              ),
            ],
            if (_successText != null) ...[
              const SizedBox(height: 10),
              Text(
                _successText!,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.primary,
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
