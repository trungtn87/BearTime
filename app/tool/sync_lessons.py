"""Chép 5 gói bài học gs1.zip..gs5.zip từ data-pipeline/output/ sang app/assets/lessons/.

Chạy từ thư mục gốc repo:
    python app/tool/sync_lessons.py
"""

from __future__ import annotations

import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SOURCE_DIR = ROOT / "data-pipeline" / "output"
TARGET_DIR = ROOT / "app" / "assets" / "lessons"
PACKAGES = [f"gs{grade}.zip" for grade in range(1, 6)]


def main() -> int:
    if not SOURCE_DIR.is_dir():
        print(
            f"Không tìm thấy thư mục nguồn: {SOURCE_DIR}\n"
            "Hãy chạy data-pipeline theo data-pipeline/README.md trước.",
            file=sys.stderr,
        )
        return 1

    missing = [name for name in PACKAGES if not (SOURCE_DIR / name).is_file()]
    if missing:
        print(
            f"Thiếu gói bài học trong {SOURCE_DIR}: {', '.join(missing)}",
            file=sys.stderr,
        )
        return 1

    TARGET_DIR.mkdir(parents=True, exist_ok=True)
    total_bytes = 0
    for name in PACKAGES:
        src = SOURCE_DIR / name
        dst = TARGET_DIR / name
        shutil.copy2(src, dst)
        size = dst.stat().st_size
        total_bytes += size
        print(f"Đã chép {name}: {size:,} bytes ({size / (1024 * 1024):.2f} MB)")

    print(
        f"Hoàn tất {len(PACKAGES)} gói -> {TARGET_DIR} "
        f"(tổng {total_bytes:,} bytes / {total_bytes / (1024 * 1024):.2f} MB)"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
