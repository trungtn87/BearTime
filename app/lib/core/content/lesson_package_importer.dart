import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../database/beartime_database.dart';
import 'learning_unit.dart';
import 'lesson_zip_validator.dart';

/// Mô tả một gói bài học zip có sẵn trong bundle hoặc nguồn test.
class LessonPackageAsset {
  const LessonPackageAsset({required this.packageId, required this.assetPath});

  final String packageId;
  final String assetPath;
}

/// Nguồn đọc danh sách và nội dung các file zip gói bài học.
abstract interface class LessonAssetSource {
  Future<List<LessonPackageAsset>> listPackages();

  Future<Uint8List> loadPackageBytes(String assetPath);
}

/// Nguồn mặc định đọc các file `assets/lessons/gs1.zip`..`gs5.zip` từ Flutter bundle.
class BundleLessonAssetSource implements LessonAssetSource {
  BundleLessonAssetSource({AssetBundle? bundle})
    : _bundle = bundle ?? rootBundle;

  static final _packagePattern = RegExp(r'^assets/lessons/(gs[1-5])\.zip$');

  final AssetBundle _bundle;

  @override
  Future<List<LessonPackageAsset>> listPackages() async {
    try {
      final manifest = await AssetManifest.loadFromAssetBundle(_bundle);
      final packages = <LessonPackageAsset>[];
      for (final asset in manifest.listAssets()) {
        final match = _packagePattern.firstMatch(asset);
        if (match != null) {
          packages.add(
            LessonPackageAsset(packageId: match.group(1)!, assetPath: asset),
          );
        }
      }
      packages.sort((a, b) => a.packageId.compareTo(b.packageId));
      return packages;
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<Uint8List> loadPackageBytes(String assetPath) async {
    final data = await _bundle.load(assetPath);
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }
}

/// Kết quả nạp các gói bài học khi khởi động.
class LessonImportReport {
  const LessonImportReport({
    required this.packagesFound,
    required this.packagesImported,
    required this.packagesSkipped,
    required this.totalUnitsInDb,
    required this.totalItemsInDb,
  });

  final int packagesFound;
  final int packagesImported;
  final int packagesSkipped;
  final int totalUnitsInDb;
  final int totalItemsInDb;

  bool get hasLessons => totalUnitsInDb > 0 && totalItemsInDb > 0;
}

/// Thông tin xem trước trước khi phụ huynh xác nhận nhập gói `.zip` thủ công.
class ManualImportPreview {
  const ManualImportPreview({
    required this.validated,
    required this.addedUnitCount,
    required this.updatedUnitCount,
  });

  final ValidatedLessonZip validated;
  final int addedUnitCount;
  final int updatedUnitCount;

  int get grade => validated.grade;
  int get totalItemCount => validated.totalItemCount;
  String get fingerprint => validated.fingerprint;

  String get summaryText =>
      'Lớp $grade: thêm $addedUnitCount Unit, '
      'cập nhật $updatedUnitCount Unit, $totalItemCount từ';
}

/// Kết quả sau khi nhập xong gói `.zip` thủ công.
class ManualImportResult {
  const ManualImportResult({
    required this.packageId,
    required this.grade,
    required this.addedUnitCount,
    required this.updatedUnitCount,
    required this.totalItemCount,
    required this.extractedDirPath,
  });

  final String packageId;
  final int grade;
  final int addedUnitCount;
  final int updatedUnitCount;
  final int totalItemCount;
  final String extractedDirPath;
}

/// Giải nén gói `gs1.zip`..`gs5.zip` (nhúng sẵn hoặc nhập tay) vào thư mục cục bộ và nạp SQLite.
///
/// Đảm bảo:
/// - Nạp lại an toàn nếu lần trước bị dở dang (chưa ghi dấu hoàn tất trong `app_config`).
/// - Không nạp trùng nếu gói đã nạp xong cùng dấu vân tay nội dung.
/// - Không ghi đè hoặc xóa các Unit nhập tay (`package_id` bắt đầu bằng `import_`).
/// - Không xóa lịch sử ôn tập `review_state` khi nạp lại.
class LessonPackageImporter {
  LessonPackageImporter({
    required this._database,
    required this._assetSource,
    required this._storageRoot,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  static const _configPrefix = 'pkg_imported_';
  static const manualPackagePrefix = 'import_';

  final BearTimeDatabase _database;
  final LessonAssetSource _assetSource;
  final Directory _storageRoot;
  final DateTime Function() _now;

  Directory get storageRoot => _storageRoot;

  Future<LessonImportReport> importAllIfNeeded() async {
    final packages = await _assetSource.listPackages();
    var imported = 0;
    var skipped = 0;

    for (final pkg in packages) {
      final didImport = await _importPackageIfNeeded(pkg);
      if (didImport) {
        imported += 1;
      } else {
        skipped += 1;
      }
    }

    final unitCount =
        Sqflite.firstIntValue(
          await _database.db.rawQuery(
            'SELECT COUNT(*) FROM ${BearTimeDatabase.tableUnits}',
          ),
        ) ??
        0;
    final itemCount =
        Sqflite.firstIntValue(
          await _database.db.rawQuery(
            'SELECT COUNT(*) FROM ${BearTimeDatabase.tableLearningItems}',
          ),
        ) ??
        0;

    return LessonImportReport(
      packagesFound: packages.length,
      packagesImported: imported,
      packagesSkipped: skipped,
      totalUnitsInDb: unitCount,
      totalItemsInDb: itemCount,
    );
  }

  /// Kiểm tra gói `.zip` từ file trên đĩa (ngoài luồng UI) và trả về thông tin xem trước.
  Future<ManualImportPreview> previewManualZipFile(
    String filePath, {
    bool runInIsolate = true,
  }) async {
    final file = File(filePath);
    if (!await file.exists()) {
      throw const LessonImportException('Không tìm thấy file zip đã chọn.');
    }
    final stat = await file.stat();
    if (stat.size > LessonZipValidator.maxZipBytes) {
      throw const LessonImportException('File zip vượt quá giới hạn 100 MB.');
    }
    final bytes = await file.readAsBytes();
    return previewManualZipBytes(bytes, runInIsolate: runInIsolate);
  }

  /// Kiểm tra gói `.zip` từ mảng byte (ngoài luồng UI) và tính số Unit thêm mới / cập nhật.
  Future<ManualImportPreview> previewManualZipBytes(
    Uint8List zipBytes, {
    bool runInIsolate = true,
  }) async {
    final validated = runInIsolate
        ? await Isolate.run(() => LessonZipValidator.validateAndParse(zipBytes))
        : LessonZipValidator.validateAndParse(zipBytes);

    final existingRows = await _database.db.query(
      BearTimeDatabase.tableUnits,
      columns: ['id'],
    );
    final existingIds = {for (final row in existingRows) row['id']! as String};

    var added = 0;
    var updated = 0;
    for (final unit in validated.units) {
      if (existingIds.contains(unit.id)) {
        updated += 1;
      } else {
        added += 1;
      }
    }

    return ManualImportPreview(
      validated: validated,
      addedUnitCount: added,
      updatedUnitCount: updated,
    );
  }

  /// Giải nén gói đã kiểm tra vào `lessons/imported/<dấu vân tay>/` (ngoài luồng UI),
  /// ghi SQLite theo từng Unit trong một transaction, xóa thư mục dở nếu lỗi
  /// và dọn các thư mục nhập cũ không còn từ nào trỏ tới.
  Future<ManualImportResult> commitManualImport(
    ManualImportPreview preview, {
    void Function(double progress, String status)? onProgress,
    bool runInIsolate = true,
  }) async {
    final validated = preview.validated;
    final fingerprint = validated.fingerprint;
    final packageId = '$manualPackagePrefix$fingerprint';
    final importedRoot = Directory(p.join(_storageRoot.path, 'imported'));
    final targetDir = Directory(p.join(importedRoot.path, fingerprint));
    final existedBefore = await targetDir.exists();
    var transactionCommitted = false;

    onProgress?.call(0.2, 'Đang giải nén file âm thanh...');

    try {
      final extractArgs = (
        targetDirPath: targetDir.path,
        unitsJsonBytes: validated.unitsJsonBytes,
        audioBytesByFileName: validated.audioBytesByFileName,
      );
      if (runInIsolate) {
        await Isolate.run(() => _extractManualFilesSync(extractArgs));
      } else {
        _extractManualFilesSync(extractArgs);
      }

      onProgress?.call(0.7, 'Đang lưu bài học vào cơ sở dữ liệu...');

      await _database.db.transaction((txn) async {
        for (
          var unitIndex = 0;
          unitIndex < validated.units.length;
          unitIndex++
        ) {
          final unit = validated.units[unitIndex];

          // Chỉ xóa item cũ của đúng Unit này để thay trọn nội dung, giữ nguyên mọi Unit khác.
          await txn.delete(
            BearTimeDatabase.tableLearningItems,
            where: 'unit_id = ?',
            whereArgs: [unit.id],
          );

          await txn.insert(BearTimeDatabase.tableUnits, {
            'id': unit.id,
            'grade': unit.grade,
            'book_name': unit.bookName,
            'unit_number': unit.unitNumber,
            'title': unit.title,
            'sort_order': unit.unitNumber,
            'package_id': packageId,
          }, conflictAlgorithm: ConflictAlgorithm.replace);

          for (var itemIndex = 0; itemIndex < unit.items.length; itemIndex++) {
            final item = unit.items[itemIndex];
            final localAudioPath = p.join(
              targetDir.path,
              'audio',
              item.audioFile,
            );
            await txn.insert(BearTimeDatabase.tableLearningItems, {
              'id': item.id,
              'unit_id': unit.id,
              'grade': unit.grade,
              'item_type': item.itemType,
              'en_text': item.enText,
              'vi_meaning': item.viMeaning,
              'audio_file': item.audioFile,
              'audio_path': localAudioPath,
              'lesson_number': item.lessonNumber,
              'phonetic': item.phonetic,
              'example_en': item.exampleEn,
              'example_vi': item.exampleVi,
              'blank_word': item.blankWord,
              'sort_order': itemIndex,
            }, conflictAlgorithm: ConflictAlgorithm.replace);
          }
        }
      });

      transactionCommitted = true;
    } catch (_) {
      // Chỉ xóa thư mục dở nếu transaction CHƯA commit; sau commit tuyệt đối không xóa targetDir.
      if (!transactionCommitted && !existedBefore && await targetDir.exists()) {
        try {
          await targetDir.delete(recursive: true);
        } catch (_) {}
      }
      rethrow;
    }

    // Dọn thư mục cũ và cập nhật tiến độ sau khi transaction đã commit: lỗi không được xóa targetDir.
    try {
      onProgress?.call(0.9, 'Đang dọn thư mục cũ...');
    } catch (_) {}
    try {
      await _cleanupUnusedImportedDirectories(importedRoot);
    } catch (_) {}
    try {
      onProgress?.call(1.0, 'Hoàn tất nhập gói bài học.');
    } catch (_) {}

    return ManualImportResult(
      packageId: packageId,
      grade: validated.grade,
      addedUnitCount: preview.addedUnitCount,
      updatedUnitCount: preview.updatedUnitCount,
      totalItemCount: validated.totalItemCount,
      extractedDirPath: targetDir.path,
    );
  }

  static void _extractManualFilesSync(
    ({
      String targetDirPath,
      Uint8List unitsJsonBytes,
      Map<String, Uint8List> audioBytesByFileName,
    })
    args,
  ) {
    final targetDir = Directory(args.targetDirPath);
    final audioDir = Directory(p.join(args.targetDirPath, 'audio'));
    targetDir.createSync(recursive: true);
    audioDir.createSync(recursive: true);

    File(p.join(args.targetDirPath, 'units.json'))
        .writeAsBytesSync(args.unitsJsonBytes, flush: true);
    for (final entry in args.audioBytesByFileName.entries) {
      File(p.join(audioDir.path, entry.key))
          .writeAsBytesSync(entry.value, flush: true);
    }
  }

  Future<void> _cleanupUnusedImportedDirectories(Directory importedRoot) async {
    if (!await importedRoot.exists()) return;
    final rows = await _database.db.rawQuery(
      'SELECT DISTINCT audio_path FROM ${BearTimeDatabase.tableLearningItems} '
      'WHERE audio_path IS NOT NULL',
    );
    final referencedPaths = [
      for (final row in rows) p.normalize(row['audio_path']! as String),
    ];

    final children = await importedRoot.list().toList();
    for (final entity in children) {
      if (entity is! Directory) continue;
      final normalizedDir = p.normalize(entity.path);
      final stillReferenced = referencedPaths.any(
        (audioPath) => p.isWithin(normalizedDir, audioPath),
      );
      if (!stillReferenced) {
        try {
          await entity.delete(recursive: true);
        } catch (_) {
          // Bỏ qua lỗi xóa file phụ để không làm hỏng kết quả nhập đã hoàn tất.
        }
      }
    }
  }

  Future<bool> _importPackageIfNeeded(LessonPackageAsset pkg) async {
    final zipBytes = await _assetSource.loadPackageBytes(pkg.assetPath);
    final fingerprint = computeFingerprint(zipBytes);
    final configKey = '$_configPrefix${pkg.packageId}';
    final packageDir = Directory(p.join(_storageRoot.path, pkg.packageId));

    final existingMarker = await _database.getConfig(configKey);
    if (existingMarker == fingerprint) {
      final existingBundledUnits =
          Sqflite.firstIntValue(
            await _database.db.rawQuery(
              'SELECT COUNT(*) FROM ${BearTimeDatabase.tableUnits} '
              'WHERE package_id = ?',
              [pkg.packageId],
            ),
          ) ??
          0;
      // Nếu gói nhúng đã nạp xong trước đó:
      // - Còn Unit thuộc gói nhúng và thư mục vẫn còn -> bỏ qua.
      // - Không còn Unit nào thuộc gói nhúng (đã bị thay hết bằng gói nhập tay) -> cũng bỏ qua,
      //   không nạp lại gói nhúng ở mỗi lần mở app.
      if (existingBundledUnits == 0 || await packageDir.exists()) {
        return false;
      }
    }

    final archive = ZipDecoder().decodeBytes(zipBytes);
    await packageDir.create(recursive: true);

    String? unitsJsonText;
    final extractedAudioByName = <String, String>{};

    for (final entry in archive) {
      if (!entry.isFile) continue;
      final normalized = p.posix.normalize(entry.name.replaceAll('\\', '/'));
      if (normalized.startsWith('../') ||
          normalized == '..' ||
          p.posix.isAbsolute(normalized)) {
        continue;
      }

      final contentBytes = entry.content;
      if (normalized == 'units.json') {
        unitsJsonText = utf8.decode(contentBytes);
        final outFile = File(p.join(packageDir.path, 'units.json'));
        await outFile.writeAsBytes(contentBytes, flush: true);
        continue;
      }

      if (normalized.startsWith('audio/') && normalized.endsWith('.mp3')) {
        final audioFileName = p.posix.basename(normalized);
        final outFile = File(p.join(packageDir.path, 'audio', audioFileName));
        await outFile.parent.create(recursive: true);
        if (!await outFile.exists() ||
            await outFile.length() != contentBytes.length) {
          await outFile.writeAsBytes(contentBytes, flush: true);
        }
        extractedAudioByName[audioFileName] = outFile.path;
      }
    }

    if (unitsJsonText == null || unitsJsonText.trim().isEmpty) {
      throw FormatException('Gói ${pkg.packageId} thiếu units.json');
    }

    final decoded = jsonDecode(unitsJsonText) as List<Object?>;
    final units = [
      for (final raw in decoded)
        LearningUnit.fromJson(raw! as Map<String, Object?>),
    ];

    final nowMs = _now().millisecondsSinceEpoch;
    await _database.db.transaction((txn) async {
      // Đọc danh sách các Unit đã nhập tay (`package_id LIKE 'import_%'`) để BỎ QUA hoàn toàn.
      final manualUnitRows = await txn.query(
        BearTimeDatabase.tableUnits,
        columns: ['id'],
        where: 'package_id LIKE ?',
        whereArgs: ['$manualPackagePrefix%'],
      );
      final manualUnitIds = {
        for (final row in manualUnitRows) row['id']! as String,
      };

      final newBundledUnitIds = <String>{};
      final newBundledItemIds = <String>{};

      for (var unitIndex = 0; unitIndex < units.length; unitIndex++) {
        final unit = units[unitIndex];
        if (manualUnitIds.contains(unit.id)) {
          // Bỏ qua Unit đã nhập tay để lần mở app sau không ghi đè hoặc xóa chúng.
          continue;
        }
        newBundledUnitIds.add(unit.id);
        await txn.insert(BearTimeDatabase.tableUnits, {
          'id': unit.id,
          'grade': unit.grade,
          'book_name': unit.bookName,
          'unit_number': unit.unitNumber,
          'title': unit.title,
          'sort_order': unitIndex,
          'package_id': pkg.packageId,
        }, conflictAlgorithm: ConflictAlgorithm.replace);

        for (var itemIndex = 0; itemIndex < unit.items.length; itemIndex++) {
          final item = unit.items[itemIndex];
          newBundledItemIds.add(item.id);
          final localAudioPath =
              extractedAudioByName[item.audioFile] ??
              p.join(packageDir.path, 'audio', item.audioFile);

          await txn.insert(BearTimeDatabase.tableLearningItems, {
            'id': item.id,
            'unit_id': unit.id,
            'grade': unit.grade,
            'item_type': item.itemType,
            'en_text': item.enText,
            'vi_meaning': item.viMeaning,
            'audio_file': item.audioFile,
            'audio_path': localAudioPath,
            'lesson_number': item.lessonNumber,
            'phonetic': item.phonetic,
            'example_en': item.exampleEn,
            'example_vi': item.exampleVi,
            'blank_word': item.blankWord,
            'sort_order': itemIndex,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
      }

      // Dọn các bản ghi cũ thuộc đúng gói nhúng này không còn trong gói mới,
      // không bao giờ chạm tới Unit nhập tay (`import_%`) và giữ nguyên `review_state`.
      final existingUnitRows = await txn.query(
        BearTimeDatabase.tableUnits,
        columns: ['id'],
        where: 'package_id = ? AND package_id NOT LIKE ?',
        whereArgs: [pkg.packageId, '$manualPackagePrefix%'],
      );
      for (final row in existingUnitRows) {
        final unitId = row['id'] as String;
        if (!newBundledUnitIds.contains(unitId)) {
          await txn.delete(
            BearTimeDatabase.tableUnits,
            where: 'id = ?',
            whereArgs: [unitId],
          );
        }
      }

      if (newBundledUnitIds.isNotEmpty) {
        final existingItemRows = await txn.rawQuery(
          '''
          SELECT li.id
          FROM ${BearTimeDatabase.tableLearningItems} li
          INNER JOIN ${BearTimeDatabase.tableUnits} u ON li.unit_id = u.id
          WHERE u.package_id = ? AND u.package_id NOT LIKE ?
          ''',
          [pkg.packageId, '$manualPackagePrefix%'],
        );
        for (final row in existingItemRows) {
          final itemId = row['id'] as String;
          if (!newBundledItemIds.contains(itemId)) {
            await txn.delete(
              BearTimeDatabase.tableLearningItems,
              where: 'id = ?',
              whereArgs: [itemId],
            );
          }
        }
      }

      await txn.insert(BearTimeDatabase.tableAppConfig, {
        'key': configKey,
        'value': fingerprint,
        'updated_at_ms': nowMs,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });

    return true;
  }

  /// Dấu vân tay nhanh (FNV-1a 32-bit + độ dài) để phát hiện gói đã nạp hay thay đổi.
  static String computeFingerprint(List<int> bytes) =>
      LessonZipValidator.computeFingerprint(bytes);
}
