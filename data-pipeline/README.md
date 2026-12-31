# data-pipeline

Tạo gói bài học `gs1.zip` đến `gs5.zip` cho `app/`. Mỗi zip gồm `units.json` và thư mục `audio/`.

Nguồn từ vựng đặt ở `references/` (không commit). Chạy từ thư mục gốc của repo:

```bash
git clone --depth 1 https://github.com/kien14593-lab/vuong-quoc-hoc-vui.git references/vuong-quoc-hoc-vui
cd data-pipeline
pip install -r requirements.txt
python extract_global_success.py   # output/gsN.json
python generate_audio_tts.py       # output/gsN.zip, cần mạng
python check_data.py --zip
python -m unittest discover -s tests -t .
```

- `sentences/gsN.txt`: câu mẫu tự soạn cho dạng "Điền từ vào câu", mỗi dòng `từ|câu tiếng Anh|câu tiếng Việt`.
  Đáp án có thể không phải là duy nhất nếu chỉ đọc câu tiếng Anh, nên màn hình bài tập cần hiện câu tiếng Việt.
- `schema/unit.schema.json`: hợp đồng dữ liệu, khớp với `app/lib/core/content/learning_unit.dart`.
- `output/`: kết quả sinh ra, không commit.
- Giọng đọc `en-US-AnaNeural`, mp3 48 kbps.
- Nguồn không chia Lesson và không có phiên âm, nên hai trường này để trống.
