import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../learning/sm2.dart';

/// File chọn không phải bản sao lưu hợp lệ; [message] hiển thị thẳng cho phụ huynh.
class ProgressBackupException implements Exception {
  const ProgressBackupException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Kết quả gộp một bản sao lưu vào dữ liệu đang có trên máy.
class ProgressRestoreResult {
  const ProgressRestoreResult({
    required this.addedSessions,
    required this.updatedWords,
    required this.addedPassedLessons,
  });

  final int addedSessions;
  final int updatedWords;
  final int addedPassedLessons;

  bool get changedNothing =>
      addedSessions == 0 && updatedWords == 0 && addedPassedLessons == 0;
}

/// Ảnh chụp tiến độ học để chuyển sang máy khác.
///
/// Cố ý KHÔNG có ví phút, sổ cái thưởng, mã PIN và bot token: khôi phục không bao giờ
/// cộng phút, và lộ file cũng không lộ bí mật của phụ huynh.
class ProgressBackup {
  const ProgressBackup({
    required this.createdAtMs,
    required this.sessions,
    required this.reviews,
    required this.passedLessonIds,
    required this.disabledUnitIds,
    this.selectedGrade,
  });

  static const format = 'beartime-progress';
  static const version = 1;
  static const _entryName = 'beartime-backup.json';
  static const _maxJsonBytes = 64 * 1024 * 1024;
  static const _invalidMessage =
      'File này không phải bản sao lưu BearTime hoặc đã bị hỏng.';

  static const _sessionTextColumns = [
    'id',
    'lesson_id',
    'guard_day',
    'reward_reason',
  ];
  static const _sessionIntColumns = [
    'grade',
    'started_at_ms',
    'completed_at_ms',
    'total_questions',
    'first_try_correct',
    'fast_guess_count',
    'passed',
    'reward_seconds_awarded',
  ];

  final int createdAtMs;

  /// Các dòng `study_sessions`, đúng tên cột của SQLite.
  final List<Map<String, Object?>> sessions;
  final List<ReviewRecord> reviews;
  final Set<String> passedLessonIds;
  final Set<String> disabledUnitIds;
  final int? selectedGrade;

  /// Đuôi `.zip` để trình chọn file của máy và Telegram đều nhận ra.
  String get fileName {
    final t = DateTime.fromMillisecondsSinceEpoch(createdAtMs);
    String two(int n) => n.toString().padLeft(2, '0');
    return 'BearTime-sao-luu-${t.year}-${two(t.month)}-${two(t.day)}.zip';
  }

  Uint8List toBytes() {
    final json = utf8.encode(
      jsonEncode({
        'format': format,
        'version': version,
        'created_at_ms': createdAtMs,
        'sessions': sessions,
        'reviews': [for (final r in reviews) r.toDbMap()],
        'passed_lesson_ids': passedLessonIds.toList()..sort(),
        'disabled_unit_ids': disabledUnitIds.toList()..sort(),
        'selected_grade': selectedGrade,
      }),
    );
    final archive = Archive()
      ..addFile(ArchiveFile(_entryName, json.length, json));
    return Uint8List.fromList(ZipEncoder().encode(archive));
  }

  /// Đọc và kiểm tra toàn bộ file trước khi cho phép ghi bất cứ gì vào SQLite.
  static ProgressBackup parse(Uint8List bytes) {
    final Object? root;
    try {
      final archive = ZipDecoder().decodeBytes(bytes, verify: true);
      final entry = archive.findFile(_entryName);
      if (entry == null) {
        final isLessonPack = archive.findFile('units.json') != null;
        throw ProgressBackupException(
          isLessonPack
              ? 'Đây là gói bài học, không phải bản sao lưu. Hãy dùng mục Nhập gói bài học.'
              : _invalidMessage,
        );
      }
      if (entry.size > _maxJsonBytes) {
        throw const ProgressBackupException(_invalidMessage);
      }
      root = jsonDecode(utf8.decode(entry.readBytes()!));
    } on ProgressBackupException {
      rethrow;
    } catch (_) {
      throw const ProgressBackupException(_invalidMessage);
    }

    if (root is! Map<String, Object?> || root['format'] != format) {
      throw const ProgressBackupException(_invalidMessage);
    }
    final fileVersion = root['version'];
    if (fileVersion is int && fileVersion > version) {
      throw const ProgressBackupException(
        'Bản sao lưu này tạo từ BearTime mới hơn. Hãy cập nhật app rồi thử lại.',
      );
    }
    try {
      return ProgressBackup(
        createdAtMs: root['created_at_ms']! as int,
        sessions: [
          for (final row in root['sessions']! as List<Object?>)
            _parseSession(row! as Map<String, Object?>),
        ],
        reviews: [
          for (final row in root['reviews']! as List<Object?>)
            _parseReview(row! as Map<String, Object?>),
        ],
        passedLessonIds: _parseIds(root['passed_lesson_ids']),
        disabledUnitIds: _parseIds(root['disabled_unit_ids']),
        selectedGrade: root['selected_grade'] as int?,
      );
    } catch (_) {
      throw const ProgressBackupException(_invalidMessage);
    }
  }

  static Map<String, Object?> _parseSession(Map<String, Object?> row) {
    final parsed = <String, Object?>{
      for (final column in _sessionTextColumns) column: row[column]! as String,
      for (final column in _sessionIntColumns) column: row[column]! as int,
    };
    if ((parsed['id']! as String).isEmpty ||
        (parsed['lesson_id']! as String).isEmpty) {
      throw const FormatException('empty id');
    }
    return parsed;
  }

  static ReviewRecord _parseReview(Map<String, Object?> row) {
    final record = ReviewRecord.fromDbMap(row);
    if (record.itemId.isEmpty ||
        !record.easeFactor.isFinite ||
        record.easeFactor < ReviewRecord.minEaseFactor) {
      throw const FormatException('bad review');
    }
    return record;
  }

  static Set<String> _parseIds(Object? raw) => {
    for (final id in raw! as List<Object?>) id! as String,
  };
}
