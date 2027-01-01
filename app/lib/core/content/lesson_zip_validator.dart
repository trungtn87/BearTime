import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import 'learning_unit.dart';

/// Lỗi có thông điệp tiếng Việt dễ hiểu khi kiểm tra hoặc nhập gói bài `.zip`.
class LessonImportException implements Exception {
  const LessonImportException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Kết quả kiểm tra và giải mã một file `.zip` hợp lệ trước khi ghi ra đĩa/SQLite.
class ValidatedLessonZip {
  const ValidatedLessonZip({
    required this.fingerprint,
    required this.grade,
    required this.units,
    required this.unitsJsonBytes,
    required this.audioBytesByFileName,
  });

  final String fingerprint;
  final int grade;
  final List<LearningUnit> units;
  final Uint8List unitsJsonBytes;
  final Map<String, Uint8List> audioBytesByFileName;

  int get totalItemCount =>
      units.fold<int>(0, (sum, u) => sum + u.items.length);
}

/// Kiểm tra toàn bộ gói `.zip` theo `data-pipeline/schema/unit.schema.json` và các giới hạn an toàn
/// trước khi ghi bất cứ dữ liệu nào ra đĩa hoặc SQLite.
abstract final class LessonZipValidator {
  static const int maxZipBytes = 100 * 1024 * 1024;
  static const int maxExtractedBytes = 200 * 1024 * 1024;
  static const int maxArchiveEntries = 5000;

  static final _unitIdPattern = RegExp(r'^(gs|ss)[1-5]_u[0-9]{2}$');
  static final _itemIdPattern = RegExp(r'^(gs|ss)[1-5]_u[0-9]{2}_[0-9]{2}$');
  static final _driveLetterPattern = RegExp(r'^[a-zA-Z]:');

  static const _allowedUnitKeys = <String>{
    'id',
    'grade',
    'book_name',
    'unit_number',
    'title',
    'items',
  };

  static const _allowedItemKeys = <String>{
    'id',
    'item_type',
    'en_text',
    'vi_meaning',
    'audio_file',
    'lesson_number',
    'phonetic',
    'example_en',
    'example_vi',
    'blank_word',
  };

  static bool isZipMagicHeader(List<int> bytes) {
    if (bytes.length < 4) return false;
    return bytes[0] == 0x50 &&
        bytes[1] == 0x4B &&
        ((bytes[2] == 0x03 && bytes[3] == 0x04) ||
            (bytes[2] == 0x05 && bytes[3] == 0x06) ||
            (bytes[2] == 0x07 && bytes[3] == 0x08));
  }

  static ValidatedLessonZip validateAndParse(
    Uint8List zipBytes, {
    int maxZipBytesLimit = maxZipBytes,
    int maxExtractedBytes = LessonZipValidator.maxExtractedBytes,
    int maxEntries = maxArchiveEntries,
  }) {
    if (zipBytes.isEmpty) {
      throw const LessonImportException('File zip rỗng.');
    }
    if (zipBytes.length > maxZipBytesLimit) {
      throw const LessonImportException('File zip vượt quá giới hạn 100 MB.');
    }
    if (!isZipMagicHeader(zipBytes)) {
      throw const LessonImportException('File không đúng định dạng zip.');
    }

    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(zipBytes);
    } catch (_) {
      throw const LessonImportException(
        'File zip bị hỏng hoặc không thể giải nén.',
      );
    }

    if (archive.length > maxEntries) {
      throw LessonImportException(
        'Gói zip có quá nhiều mục (${archive.length} > giới hạn $maxEntries).',
      );
    }

    var declaredTotalBytes = 0;
    var actualTotalBytes = 0;
    var hasNestedZip = false;
    Uint8List? unitsJsonBytes;
    final audioBytesByFileName = <String, Uint8List>{};

    for (final entry in archive) {
      if (!entry.isFile) continue;

      final rawName = entry.name.replaceAll('\\', '/');
      if (_isUnsafePath(rawName)) {
        // Bỏ qua mục có đường dẫn thoát ra ngoài.
        continue;
      }

      final normalized = p.posix.normalize(rawName);
      if (_isUnsafePath(normalized)) {
        continue;
      }

      final declaredSize = entry.size;
      if (declaredSize < 0) {
        throw const LessonImportException(
          'Kích thước mục trong zip không hợp lệ.',
        );
      }
      declaredTotalBytes += declaredSize;
      if (declaredTotalBytes > maxExtractedBytes) {
        throw const LessonImportException(
          'Tổng dung lượng sau giải nén vượt quá giới hạn 200 MB.',
        );
      }

      if (normalized.toLowerCase().endsWith('.zip')) {
        hasNestedZip = true;
      }

      final Uint8List contentBytes;
      try {
        contentBytes = entry.content;
      } catch (_) {
        throw const LessonImportException(
          'File zip bị hỏng trong quá trình giải nén.',
        );
      }

      actualTotalBytes += contentBytes.length;
      if (actualTotalBytes > maxExtractedBytes) {
        throw const LessonImportException(
          'Tổng dung lượng thực sau giải nén vượt quá giới hạn 200 MB.',
        );
      }

      if (normalized == 'units.json') {
        unitsJsonBytes = contentBytes;
      } else if (normalized.startsWith('audio/') &&
          normalized.toLowerCase().endsWith('.mp3')) {
        final relative = normalized.substring('audio/'.length);
        if (!relative.contains('/') && relative.isNotEmpty) {
          audioBytesByFileName[relative] = contentBytes;
        }
      }
    }

