"""Sinh mp3 bằng edge-tts rồi đóng gói output/gsN.zip (units.json + audio/).

Chạy sau extract_global_success.py:  python generate_audio_tts.py [1 2 ...]
File mp3 đã có thì giữ lại, nên chạy lại chỉ làm phần còn thiếu.
"""
import asyncio
import json
import os
import sys
import zipfile
from pathlib import Path

OUTPUT = Path(__file__).resolve().parent / "output"
VOICE = "en-US-AnaNeural"  # giọng trẻ em; mặc định của edge-tts là mp3 48 kbps
# Chữ viết tắt mà giọng máy dễ đọc thành từ thường.
SPOKEN = {"IT": "I.T.", "PE": "P.E."}


async def speak(text, path, limit):
    import edge_tts

    async with limit:
        partial = path.with_suffix(".part")
        for attempt in range(4):
            try:
                await edge_tts.Communicate(
                    SPOKEN.get(text, text), VOICE, proxy=os.environ.get("HTTPS_PROXY")
                ).save(str(partial))
                partial.replace(path)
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
    # File mp3 đặt tên theo id; nếu từ ở id đó đổi thì phải đọc lại.
    index_path = audio / "index.json"
    done = json.loads(index_path.read_text(encoding="utf-8")) if index_path.exists() else {}
    todo = [
        item for item in items
        if done.get(item["audio_file"]) != item["en_text"] or not (audio / item["audio_file"]).exists()
    ]
    results = await asyncio.gather(
        *(speak(item["en_text"], audio / item["audio_file"], limit) for item in todo),
        return_exceptions=True,
    )
    failed = []
    for item, error in zip(todo, results):
        if error is None:
            done[item["audio_file"]] = item["en_text"]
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
