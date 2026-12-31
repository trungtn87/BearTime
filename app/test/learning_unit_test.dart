import 'package:beartime/core/content/learning_unit.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> unit(Map<String, Object?> extra) => {
  'id': 'gs4_u05',
  'grade': 4,
  'book_name': 'Global Success 4',
  'unit_number': 5,
  'title': 'Things we can do',
  'items': [
    {
      'id': 'gs4_u05_01',
      'item_type': 'vocab',
      'en_text': 'ride a bike',
      'vi_meaning': 'đạp xe đạp',
      'audio_file': 'gs4_u05_01.mp3',
      ...extra,
    },
  ],
};

void main() {
  test('đọc được mục chỉ có trường bắt buộc', () {
    final item = LearningUnit.fromJson(unit({})).items.single;
    expect(item.enText, 'ride a bike');
    expect(item.supportsSentenceFill, isFalse);
  });

  test('có câu mẫu và từ khuyết thì ra được bài điền từ', () {
    final item = LearningUnit.fromJson(
      unit({'example_en': 'I can ride a bike.', 'blank_word': 'ride'}),
    ).items.single;
    expect(item.supportsSentenceFill, isTrue);
  });
}
