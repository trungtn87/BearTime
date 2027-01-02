# BearTime (ứng dụng)

Flutter + Kotlin, Android 10 trở lên (`minSdk 29`, `targetSdk 35`), không dùng AccessibilityService hay VPN. Kiến trúc và phân vai với Google Family Link: [docs/beartime/phase-0.md](../docs/beartime/phase-0.md).

- **Chạy không cần mạng cho luồng lõi**: đếm giờ, khóa máy, học bài và phát âm thanh hoạt động 100% khi không có mạng.
- **Quyền `INTERNET` (chỉ HTTPS)**: khai báo trong `android/app/src/main/AndroidManifest.xml` với `android:usesCleartextTraffic="false"` và `android:allowBackup="false"`, chỉ dùng khi phụ huynh chủ động tải gói `.zip` qua `https://` hoặc bật báo cáo Telegram (gửi nền bằng WorkManager).

## Phân vai

- **Google Family Link**: khung giờ dùng máy, giờ đi ngủ, cho phép/chặn từng ứng dụng. Phụ huynh nên đặt **BearTime** là *Luôn cho phép* trong Family Link.
- **BearTime**: chỉ đếm và khóa theo ví phút (trừ giờ mọi ứng dụng ngoài danh sách miễn trừ hệ thống; khóa khi ví về 0 hoặc khi phụ huynh bật khóa ngay; tự reset lúc 05:00).

## Khu vực phụ huynh (Phase 4)

- **Mã PIN (4–6 chữ số)**: lưu `SHA-256(salt + PIN)` trong Kotlin (`SharedPreferences` `parent_pin`, `allowBackup="false"`). Sai 5 lần liên tiếp bị khóa nhập 120 giây tính theo `elapsedRealtime` (chống chỉnh đồng hồ, khởi động lại máy khi đang khóa sẽ tính lại đủ 120 giây).
  - **Quên PIN**: phải xóa dữ liệu ứng dụng trong Cài đặt Android; lịch sử học chỉ lấy lại được từ bản sao lưu. Nếu đang bật khóa gỡ cài đặt: khởi động vào chế độ an toàn, tắt BearTime trong mục Ứng dụng quản trị thiết bị rồi mới xóa dữ liệu được.
- **Bảng điều khiển nhanh**: `+10 phút`, `-10 phút` (không tính vào số phút bé kiếm được trong ngày, ghi sổ cái `wallet_ledger`), `Khóa máy ngay` / `Mở khóa`, xem số phút còn lại/đã kiếm/đã dùng theo thời gian thực.
- **Bật/tắt Unit**: lưu `disabled_unit_ids` trong `app_config`, yêu cầu mỗi lớp đang bật có ít nhất 6 từ, giữ nguyên `review_state` khi tắt và bật lại.
- **Nhập gói bài `.zip`**: chọn từng gói `gs1.zip`..`gs5.zip` từ bộ nhớ máy (miễn trừ tạm ứng dụng chọn file tối đa 3 phút khi ví bằng 0) hoặc từ URL `https://`, kiểm tra schema/kích thước trước khi ghi, xem trước rồi mới nhập từng Unit.
- **Báo cáo Telegram**: gửi bằng WorkManager + `HttpURLConnection` (văn bản thuần tiếng Việt, không `parse_mode`), có hàng đợi bền tối đa 50 tin và tóm tắt cuối ngày lúc 21:00.
  - **Cảnh báo bảo mật** (hai công tắc riêng, mặc định bật): báo khi nhập sai mã PIN 3 lần liên tiếp và khi bị khóa nhập ở lần thứ 5; báo mỗi lần khu vực phụ huynh được mở hoặc mã PIN được đổi. Tin ghi giờ xảy ra và không chứa mã đã nhập. Mất mạng thì tin chờ trong hàng đợi.
- **Sao lưu và đổi máy**: lưu tiến độ ra file, gửi vào Telegram, hoặc khôi phục từ file.
  - File `BearTime-sao-luu-<ngày>.zip` gồm buổi học (sao, tuần đã qua), trạng thái ôn từ, Unit đã tắt. **Không** có ví phút, sổ cái thưởng, mã PIN, bot token, nên khôi phục không cộng phút.
  - Khôi phục là gộp: buổi học trùng id bị bỏ qua, mỗi từ giữ trạng thái ôn gần hơn. Chọn nhầm bản cũ không làm mất tiến độ.
  - Khi đã cài Telegram, ngày nào bé có học thì 21:00 tự gửi bản mới nhất (tắt được trong mục Báo cáo Telegram). Mất mạng thì chờ gửi lại.
  - **Đổi máy**: cài BearTime trên máy mới, đặt PIN, nhập gói bài học nếu APK không nhúng sẵn, rồi vào **Phụ huynh → Sao lưu và đổi máy → Khôi phục từ file**. Cấu hình Telegram phải nhập lại.
- **Khóa gỡ cài đặt** (tùy chọn): dùng quyền quản trị thiết bị nên Android không cho gỡ app, xóa dữ liệu hay buộc dừng; màn hình tắt quyền bị chặn bằng mã PIN (đúng PIN được 2 phút để gỡ). Chế độ an toàn, máy tính (adb) và khôi phục cài đặt gốc vẫn gỡ được.

### Tạo bot Telegram bằng BotFather

1. Trên điện thoại phụ huynh, mở Telegram, tìm **`@BotFather`** → gửi `/newbot` và làm theo hướng dẫn để nhận **Bot Token**.
2. Mở cuộc trò chuyện với bot vừa tạo và gửi `/start`.
3. Vào **BearTime → Phụ huynh → Báo cáo Telegram**, nhập **Bot Token**, bấm **Tìm chat id** để chọn tài khoản của bạn, rồi bấm **Gửi thử**.

## Đồng bộ gói bài học (tùy chọn cho build local)

Các gói `gs1.zip`..`gs5.zip` (sinh bởi `data-pipeline/`) không được commit lên repo công khai và bị gitignore trong `app/assets/lessons/`. Ứng dụng vẫn build và chạy được khi không có gói (hiển thị thông báo *"Chưa có gói bài học"* và phụ huynh có thể nhập gói `.zip` ngay trong khu vực Phụ huynh).

Để nhúng đủ 5 lớp trước khi build APK trên máy cá nhân, chạy từ thư mục gốc repo:

```bash
python app/tool/sync_lessons.py
```

Lần mở đầu, ứng dụng tự giải nén các gói vào thư mục cục bộ và nạp vào SQLite (`units`, `learning_items`, `study_sessions`, `wallet_ledger`, `review_state`, `app_config`). Các Unit nhập tay có `package_id = import_<dấu vân tay>` và không bị gói nhúng ghi đè ở những lần mở app sau.

## Kiểm tra và build

```bash
cd app
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
flutter build apk --release
```

Chạy unit test lõi Kotlin:

```bash
cd app/android
./gradlew :app:testDebugUnitTest
```

Trạng thái: đã hoàn thành Phase 2 (lõi đếm giờ, khóa máy, cấp 4 quyền), Phase 3 (học bài `/quiz`, 3 dạng bài, SM-2, sổ câu sai, luật thưởng) và Phase 4 (khu vực phụ huynh `/parent`, mã PIN, điều khiển nhanh, bật/tắt Unit, nhập gói `.zip` và báo cáo Telegram).