    if (unitsJsonBytes == null) {
      if (hasNestedZip) {
        throw const LessonImportException(
          'Hãy chọn từng gói gs1.zip đến gs5.zip',
        );
      }
      throw const LessonImportException('Gói zip thiếu file units.json.');
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(unitsJsonBytes));
    } catch (_) {
      throw const LessonImportException(
        'File units.json không đúng cú pháp JSON.',
      );
    }

    if (decoded is! List<Object?> || decoded.isEmpty) {
      throw const LessonImportException(
        'units.json phải là danh sách không rỗng các Unit.',
      );
    }

    final units = <LearningUnit>[];
    final seenUnitIds = <String>{};
    final seenItemIds = <String>{};
    int? packageGrade;

    for (var i = 0; i < decoded.length; i++) {
      final rawUnit = decoded[i];
      if (rawUnit is! Map<Object?, Object?>) {
        throw LessonImportException(
          'Unit thứ ${i + 1} không phải đối tượng JSON.',
        );
      }
      final unit = _validateUnit(
        rawUnit: rawUnit,
        unitIndex: i,
        seenUnitIds: seenUnitIds,
        seenItemIds: seenItemIds,
        availableAudioNames: audioBytesByFileName.keys.toSet(),
      );
      if (packageGrade == null) {
        packageGrade = unit.grade;
      } else if (packageGrade != unit.grade) {
        throw const LessonImportException(
          'Mọi Unit trong cùng một gói zip phải thuộc cùng một lớp.',
        );
      }
      units.add(unit);
    }

