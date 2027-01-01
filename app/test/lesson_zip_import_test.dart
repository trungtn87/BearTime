import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:beartime/core/content/lesson_package_importer.dart';
import 'package:beartime/core/content/lesson_zip_downloader.dart';
import 'package:beartime/core/content/lesson_zip_validator.dart';
import 'package:beartime/core/database/beartime_database.dart';
import 'package:beartime/core/learning/learning_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'test_learning_fixtures.dart';

List<Map<String, Object?>> _gradeUnitsJson(
  int grade,
  List<({int unitNumber, String title, int itemCount})> specs, {
  String bookPrefix = 'gs',
}) {
  return [
    for (final spec in specs)
      {
        'id':
            '$bookPrefix${grade}_u${spec.unitNumber.toString().padLeft(2, '0')}',
        'grade': grade,
        'book_name': 'Global Success $grade',
        'unit_number': spec.unitNumber,
        'title': spec.title,
        'items': [
          for (var i = 1; i <= spec.itemCount; i++)
            {
              'id':
                  '$bookPrefix${grade}_u${spec.unitNumber.toString().padLeft(2, '0')}_${i.toString().padLeft(2, '0')}',
              'item_type': 'vocab',
              'en_text': 'word_${spec.unitNumber}_$i',
              'vi_meaning': 'nghĩa ${spec.unitNumber} $i',
              'audio_file':
                  '$bookPrefix${grade}_u${spec.unitNumber.toString().padLeft(2, '0')}_${i.toString().padLeft(2, '0')}.mp3',
            },
        ],
      },
  ];
}

