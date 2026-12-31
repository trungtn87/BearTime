"""Gộp từ vựng lớp 1-5 của hai bộ sách và ghép câu mẫu trong sentences/.

Global Success lấy từ references/vuong-quoc-hoc-vui. i-Learn Smart Start lấy từ file CSV trong
references/ilearn, chỉ giữ từ chưa có trong Global Success.

Kết quả: output/gs1.json ... gs5.json, mỗi file là danh sách Unit theo schema/unit.schema.json.
"""
import csv
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
SOURCE = ROOT.parent / "references" / "vuong-quoc-hoc-vui" / "src" / "english"
SENTENCES = ROOT / "sentences"
OUTPUT = ROOT / "output"
ILEARN = ROOT.parent / "references" / "ilearn"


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


def normalize(word):
    """Khóa so trùng: "I.T." và "IT", "Vietnam" và "Viet Nam" là một từ."""
    return re.sub(r"[^a-z]", "", word.lower())


def parse_ilearn(rows, known):
    """Trả về {lớp: [(số Unit, tên Unit, [(từ, nghĩa), ...]), ...]}, bỏ từ có trong `known`."""
    seen = {normalize(word) for word in known}
    grades = {}
    for row in rows:
        word = row["english"].strip()
        if normalize(word) in seen:
            continue
        seen.add(normalize(word))
        key = int(row["unit_number"]), row["unit_title"]
        grades.setdefault(int(row["grade"]), {}).setdefault(key, []).append(
            (word, row["vietnamese"].strip())
        )
    return {grade: [(n, t, w) for (n, t), w in units.items()] for grade, units in grades.items()}


def build_units(grade, prefix, book, units, sentences):
    """Ghép (số Unit, tên, từ) với câu mẫu thành các Unit theo schema."""
    label = f"{book} {grade}"
    unused = set(sentences)
    result = []
    for number, title, words in units:
        unit_id = f"{prefix}{grade}_u{number:02d}"
        items = []
        for index, (word, meaning) in enumerate(words, 1):
            if (number, word) not in sentences:
                raise ValueError(f"{label} Unit {number}: thiếu câu mẫu cho '{word}'")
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
            "book_name": label,
            "unit_number": number,
            "title": title,
            "items": items,
        })
    if unused:
        raise ValueError(f"{label}: câu mẫu không khớp từ nào: {sorted(unused)}")
    return result


def number_units(units, titles):
    if len(units) != len(titles):
        raise ValueError(f"{len(units)} Unit nhưng {len(titles)} tên Unit")
    return [(number, title, words) for number, (words, title) in enumerate(zip(units, titles), 1)]


def read(path):
    return path.read_text(encoding="utf-8")


def main():
    if not SOURCE.is_dir():
        sys.exit(f"Chưa có nguồn từ vựng ở {SOURCE}. Xem data-pipeline/README.md.")
    tables = sorted(ILEARN.glob("*vocab.csv"))
    if len(tables) != 1:
        sys.exit(f"Cần đúng một file *vocab.csv của i-Learn Smart Start trong {ILEARN}.")
    OUTPUT.mkdir(exist_ok=True)
    titles = parse_titles(read(SOURCE / "units.ts"))
    success = {g: parse_words(read(SOURCE / "data" / f"g{g}.ts")) for g in range(1, 6)}
    known = [word for units in success.values() for words in units for word, _ in words]
    with tables[0].open(encoding="utf-8-sig", newline="") as table:
        smart = parse_ilearn(csv.DictReader(table), known)
    for grade in range(1, 6):
        units = build_units(
            grade, "gs", "Global Success", number_units(success[grade], titles[grade]),
            parse_sentences(read(SENTENCES / f"gs{grade}.txt")),
        ) + build_units(
            grade, "ss", "i-Learn Smart Start", smart.get(grade, []),
            parse_sentences(read(SENTENCES / f"ss{grade}.txt")),
        )
        path = OUTPUT / f"gs{grade}.json"
        path.write_text(json.dumps(units, ensure_ascii=False, indent=1), encoding="utf-8")
        print(f"{path.name}: {len(units)} Unit, {sum(len(u['items']) for u in units)} từ")


if __name__ == "__main__":
    main()