    final fingerprint = computeFingerprint(zipBytes);
    return ValidatedLessonZip(
      fingerprint: fingerprint,
      grade: packageGrade!,
      units: List.unmodifiable(units),
      unitsJsonBytes: unitsJsonBytes,
      audioBytesByFileName: Map.unmodifiable(audioBytesByFileName),
    );
  }

  static LearningUnit _validateUnit({
    required Map<Object?, Object?> rawUnit,
    required int unitIndex,
    required Set<String> seenUnitIds,
    required Set<String> seenItemIds,
    required Set<String> availableAudioNames,
  }) {
    final map = <String, Object?>{};
    for (final entry in rawUnit.entries) {
      final key = entry.key;
      if (key is! String || !_allowedUnitKeys.contains(key)) {
        throw LessonImportException(
          'Unit thứ ${unitIndex + 1} chứa trường không hợp lệ "$key".',
        );
      }
      map[key] = entry.value;
    }

    for (final requiredKey in _allowedUnitKeys) {
      if (!map.containsKey(requiredKey)) {
        throw LessonImportException(
          'Unit thứ ${unitIndex + 1} thiếu trường bắt buộc "$requiredKey".',
        );
      }
    }

    final id = map['id'];
    if (id is! String || !_unitIdPattern.hasMatch(id)) {
      throw LessonImportException(
        'ID Unit không hợp lệ ở vị trí ${unitIndex + 1}: "$id".',
      );
    }
    if (!seenUnitIds.add(id)) {
      throw LessonImportException('Trùng ID Unit "$id" trong gói.');
    }

    final grade = map['grade'];
    if (!_isStrictInt(grade) || (grade as int) < 1 || grade > 5) {
      throw LessonImportException(
        'Lớp (grade) của Unit "$id" phải từ 1 đến 5.',
      );
    }

    final bookName = map['book_name'];
    if (bookName is! String || bookName.trim().isEmpty) {
      throw LessonImportException('Unit "$id" thiếu book_name hợp lệ.');
    }

    final unitNumber = map['unit_number'];
    if (!_isStrictInt(unitNumber) || (unitNumber as int) < 0) {
      throw LessonImportException('unit_number của Unit "$id" phải >= 0.');
    }

    final title = map['title'];
    if (title is! String || title.trim().isEmpty) {
      throw LessonImportException('Unit "$id" thiếu tiêu đề (title).');
    }

    final rawItems = map['items'];
    if (rawItems is! List<Object?> || rawItems.isEmpty) {
      throw LessonImportException('Unit "$id" phải có ít nhất 1 từ.');
    }

    final items = <LearningItem>[];
    for (var j = 0; j < rawItems.length; j++) {
      final rawItem = rawItems[j];
      if (rawItem is! Map<Object?, Object?>) {
        throw LessonImportException(
          'Từ thứ ${j + 1} trong Unit "$id" không phải đối tượng JSON.',
        );
      }
      items.add(
        _validateItem(
          rawItem: rawItem,
          unitId: id,
          grade: grade,
          itemIndex: j,
          seenItemIds: seenItemIds,
          availableAudioNames: availableAudioNames,
        ),
      );
    }

    return LearningUnit(
      id: id,
      grade: grade,
      bookName: bookName,
      unitNumber: unitNumber,
      title: title,
      items: List.unmodifiable(items),
    );
  }

  static LearningItem _validateItem({
    required Map<Object?, Object?> rawItem,
    required String unitId,
    required int grade,
    required int itemIndex,
    required Set<String> seenItemIds,
    required Set<String> availableAudioNames,
  }) {
    final map = <String, Object?>{};
    for (final entry in rawItem.entries) {
      final key = entry.key;
      if (key is! String || !_allowedItemKeys.contains(key)) {
        throw LessonImportException(
          'Từ thứ ${itemIndex + 1} của Unit "$unitId" chứa trường không hợp lệ "$key".',
        );
      }
      map[key] = entry.value;
    }

    const requiredKeys = [
      'id',
      'item_type',
      'en_text',
      'vi_meaning',
      'audio_file',
    ];
    for (final key in requiredKeys) {
      if (!map.containsKey(key)) {
        throw LessonImportException(
          'Từ thứ ${itemIndex + 1} của Unit "$unitId" thiếu trường "$key".',
        );
      }
    }

    final id = map['id'];
    if (id is! String || !_itemIdPattern.hasMatch(id)) {
      throw LessonImportException(
        'ID từ không hợp lệ trong Unit "$unitId": "$id".',
      );
    }
    if (!id.startsWith('${unitId}_')) {
      throw LessonImportException(
        'ID từ "$id" không bắt đầu bằng ID Unit "$unitId".',
      );
    }
    if (!seenItemIds.add(id)) {
      throw LessonImportException('Trùng ID từ "$id" trong gói.');
    }

    final itemType = map['item_type'];
    if (itemType != 'vocab' && itemType != 'sentence') {
      throw LessonImportException(
        'item_type của từ "$id" phải là "vocab" hoặc "sentence".',
      );
    }

    final enText = map['en_text'];
    if (enText is! String || enText.trim().isEmpty) {
      throw LessonImportException('Từ "$id" thiếu en_text.');
    }

    final viMeaning = map['vi_meaning'];
    if (viMeaning is! String || viMeaning.trim().isEmpty) {
      throw LessonImportException('Từ "$id" thiếu vi_meaning.');
    }

    final audioFile = map['audio_file'];
    if (audioFile is! String ||
        audioFile.isEmpty ||
        !audioFile.endsWith('.mp3') ||
        audioFile.contains('/') ||
        audioFile.contains('\\') ||
        audioFile.contains('..') ||
        audioFile.contains(':')) {
      throw LessonImportException(
        'audio_file của từ "$id" phải là tên file .mp3, không chứa đường dẫn.',
      );
    }
    if (!availableAudioNames.contains(audioFile)) {
      throw LessonImportException(
        'Thiếu file âm thanh audio/$audioFile cho từ "$id".',
      );
    }

    final lessonNumber = map['lesson_number'];
    if (lessonNumber != null &&
        (!_isStrictInt(lessonNumber) || (lessonNumber as int) < 1)) {
      throw LessonImportException('lesson_number của từ "$id" phải >= 1.');
    }

    for (final optKey in [
      'phonetic',
      'example_en',
      'example_vi',
      'blank_word',
    ]) {
      final val = map[optKey];
      if (val != null && val is! String) {
        throw LessonImportException(
          'Trường "$optKey" của từ "$id" phải là chuỗi.',
        );
      }
    }

    return LearningItem(
      id: id,
      unitId: unitId,
      grade: grade,
      itemType: itemType as String,
      enText: enText,
      viMeaning: viMeaning,
      audioFile: audioFile,
      lessonNumber: lessonNumber as int?,
      phonetic: map['phonetic'] as String?,
      exampleEn: map['example_en'] as String?,
      exampleVi: map['example_vi'] as String?,
      blankWord: map['blank_word'] as String?,
    );
  }

  static bool _isStrictInt(Object? value) => value is int;

  static bool _isUnsafePath(String raw) {
    if (raw.isEmpty) return true;
    if (raw.startsWith('/') || raw.startsWith('..')) return true;
    if (_driveLetterPattern.hasMatch(raw)) return true;
    final segments = raw.split('/');
    return segments.any((s) => s == '..');
  }

  /// Dấu vân tay nhanh (FNV-1a 32-bit + độ dài) đồng bộ với `LessonPackageImporter`.
  static String computeFingerprint(List<int> bytes) {
    var hash = 0x811c9dc5;
    for (final b in bytes) {
      hash ^= b & 0xff;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return '${bytes.length}_${hash.toRadixString(16).padLeft(8, '0')}';
  }
}
