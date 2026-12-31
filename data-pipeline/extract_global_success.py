"""Bóc từ vựng lớp 1-5 từ references/vuong-quoc-hoc-vui và ghép câu mẫu trong sentences/.

Kết quả: output/gs1.json ... gs5.json, mỗi file là danh sách Unit theo schema/unit.schema.json.
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
SOURCE = ROOT.parent / "references" / "vuong-quoc-hoc-vui" / "src" / "english"
SENTENCES = ROOT / "sentences"
OUTPUT = ROOT / "output"


def parse_words(ts_source):
    """Trả về [[(từ, nghĩa), ...], ...], mỗi phần tử là một Unit theo thứ tự."""
    body = ts_source.split("string[] = [", 1)[1]
    return [
        [tuple(line.strip().split("|")[:2]) for line in block.splitlines() if line.strip()]
        for block in re.findall(r"`([^`]*)`", body)
    ]


def parse_titles(ts_source):
    """Trả về {lớp: [tên Unit, ...]} từ bảng UNIT_TITLES."""
    body = ts_source.split("UNIT_TITLES", 1)[1].split("\n};", 1)[0]
    titles = {}
    for grade, block in re.findall(r"^  ([1-5]): \[(.*?)^  \],", body, re.M | re.S):
        quoted = re.findall(r"""'((?:[^'\\]|\\.)*)'|"([^"]*)\"""", block)
        titles[int(grade)] = [(a or b).replace("\\'", "'") for a, b in quoted]
    return titles


def parse_sentences(text):
    """Trả về {(số Unit, từ): (câu tiếng Anh, câu tiếng Việt)}."""
    result, unit = {}, None
    for line in text.splitlines():
        if line.startswith("## "):
            unit = int(line[3:])
        elif line.strip():
            word, english, vietnamese = line.split("|")
            if (unit, word) in result:
                raise ValueError(f"Trùng câu mẫu: Unit {unit}, {word}")
            result[unit, word] = (english, vietnamese)
    return result


def find_blank(word, sentence):
    """Đoạn chữ cần che trong câu. Từ phải xuất hiện đúng một lần, nếu không đáp án bị lộ."""
    found = re.findall(rf"(?<![\w-]){re.escape(word)}(?![\w-])", sentence, re.I)
    if len(found) != 1:
        raise ValueError(f"'{word}' xuất hiện {len(found)} lần trong câu: {sentence}")
    return found[0]


def build_grade(grade, units, titles, sentences):
    if len(units) != len(titles):
        raise ValueError(f"Lớp {grade}: {len(units)} Unit nhưng {len(titles)} tên Unit")
    unused = set(sentences)
    result = []
    for number, (words, title) in enumerate(zip(units, titles), 1):
        unit_id = f"gs{grade}_u{number:02d}"
        items = []
        for index, (word, meaning) in enumerate(words, 1):
            if (number, word) not in sentences:
                raise ValueError(f"Lớp {grade} Unit {number}: thiếu câu mẫu cho '{word}'")
            english, vietnamese = sentences[number, word]
            unused.discard((number, word))
            item_id = f"{unit_id}_{index:02d}"
            items.append({
                "id": item_id,
                "item_type": "vocab",
                "en_text": word,
                "vi_meaning": meaning,
                "example_en": english,
                "example_vi": vietnamese,
                "blank_word": find_blank(word, english),
                "audio_file": f"{item_id}.mp3",
            })
        result.append({
            "id": unit_id,
            "grade": grade,
            "book_name": f"Global Success {grade}",
            "unit_number": number,
            "title": title,
            "items": items,
        })
    if unused:
        raise ValueError(f"Lớp {grade}: câu mẫu không khớp từ nào: {sorted(unused)}")
    return result


def read(path):
    return path.read_text(encoding="utf-8")


def main():
    if not SOURCE.is_dir():
        sys.exit(f"Chưa có nguồn từ vựng ở {SOURCE}. Xem data-pipeline/README.md.")
    OUTPUT.mkdir(exist_ok=True)
    titles = parse_titles(read(SOURCE / "units.ts"))
    for grade in range(1, 6):
        units = build_grade(
            grade,
            parse_words(read(SOURCE / "data" / f"g{grade}.ts")),
            titles[grade],
            parse_sentences(read(SENTENCES / f"gs{grade}.txt")),
        )
        path = OUTPUT / f"gs{grade}.json"
        path.write_text(json.dumps(units, ensure_ascii=False, indent=1), encoding="utf-8")
        print(f"{path.name}: {len(units)} Unit, {sum(len(u['items']) for u in units)} từ")


if __name__ == "__main__":
    main()
