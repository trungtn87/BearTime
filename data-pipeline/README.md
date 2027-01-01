# data-pipeline

Tạo gói bài học `gs1.zip` đến `gs5.zip` cho `app/`. Mỗi zip gồm `units.json` và thư mục `audio/`.

Gói gồm Global Success và các từ của i-Learn Smart Start chưa có trong Global Success.

Nguồn từ vựng đặt ở `references/` (không commit). File CSV từ vựng Smart Start (do chủ repo cung cấp, tên kết thúc
bằng `vocab.csv`) đặt ở `references/ilearn/`. Chạy từ thư mục gốc của repo:

```bash
git clone --depth 1 https://github.com/kien14593-lab/vuong-quoc-hoc-vui.git references/vuong-quoc-hoc-vui
cd data-pipeline
pip install -r requirements.txt
python extract_global_success.py   # output/gsN.json
python generate_audio_tts.py       # output/gsN.zip, cần mạng
python check_data.py --zip
python -m unittest discover -s tests -t .
```

- `sentences/gsN.txt`, `ssN.txt`: câu mẫu tự soạn cho dạng "Điền từ vào câu", mỗi dòng `từ|câu tiếng Anh|câu tiếng Việt`.
  Đáp án có thể không phải là duy nhất nếu chỉ đọc câu tiếng Anh, nên màn hình bài tập cần hiện câu tiếng Việt.
- `schema/unit.schema.json`: hợp đồng dữ liệu, khớp với `app/lib/core/content/learning_unit.dart`.
- Unit có `id` bắt đầu bằng `gs` là Global Success, `ss` là Smart Start. 87 mẫu câu trong file Smart Start chưa dùng.
- `output/`: kết quả sinh ra, không commit.
- Giọng đọc `en-US-EmmaNeural`, chậm 15%, mọi file có cùng đỉnh âm lượng, mp3 64 kbps. Cần cài `ffmpeg`.
- Nguồn không chia Lesson và không có phiên âm, nên hai trường này để trống.
