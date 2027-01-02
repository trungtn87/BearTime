"""Sinh mp3 bằng edge-tts rồi đóng gói output/gsN.zip (units.json + audio/).

Chạy sau extract_global_success.py:  python generate_audio_tts.py [1 2 ...]
Cần có ffmpeg để đưa mọi từ về cùng mức âm lượng đỉnh.
File mp3 đã có thì giữ lại, nên chạy lại chỉ làm phần còn thiếu hoặc khác giọng.
"""
import asyncio
import json
import os
import re
import subprocess
import sys
import zipfile
from pathlib import Path

OUTPUT = Path(__file__).resolve().parent / "output"
VOICE = "en-US-EmmaNeural"
RATE = "-15%"
PEAK_DB = -1.5  # đỉnh âm lượng của mọi file
# Chữ viết tắt mà giọng máy dễ đọc thành từ thường.
SPOKEN = {"IT": "I.T.", "PE": "P.E."}


def cache_key(text):
    """Đổi từ, giọng, tốc độ hay âm lượng thì phải đọc lại."""
    return f"{VOICE}|{RATE}|{PEAK_DB}|{SPOKEN.get(text, text)}"


def normalize(source, target):
    """Khuếch đại `source` để đỉnh đạt PEAK_DB rồi ghi mp3 64 kbps ra `target`."""
    ffmpeg = ["ffmpeg", "-hide_banner", "-nostdin", "-y", "-i", str(source)]
    log = subprocess.run(
        [*ffmpeg, "-af", "volumedetect", "-f", "null", "-"],
        check=True, capture_output=True, text=True,
    ).stderr
    gain = PEAK_DB - float(re.search(r"max_volume: (\S+) dB", log)[1])
    subprocess.run(
        [*ffmpeg, "-af", f"volume={gain:.1f}dB", "-b:a", "64k", "-f", "mp3", str(target)],
        check=True, capture_output=True,
    )


async def speak(text, path, limit):
    import edge_tts

    async with limit:
        raw, partial = path.with_suffix(".raw"), path.with_suffix(".part")
        for attempt in range(4):
            try:
                await edge_tts.Communicate(
                    SPOKEN.get(text, text), VOICE, rate=RATE, proxy=os.environ.get("HTTPS_PROXY")
                ).save(str(raw))
                await asyncio.to_thread(normalize, raw, partial)
                partial.replace(path)
                raw.unlink()
                return
            except Exception:
                if attempt == 3:
                    raise
                await asyncio.sleep(2 ** attempt)


async def build(grade):
    units = json.loads((OUTPUT / f"gs{grade}.json").read_text(encoding="utf-8"))
    audio = OUTPUT / "audio" / f"gs{grade}"
    audio.mkdir(parents=True, exist_ok=True)
    items = [item for unit in units for item in unit["items"]]
    limit = asyncio.Semaphore(8)
    # File mp3 đặt tên theo id; nếu từ ở id đó hoặc giọng đổi thì phải đọc lại.
    index_path = audio / "index.json"
    done = json.loads(index_path.read_text(encoding="utf-8")) if index_path.exists() else {}
    todo = [
        item for item in items
        if done.get(item["audio_file"]) != cache_key(item["en_text"]) or not (audio / item["audio_file"]).exists()
    ]
    results = await asyncio.gather(
        *(speak(item["en_text"], audio / item["audio_file"], limit) for item in todo),
        return_exceptions=True,
    )
    failed = []
    for item, error in zip(todo, results):
        if error is None:
            done[item["audio_file"]] = cache_key(item["en_text"])
        else:
            failed.append((item["en_text"], error))
    index_path.write_text(json.dumps(done, ensure_ascii=False), encoding="utf-8")
    if failed:
        sys.exit(f"Lớp {grade}: {len(failed)} từ lỗi, ví dụ {failed[0]}. Chạy lại để thử tiếp.")
    with zipfile.ZipFile(OUTPUT / f"gs{grade}.zip", "w") as package:
        package.write(OUTPUT / f"gs{grade}.json", "units.json", zipfile.ZIP_DEFLATED)
        for item in items:
            package.write(audio / item["audio_file"], f"audio/{item['audio_file']}")
    print(f"gs{grade}.zip: {len(items)} file mp3")


async def main():
    for grade in [int(a) for a in sys.argv[1:]] or range(1, 6):
        await build(grade)


if __name__ == "__main__":
    asyncio.run(main())
