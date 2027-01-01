# BearTime (ứng dụng)

Flutter + Kotlin, Android 10 trở lên (`minSdk 29`, `targetSdk 35`), chạy hoàn toàn offline, không dùng AccessibilityService hay VPN. Kiến trúc và phân vai với Google Family Link: [docs/beartime/phase-0.md](../docs/beartime/phase-0.md).

## Phân vai

- **Google Family Link**: khung giờ dùng máy, giờ đi ngủ, cho phép/chặn từng ứng dụng. Phụ huynh nên đặt **BearTime** là *Luôn cho phép* trong Family Link.
- **BearTime**: chỉ đếm và khóa theo ví phút (trừ giờ mọi ứng dụng ngoài danh sách miễn trừ hệ thống; khóa khi ví về 0 hoặc khi phụ huynh bật khóa ngay; tự reset lúc 05:00).

## Đồng bộ gói bài học (tùy chọn cho build local)

Các gói `gs1.zip`..`gs5.zip` (sinh bởi `data-pipeline/`) không được commit lên repo công khai và bị gitignore trong `app/assets/lessons/`. Ứng dụng vẫn build và chạy được khi không có gói (hiển thị thông báo *"Chưa có gói bài học"*).

Để nhúng đủ 5 lớp trước khi build APK trên máy cá nhân, chạy từ thư mục gốc repo:

```bash
python app/tool/sync_lessons.py
```

Lần mở đầu, ứng dụng tự giải nén các gói vào thư mục cục bộ và nạp vào SQLite (`units`, `learning_items`, `study_sessions`, `wallet_ledger`, `review_state`, `app_config`). Bản release gỡ quyền `INTERNET` qua `android/app/src/release/AndroidManifest.xml` để đảm bảo offline 100%.

## Kiểm tra và build

```bash
cd app
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
```

Chạy unit test lõi Kotlin:

```bash
cd app/android
./gradlew :app:testDebugUnitTest
```

Trạng thái: đã có lõi đếm giờ, khóa khi hết phút, màn hình cấp 4 quyền (Phase 2) và màn hình học bài `/quiz` đổi phút với 3 dạng bài, SM-2, sổ câu sai và luật thưởng chống lách luật (Phase 3); chưa có khu vực phụ huynh (Phase 4).
