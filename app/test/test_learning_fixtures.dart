import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:beartime/core/audio/lesson_audio_player.dart';
import 'package:beartime/core/content/learning_unit.dart';
import 'package:beartime/core/content/lesson_package_importer.dart';

/// Trình phát âm thanh giả ghi lại mọi lần gọi phát để kiểm thử không cần plugin native.
class FakeLessonAudioPlayer implements LessonAudioPlayer {
  final playCalls = <({String? path, String text})>[];
  int stopCalls = 0;
  int disposeCalls = 0;

  @override
  Future<void> playItem({
    required String? localAudioPath,
    required String fallbackEnglishText,
  }) async {
    playCalls.add((path: localAudioPath, text: fallbackEnglishText));
  }

  @override
  Future<void> stop() async {
    stopCalls += 1;
  }

  @override
  Future<void> dispose() async {
    disposeCalls += 1;
  }
}

/// Nguồn gói zip nằm hoàn toàn trong bộ nhớ RAM cho unit test & widget test.
class InMemoryLessonAssetSource implements LessonAssetSource {
  InMemoryLessonAssetSource(this._packages);

  final Map<String, Uint8List> _packages;

  @override
  Future<List<LessonPackageAsset>> listPackages() async {
    final keys = _packages.keys.toList()..sort();
    return [
      for (final pkgId in keys)
        LessonPackageAsset(
          packageId: pkgId,
          assetPath: 'assets/lessons/$pkgId.zip',
        ),
    ];
  }

  @override
  Future<Uint8List> loadPackageBytes(String assetPath) async {
    final fileName = assetPath.split('/').last;
    final pkgId = fileName.replaceAll('.zip', '');
    final bytes = _packages[pkgId];
    if (bytes == null) {
      throw StateError('Không có gói giả $assetPath');
    }
    return bytes;
  }
}

/// Đóng gói danh sách Unit JSON thành file zip thật (có `units.json` và các `audio/*.mp3`).
Uint8List buildFakeLessonZip(List<Map<String, Object?>> unitsJson) {
  final archive = Archive();
  final jsonBytes = utf8.encode(jsonEncode(unitsJson));
  archive.addFile(ArchiveFile('units.json', jsonBytes.length, jsonBytes));

  for (final unit in unitsJson) {
    final items = unit['items']! as List<Object?>;
    for (final rawItem in items) {
      final item = rawItem! as Map<String, Object?>;
      final audioFile = item['audio_file']! as String;
      final mp3Bytes = utf8.encode('ID3_FAKE_MP3_$audioFile');
      archive.addFile(
        ArchiveFile('audio/$audioFile', mp3Bytes.length, mp3Bytes),
      );
    }
  }

  final encoded = ZipEncoder().encode(archive);
  return Uint8List.fromList(encoded);
}

/// Tạo danh sách item giả phục vụ kiểm thử chia bài / sinh câu hỏi / SQLite.
List<LearningItem> makeItems({
  required String unitId,
  required int grade,
  required int count,
  bool withSentence = true,
  int startIndex = 1,
}) {
  return [
    for (var i = 0; i < count; i++)
      LearningItem(
        id: '${unitId}_${(startIndex + i).toString().padLeft(2, '0')}',
        unitId: unitId,
        grade: grade,
        itemType: 'vocab',
        enText: 'word_${unitId}_${startIndex + i}',
        viMeaning: 'nghĩa $unitId ${startIndex + i}',
        audioFile:
            '${unitId}_${(startIndex + i).toString().padLeft(2, '0')}.mp3',
        exampleEn: withSentence
            ? 'I like word_${unitId}_${startIndex + i} very much.'
            : null,
        exampleVi: withSentence
            ? 'Tôi rất thích nghĩa $unitId ${startIndex + i}.'
            : null,
        blankWord: withSentence ? 'word_${unitId}_${startIndex + i}' : null,
      ),
  ];
}

/// Dữ liệu JSON mẫu có đủ chữ trùng, dấu nháy, gạch nối, chữ hoa, cụm nhiều từ và câu mẫu.
List<Map<String, Object?>> sampleGrade1UnitsJson() => [
  {
    'id': 'gs1_u01',
    'grade': 1,
    'book_name': 'Global Success 1',
    'unit_number': 1,
    'title': 'School and Friends',
    'items': [
      {
        'id': 'gs1_u01_01',
        'item_type': 'vocab',
        'en_text': 'apple',
        'vi_meaning': 'quả táo',
        'audio_file': 'gs1_u01_01.mp3',
        'example_en': 'This is a red apple.',
        'example_vi': 'Đây là một quả táo đỏ.',
        'blank_word': 'apple',
      },
      {
        'id': 'gs1_u01_02',
        'item_type': 'vocab',
        'en_text': 'ride a bike',
        'vi_meaning': 'đạp xe đạp',
        'audio_file': 'gs1_u01_02.mp3',
        'example_en': 'I can ride a bike.',
        'example_vi': 'Tôi có thể đạp xe đạp.',
        'blank_word': 'ride a bike',
      },
      {
        'id': 'gs1_u01_03',
        'item_type': 'vocab',
        'en_text': 'T-shirt',
        'vi_meaning': 'áo phông',
        'audio_file': 'gs1_u01_03.mp3',
        'example_en': 'He wears a blue T-shirt.',
        'example_vi': 'Cậu ấy mặc áo phông xanh.',
        'blank_word': 'T-shirt',
      },
      {
        'id': 'gs1_u01_04',
        'item_type': 'vocab',
        'en_text': "o'clock",
        'vi_meaning': 'giờ đúng',
        'audio_file': 'gs1_u01_04.mp3',
        'example_en': "It is seven o'clock now.",
        'example_vi': 'Bây giờ là bảy giờ đúng.',
        'blank_word': "o'clock",
      },
      {
        'id': 'gs1_u01_05',
        'item_type': 'vocab',
        'en_text': 'Sunday',
        'vi_meaning': 'Chủ nhật',
        'audio_file': 'gs1_u01_05.mp3',
        'example_en': 'We play football on Sunday.',
        'example_vi': 'Chúng tôi đá bóng vào Chủ nhật.',
        'blank_word': 'Sunday',
      },
      {
        'id': 'gs1_u01_06',
        'item_type': 'vocab',
        'en_text': 'book',
        'vi_meaning': 'quyển sách',
        'audio_file': 'gs1_u01_06.mp3',
        'example_en': 'Open your book please.',
        'example_vi': 'Hãy mở quyển sách của bạn ra.',
        'blank_word': 'book',
      },
    ],
  },
  {
    'id': 'ss1_u01',
    'grade': 1,
    'book_name': 'i-Learn Smart Start 1',
    'unit_number': 1,
    'title': 'Extra Word',
    'items': [
      {
        'id': 'ss1_u01_01',
        'item_type': 'vocab',
        'en_text': 'pencil',
        'vi_meaning': 'bút chì',
        'audio_file': 'ss1_u01_01.mp3',
        'example_en': 'I have a yellow pencil.',
        'example_vi': 'Tôi có một cây bút chì vàng.',
        'blank_word': 'pencil',
      },
    ],
  },
];
