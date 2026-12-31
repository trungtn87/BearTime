import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../database/beartime_database.dart';
import 'learning_unit.dart';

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

/// Giải nén gói `gs1.zip`..`gs5.zip` vào thư mục cục bộ của app và nạp SQLite.
///
/// Đảm bảo:
/// - Nạp lại an toàn nếu lần trước bị dở dang (chưa ghi dấu hoàn tất trong `app_config`).
/// - Không nạp trùng nếu gói đã nạp xong cùng dấu vân tay nội dung.
/// - Không xóa lịch sử ôn tập `review_state` khi nạp lại.
class LessonPackageImporter {
  LessonPackageImporter({
    required BearTimeDatabase database,
    required LessonAssetSource assetSource,
    required Directory storageRoot,
    DateTime Function()? now,
  }) : _database = database,
       _assetSource = assetSource,
       _storageRoot = storageRoot,
       _now = now ?? DateTime.now;

  static const _configPrefix = 'pkg_imported_';

  final BearTimeDatabase _database;
  final LessonAssetSource _assetSource;
  final Directory _storageRoot;
  final DateTime Function() _now;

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

  Future<bool> _importPackageIfNeeded(LessonPackageAsset pkg) async {
    final zipBytes = await _assetSource.loadPackageBytes(pkg.assetPath);
    final fingerprint = computeFingerprint(zipBytes);
    final configKey = '$_configPrefix${pkg.packageId}';
    final packageDir = Directory(p.join(_storageRoot.path, pkg.packageId));

    final existingMarker = await _database.getConfig(configKey);
    if (existingMarker == fingerprint && await packageDir.exists()) {
      final existingUnits =
          Sqflite.firstIntValue(
            await _database.db.rawQuery(
              'SELECT COUNT(*) FROM ${BearTimeDatabase.tableUnits} '
              'WHERE package_id = ?',
              [pkg.packageId],
            ),
          ) ??
          0;
      if (existingUnits > 0) {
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
      final newUnitIds = <String>{};
      final newItemIds = <String>{};

      for (var unitIndex = 0; unitIndex < units.length; unitIndex++) {
        final unit = units[unitIndex];
        newUnitIds.add(unit.id);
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
          newItemIds.add(item.id);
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

      // Dọn các bản ghi cũ không còn trong gói mới (nếu gói được cập nhật),
      // nhưng giữ nguyên bảng review_state và lịch sử học.
      final existingUnitRows = await txn.query(
        BearTimeDatabase.tableUnits,
        columns: ['id'],
        where: 'package_id = ?',
        whereArgs: [pkg.packageId],
      );
      for (final row in existingUnitRows) {
        final unitId = row['id'] as String;
        if (!newUnitIds.contains(unitId)) {
          await txn.delete(
            BearTimeDatabase.tableUnits,
            where: 'id = ?',
            whereArgs: [unitId],
          );
        }
      }

      if (newUnitIds.isNotEmpty) {
        final existingItemRows = await txn.rawQuery(
          '''
          SELECT li.id
          FROM ${BearTimeDatabase.tableLearningItems} li
          INNER JOIN ${BearTimeDatabase.tableUnits} u ON li.unit_id = u.id
          WHERE u.package_id = ?
          ''',
          [pkg.packageId],
        );
        for (final row in existingItemRows) {
          final itemId = row['id'] as String;
          if (!newItemIds.contains(itemId)) {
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
  static String computeFingerprint(List<int> bytes) {
    var hash = 0x811c9dc5;
    for (final b in bytes) {
      hash ^= b & 0xff;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return '${bytes.length}_${hash.toRadixString(16).padLeft(8, '0')}';
  }
}
