# BearTime (ứng dụng)

Flutter + Kotlin, Android 10 trở lên (`minSdk 29`, `targetSdk 35`), chạy hoàn toàn offline, không dùng AccessibilityService hay VPN. Kiến trúc và phân vai với Google Family Link: [docs/beartime/phase-0.md](../docs/beartime/phase-0.md).

## Phân vai

- **Google Family Link**: khung giờ dùng máy, giờ đi ngủ, cho phép/chặn từng ứng dụng. Phụ huynh nên đặt **BearTime** là *Luôn cho phép* trong Family Link.
- **BearTime**: chỉ đếm và khóa theo ví phút (trừ giờ mọi ứng dụng ngoài danh sách miễn trừ hệ thống; khóa khi ví về 0 hoặc khi phụ huynh bật khóa ngay; tự reset lúc 05:00).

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

Trạng thái: đã có lõi đếm giờ, khóa khi hết phút và màn hình cấp 4 quyền (Phase 2); chưa có bài học (Phase 3) và khu vực phụ huynh (Phase 4).
