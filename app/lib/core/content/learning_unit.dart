/// Một Unit trong gói bài học. Hợp đồng dữ liệu nằm ở
/// `data-pipeline/schema/unit.schema.json`.
class LearningUnit {
  const LearningUnit({
    required this.id,
    required this.grade,
    required this.bookName,
    required this.unitNumber,
    required this.title,
    required this.items,
  });

  factory LearningUnit.fromJson(Map<String, Object?> json) => LearningUnit(
    id: json['id']! as String,
    grade: json['grade']! as int,
    bookName: json['book_name']! as String,
    unitNumber: json['unit_number']! as int,
    title: json['title']! as String,
    items: [
      for (final item in json['items']! as List<Object?>)
        LearningItem.fromJson(item! as Map<String, Object?>),
    ],
  );

  final String id;
  final int grade;
  final String bookName;
  final int unitNumber;
  final String title;
  final List<LearningItem> items;
}

class LearningItem {
  const LearningItem({
    required this.id,
    required this.itemType,
    required this.enText,
    required this.viMeaning,
    required this.audioFile,
    this.lessonNumber,
    this.phonetic,
    this.exampleEn,
    this.exampleVi,
    this.blankWord,
  });

  factory LearningItem.fromJson(Map<String, Object?> json) => LearningItem(
    id: json['id']! as String,
    itemType: json['item_type']! as String,
    enText: json['en_text']! as String,
    viMeaning: json['vi_meaning']! as String,
    audioFile: json['audio_file']! as String,
    lessonNumber: json['lesson_number'] as int?,
    phonetic: json['phonetic'] as String?,
    exampleEn: json['example_en'] as String?,
    exampleVi: json['example_vi'] as String?,
    blankWord: json['blank_word'] as String?,
  );

  final String id;
  final String itemType;
  final String enText;
  final String viMeaning;
  final String audioFile;

  // Nguồn vuong-quoc-hoc-vui không có sẵn các trường dưới đây.
  final int? lessonNumber;
  final String? phonetic;
  final String? exampleEn;
  final String? exampleVi;
  final String? blankWord;

  /// Chỉ ra được bài "Điền từ vào câu" khi có câu mẫu và từ cần điền.
  bool get supportsSentenceFill => exampleEn != null && blankWord != null;
}