Uint8List _zipEntries(Map<String, List<int>> entries) {
  final archive = Archive();
  for (final e in entries.entries) {
    archive.addFile(ArchiveFile(e.key, e.value.length, e.value));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

class _FakeHttpResponse implements LessonHttpResponse {
  _FakeHttpResponse({
    required this.statusCode,
    required this.headers,
    required this.chunks,
    this.chunkDelay = Duration.zero,
  });

  @override
  final int statusCode;

  final Map<String, String> headers;
  final List<List<int>> chunks;
  final Duration chunkDelay;

  @override
  String? header(String name) => headers[name.toLowerCase()];

  @override
  Stream<List<int>> get bodyStream async* {
    for (final chunk in chunks) {
      if (chunkDelay > Duration.zero) {
        await Future<void>.delayed(chunkDelay);
      }
      yield chunk;
    }
  }
}

class _FakeHttpClient implements LessonHttpClient {
  _FakeHttpClient(this._handler);

  final Future<LessonHttpResponse> Function(Uri uri) _handler;
  final requestedUris = <Uri>[];

  @override
  Future<LessonHttpResponse> get(Uri uri) {
    requestedUris.add(uri);
    return _handler(uri);
  }

  @override
  void close() {}
}

void main() {
  sqfliteFfiInit();

  group('LessonZipValidator', () {
    test('phát hiện gói chứa các zip con gs1..gs5 và báo hướng dẫn cụ thể', () {
      final outerZip = _zipEntries({
        'gs1.zip': utf8.encode('PK\x03\x04fake1'),
        'gs2.zip': utf8.encode('PK\x03\x04fake2'),
      });

      expect(
        () => LessonZipValidator.validateAndParse(outerZip),
        throwsA(
          isA<LessonImportException>().having(
            (e) => e.message,
            'message',
            'Hãy chọn từng gói gs1.zip đến gs5.zip',
          ),
        ),
      );
    });

    test('chặn schema sai, trùng id, item id sai tiền tố unit, lẫn nhiều lớp, thiếu mp3 và audio_file có đường dẫn', () {
      // 1. Trường lạ không nằm trong schema.
      final extraPropUnits = _gradeUnitsJson(3, [
        (unitNumber: 1, title: 'Hello', itemCount: 1),
      ]);
      extraPropUnits.first['unknown_field'] = 123;
      expect(
        () => LessonZipValidator.validateAndParse(
          buildFakeLessonZip(extraPropUnits),
        ),
        throwsA(isA<LessonImportException>()),
      );

      // 2. Trùng id Unit.
      final dupUnit = _gradeUnitsJson(3, [
        (unitNumber: 1, title: 'A', itemCount: 1),
        (unitNumber: 1, title: 'B', itemCount: 1),
      ]);
      expect(
        () => LessonZipValidator.validateAndParse(buildFakeLessonZip(dupUnit)),
        throwsA(isA<LessonImportException>()),
      );

      // 3. Item id không bắt đầu bằng id Unit của nó.
      final badPrefix = _gradeUnitsJson(3, [
        (unitNumber: 1, title: 'A', itemCount: 1),
      ]);
      ((badPrefix.first['items']! as List).first as Map)['id'] = 'gs3_u02_01';
      expect(
        () =>
            LessonZipValidator.validateAndParse(buildFakeLessonZip(badPrefix)),
        throwsA(isA<LessonImportException>()),
      );

      // 4. Lẫn 2 lớp khác nhau trong cùng một gói.
      final mixedGrades = [
        ..._gradeUnitsJson(1, [(unitNumber: 1, title: 'A', itemCount: 1)]),
        ..._gradeUnitsJson(2, [(unitNumber: 1, title: 'B', itemCount: 1)]),
      ];
      expect(
        () => LessonZipValidator.validateAndParse(
          buildFakeLessonZip(mixedGrades),
        ),
        throwsA(isA<LessonImportException>()),
      );

      // 5. audio_file có đường dẫn.
      final badAudioName = _gradeUnitsJson(3, [
        (unitNumber: 1, title: 'A', itemCount: 1),
      ]);
      ((badAudioName.first['items']! as List).first as Map)['audio_file'] =
          'nested/gs3_u01_01.mp3';
      expect(
        () => LessonZipValidator.validateAndParse(
          buildFakeLessonZip(badAudioName),
        ),
        throwsA(isA<LessonImportException>()),
      );

      // 6. Thiếu file mp3 trong gói.
      final units = _gradeUnitsJson(3, [
        (unitNumber: 1, title: 'A', itemCount: 1),
      ]);
      final missingMp3Zip = _zipEntries({
        'units.json': utf8.encode(jsonEncode(units)),
      });
      expect(
        () => LessonZipValidator.validateAndParse(missingMp3Zip),
        throwsA(isA<LessonImportException>()),
      );
    });

    test(
      'bỏ qua mục thoát đường dẫn và tôn trọng giới hạn kích thước / số mục',
      () {
        final units = _gradeUnitsJson(3, [
          (unitNumber: 1, title: 'A', itemCount: 1),
        ]);
        final zipWithTraversal = _zipEntries({
          '../evil.txt': utf8.encode('bad'),
          '/abs/evil.txt': utf8.encode('bad'),
          'units.json': utf8.encode(jsonEncode(units)),
          'audio/gs3_u01_01.mp3': utf8.encode('ID3_FAKE'),
        });
        final parsed = LessonZipValidator.validateAndParse(zipWithTraversal);
        expect(parsed.grade, 3);
        expect(parsed.units, hasLength(1));
        expect(parsed.audioBytesByFileName.keys, ['gs3_u01_01.mp3']);

        // Vượt giới hạn kích thước giải nén (test bằng giới hạn nhỏ tùy chỉnh).
        expect(
          () => LessonZipValidator.validateAndParse(
            zipWithTraversal,
            maxExtractedBytes: 10,
          ),
          throwsA(isA<LessonImportException>()),
        );

        // Vượt giới hạn số mục (test bằng giới hạn nhỏ tùy chỉnh).
        expect(
          () => LessonZipValidator.validateAndParse(
            zipWithTraversal,
            maxEntries: 2,
          ),
          throwsA(isA<LessonImportException>()),
        );
      },
    );
  });

  group('Manual import & bundled interaction', () {
    test('xem trước đúng, nhập theo từng Unit không làm mất Unit cũ, dọn thư mục cũ, gói hỏng giữ nguyên dữ liệu cũ và mở lại app không bị gói nhúng ghi đè', () async {
      final tempDir = Directory.systemTemp.createTempSync('beartime_import_');
      final db = await BearTimeDatabase.open(
        path: inMemoryDatabasePath,
        factory: databaseFactoryFfiNoIsolate,
      );
      final lessonsRoot = Directory(p.join(tempDir.path, 'lessons'));

      final bundledGs3 = buildFakeLessonZip(
        _gradeUnitsJson(3, [
          (unitNumber: 1, title: 'Bundled U1', itemCount: 6),
          (unitNumber: 2, title: 'Bundled U2', itemCount: 6),
        ]),
      );

      final importer = LessonPackageImporter(
        database: db,
        assetSource: InMemoryLessonAssetSource({'gs3': bundledGs3}),
        storageRoot: lessonsRoot,
      );
      final repo = LearningRepository(database: db, importer: importer);
      addTearDown(() async {
        await repo.close();
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      await repo.initialize();
      expect(repo.allUnits.map((u) => u.id).toList(), ['gs3_u01', 'gs3_u02']);

      // 1. Gói zip hỏng -> báo lỗi, dữ liệu cũ còn nguyên vẹn.
      await expectLater(
        importer.previewManualZipBytes(Uint8List.fromList([1, 2, 3, 4])),
        throwsA(isA<LessonImportException>()),
      );
      expect(repo.allUnits.map((u) => u.id).toList(), ['gs3_u01', 'gs3_u02']);

      // 2. Gói nhập tay chứa 1 Unit cập nhật (gs3_u01) + 2 Unit mới (gs3_u03, gs3_u04), tổng 24 từ.
      final manualZip1 = buildFakeLessonZip(
        _gradeUnitsJson(3, [
          (unitNumber: 1, title: 'Manual U1 v1', itemCount: 8),
          (unitNumber: 3, title: 'Manual U3', itemCount: 8),
          (unitNumber: 4, title: 'Manual U4', itemCount: 8),
        ]),
      );
      final preview = await importer.previewManualZipBytes(manualZip1);
      expect(preview.summaryText, 'Lớp 3: thêm 2 Unit, cập nhật 1 Unit, 24 từ');

      final imported1 = await importer.commitManualImport(preview);
      await repo.reloadCatalog();

      // Unit gs3_u02 cũ vẫn giữ nguyên; gs3_u01 cập nhật thành Manual U1 v1; thêm gs3_u03, gs3_u04.
      expect(repo.allUnits.map((u) => u.id).toList(), [
        'gs3_u01',
        'gs3_u02',
        'gs3_u03',
        'gs3_u04',
      ]);
      expect(
        repo.allUnits.firstWhere((u) => u.id == 'gs3_u01').title,
        'Manual U1 v1',
      );
      final importedDir1 = Directory(imported1.extractedDirPath);
      expect(importedDir1.existsSync(), isTrue);

      // Kiểm tra package_id = import_<fingerprint>.
      final u1Row = (await db.db.query(
        BearTimeDatabase.tableUnits,
        where: 'id = ?',
        whereArgs: ['gs3_u01'],
      )).single;
      expect(u1Row['package_id'].toString(), startsWith('import_'));

      // 3. Thay nốt gs3_u02 + cập nhật lại gs3_u01, gs3_u03, gs3_u04 -> thư mục cũ importedDir1 phải được dọn sạch!
      final manualZip2 = buildFakeLessonZip(
        _gradeUnitsJson(3, [
          (unitNumber: 1, title: 'Manual U1 v2', itemCount: 8),
          (unitNumber: 2, title: 'Manual U2 v2', itemCount: 6),
          (unitNumber: 3, title: 'Manual U3 v2', itemCount: 8),
          (unitNumber: 4, title: 'Manual U4 v2', itemCount: 8),
        ]),
      );
      final preview2 = await importer.previewManualZipBytes(manualZip2);
      final imported2 = await importer.commitManualImport(preview2);
      await repo.reloadCatalog();

      expect(Directory(imported2.extractedDirPath).existsSync(), isTrue);
      expect(importedDir1.existsSync(), isFalse);

      // 4. Mở lại app (cùng bundled gs3.zip): gói nhúng bị thay hết bằng gói nhập tay -> KHÔNG nạp lại ở mỗi lần mở!
      final relaunchReport = await importer.importAllIfNeeded();
      expect(relaunchReport.packagesImported, 0);
      expect(relaunchReport.packagesSkipped, 1);

      // 5. Ngay cả khi gói nhúng gs3.zip đổi dấu vân tay (cập nhật bản app), gói nhúng PHẢI bỏ qua các Unit import_*!
      final updatedBundledGs3 = buildFakeLessonZip(
        _gradeUnitsJson(3, [
          (unitNumber: 1, title: 'Bundled U1 NEW', itemCount: 6),
          (unitNumber: 5, title: 'Bundled U5 NEW', itemCount: 6),
        ]),
      );
      final importer2 = LessonPackageImporter(
        database: db,
        assetSource: InMemoryLessonAssetSource({'gs3': updatedBundledGs3}),
        storageRoot: lessonsRoot,
      );
      await importer2.importAllIfNeeded();
      await repo.reloadCatalog();

      // gs3_u01 vẫn là bản nhập tay Manual U1 v2 (không bị ghi đè), còn gs3_u05 mới của gói nhúng được thêm.
      expect(
        repo.allUnits.firstWhere((u) => u.id == 'gs3_u01').title,
        'Manual U1 v2',
      );
      expect(repo.allUnits.any((u) => u.id == 'gs3_u05'), isTrue);
    });

    test(
      'hỏng SQLite giữa chừng khi nhập tay thì xóa sạch thư mục dở',
      () async {
        final tempDir = Directory.systemTemp.createTempSync(
          'beartime_imp_fail_',
        );
        final db = await BearTimeDatabase.open(
          path: inMemoryDatabasePath,
          factory: databaseFactoryFfiNoIsolate,
        );
        final lessonsRoot = Directory(p.join(tempDir.path, 'lessons'));
        final importer = LessonPackageImporter(
          database: db,
          assetSource: InMemoryLessonAssetSource(const {}),
          storageRoot: lessonsRoot,
        );
        addTearDown(() async {
          await db.close();
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        });

        final zipBytes = buildFakeLessonZip(
          _gradeUnitsJson(1, [(unitNumber: 1, title: 'U1', itemCount: 6)]),
        );
        final preview = await importer.previewManualZipBytes(zipBytes);

        await db.db.execute('''
        CREATE TRIGGER fail_unit_insert
        BEFORE INSERT ON ${BearTimeDatabase.tableUnits}
        BEGIN
          SELECT RAISE(ABORT, 'disk_full');
        END;
      ''');

        await expectLater(
          importer.commitManualImport(preview),
          throwsA(isA<Exception>()),
        );

        final importedRoot = Directory(p.join(lessonsRoot.path, 'imported'));
        final remaining = importedRoot.existsSync()
            ? importedRoot.listSync()
            : const <FileSystemEntity>[];
        expect(remaining, isEmpty);
      },
    );

    test('lỗi xảy ra sau khi transaction SQLite đã commit KHÔNG được xóa thư mục âm thanh vừa nhập', () async {
      final tempDir = Directory.systemTemp.createTempSync('beartime_imp_post_');
      final db = await BearTimeDatabase.open(
        path: inMemoryDatabasePath,
        factory: databaseFactoryFfiNoIsolate,
      );
      final lessonsRoot = Directory(p.join(tempDir.path, 'lessons'));
      final importer = LessonPackageImporter(
        database: db,
        assetSource: InMemoryLessonAssetSource(const {}),
        storageRoot: lessonsRoot,
      );
      addTearDown(() async {
        await db.close();
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final zipBytes = buildFakeLessonZip(
        _gradeUnitsJson(1, [(unitNumber: 1, title: 'U1', itemCount: 6)]),
      );
      final preview = await importer.previewManualZipBytes(zipBytes);

      // Giả lập callback sau bước commit transaction ném lỗi.
      final result = await importer.commitManualImport(
        preview,
        onProgress: (progress, _) {
          if (progress >= 0.9) {
            throw StateError('post-commit callback failure');
          }
        },
      );

      final targetDir = Directory(result.extractedDirPath);
      expect(targetDir.existsSync(), isTrue);
      expect(
        File(p.join(targetDir.path, 'audio', 'gs1_u01_01.mp3')).existsSync(),
        isTrue,
      );
    });
  });

  group('LessonZipDownloader', () {
    test('chỉ chấp nhận https kể cả khi chuyển hướng', () async {
      final tempDir = Directory.systemTemp.createTempSync('beartime_dl_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final client = _FakeHttpClient((uri) async {
        if (uri.path == '/redirect-http') {
          return _FakeHttpResponse(
            statusCode: 302,
            headers: {'location': 'http://example.com/file.zip'},
            chunks: const [],
          );
        }
        return _FakeHttpResponse(
          statusCode: 200,
          headers: const {},
          chunks: const [],
        );
      });
      final downloader = LessonZipDownloader(client: client);

      await expectLater(
        downloader.downloadToTempFile(
          url: 'http://example.com/gs1.zip',
          tempDir: tempDir,
        ),
        throwsA(isA<LessonImportException>()),
      );

      await expectLater(
        downloader.downloadToTempFile(
          url: 'https://example.com/redirect-http',
          tempDir: tempDir,
        ),
        throwsA(isA<LessonImportException>()),
      );
    });

    test('báo đúng thông báo khi nội dung không phải file zip', () async {
      final tempDir = Directory.systemTemp.createTempSync('beartime_dl_html_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final client = _FakeHttpClient(
        (_) async => _FakeHttpResponse(
          statusCode: 200,
          headers: {'content-type': 'text/html'},
          chunks: [utf8.encode('<html><body>Google Drive page</body></html>')],
        ),
      );
      final downloader = LessonZipDownloader(client: client);

      await expectLater(
        downloader.downloadToTempFile(
          url: 'https://example.com/drive',
          tempDir: tempDir,
        ),
        throwsA(
          isA<LessonImportException>().having(
            (e) => e.message,
            'message',
            'Liên kết này không tải thẳng ra file zip',
          ),
        ),
      );
      expect(tempDir.listSync(), isEmpty);
    });

    test(
      'giới hạn 100 MB theo số byte thực nhận, hỗ trợ hủy và hết giờ chờ',
      () async {
        final tempDir = Directory.systemTemp.createTempSync('beartime_dl_lim_');
        addTearDown(() => tempDir.deleteSync(recursive: true));

        // 1. Vượt giới hạn byte thực nhận (dùng giới hạn nhỏ 100 byte cho test nhanh).
        final bigClient = _FakeHttpClient(
          (_) async => _FakeHttpResponse(
            statusCode: 200,
            headers: const {},
            chunks: [
              [0x50, 0x4B, 0x03, 0x04, ...List.filled(60, 1)],
              List.filled(60, 2),
            ],
          ),
        );
        final bigDownloader = LessonZipDownloader(
          client: bigClient,
          maxBytes: 100,
        );
        await expectLater(
          bigDownloader.downloadToTempFile(
            url: 'https://example.com/big.zip',
            tempDir: tempDir,
          ),
          throwsA(isA<LessonImportException>()),
        );
        expect(tempDir.listSync(), isEmpty);

        // 2. Hết giờ chờ khi không nhận được byte nào.
        final slowClient = _FakeHttpClient(
          (_) async => _FakeHttpResponse(
            statusCode: 200,
            headers: const {},
            chunks: [
              [0x50, 0x4B, 0x03, 0x04],
            ],
            chunkDelay: const Duration(milliseconds: 200),
          ),
        );
        final timeoutDownloader = LessonZipDownloader(
          client: slowClient,
          idleTimeout: const Duration(milliseconds: 40),
        );
        await expectLater(
          timeoutDownloader.downloadToTempFile(
            url: 'https://example.com/slow.zip',
            tempDir: tempDir,
          ),
          throwsA(isA<LessonImportException>()),
        );
        expect(tempDir.listSync(), isEmpty);

        // 3. Hủy giữa chừng.
        final cancelToken = DownloadCancelToken();
        final cancelClient = _FakeHttpClient(
          (_) async => _FakeHttpResponse(
            statusCode: 200,
            headers: const {},
            chunks: [
              [0x50, 0x4B, 0x03, 0x04],
              [1, 2, 3, 4],
            ],
            chunkDelay: const Duration(milliseconds: 60),
          ),
        );
        final cancelDownloader = LessonZipDownloader(client: cancelClient);
        Timer(const Duration(milliseconds: 20), cancelToken.cancel);
        await expectLater(
          cancelDownloader.downloadToTempFile(
            url: 'https://example.com/cancel.zip',
            tempDir: tempDir,
            cancelToken: cancelToken,
          ),
          throwsA(isA<DownloadCancelledException>()),
        );
        expect(tempDir.listSync(), isEmpty);
      },
    );
  });
}
