"""Kiểm tra gói bài học: đủ trường, không trùng id, đủ file mp3 (nếu đã có zip).

python check_data.py          kiểm tra output/gs*.json
python check_data.py --zip    bắt buộc có đủ 5 zip và mọi mp3 trong đó
"""
import json
import re
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent


def check_units(units, schema):
    """Trả về danh sách lỗi; rỗng nghĩa là đạt."""
    errors, seen = [], set()

    def check(record, rules):
        label = record.get("id", "?")
        for key in rules["required"]:
            if record.get(key) in (None, "", []):
                errors.append(f"{label}: thiếu {key}")
        for key, value in record.items():
            rule = rules["properties"].get(key)
            if rule is None:
                errors.append(f"{label}: trường lạ {key}")
            elif "pattern" in rule and not re.search(rule["pattern"], str(value)):
                errors.append(f"{label}: {key} sai dạng: {value}")
        if label in seen:
            errors.append(f"{label}: trùng id")
        seen.add(label)

    for unit in units:
        check(unit, schema)
        for item in unit.get("items", []):
            check(item, schema["properties"]["items"]["items"])
    return errors


def check_zip(path, units):
    if not path.exists():
        return [f"thiếu {path.name}"]
    with zipfile.ZipFile(path) as package:
        sizes = {info.filename: info.file_size for info in package.infolist()}
        errors = [] if "units.json" in sizes else [f"{path.name}: thiếu units.json"]
        if not errors and json.loads(package.read("units.json")) != units:
            errors.append(f"{path.name}: units.json khác bản JSON hiện tại")
    for unit in units:
        for item in unit["items"]:
            if not sizes.get(f"audio/{item['audio_file']}"):
                errors.append(f"{path.name}: thiếu hoặc rỗng {item['audio_file']}")
    return errors


def main():
    schema = json.loads((ROOT / "schema" / "unit.schema.json").read_text(encoding="utf-8"))
    errors, total = [], 0
    for grade in range(1, 6):
        path = ROOT / "output" / f"gs{grade}.json"
        if not path.exists():
            errors.append(f"thiếu {path.name}")
            continue
        units = json.loads(path.read_text(encoding="utf-8"))
        total += sum(len(unit["items"]) for unit in units)
        errors += check_units(units, schema)
        if "--zip" in sys.argv:
            errors += check_zip(path.with_suffix(".zip"), units)
    if errors:
        sys.exit("\n".join(errors[:20]) + f"\n{len(errors)} lỗi")
    print(f"Đạt: {total} từ" + (", đủ mp3" if "--zip" in sys.argv else " (chưa kiểm tra mp3)"))


if __name__ == "__main__":
    main()
