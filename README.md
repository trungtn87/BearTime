# BearTime

Ứng dụng Android giúp trẻ học tiếng Anh lớp 1–5 để đổi phút dùng điện thoại, chạy song song với Google Family Link.

## Phân vai với Google Family Link

- **Google Family Link** quản lý khung giờ được dùng máy, giờ đi ngủ, cho phép/chặn và giám sát từng ứng dụng.
- **BearTime** chỉ quản lý ví phút bên trong khung giờ đó: còn phút thì dùng, hết phút thì khóa màn hình, học bài để có thêm phút. BearTime không đọc hay điều khiển Family Link, không có lịch khung giờ và không có danh sách chặn từng ứng dụng.

## Chế độ mạng

- **Luồng lõi chạy hoàn toàn khi không có mạng**: đếm giờ, khóa máy, học bài, ôn tập SM-2, sổ câu sai và phát âm thanh hoạt động 100% không cần Internet.
- **Mạng (chỉ HTTPS)** chỉ dùng cho hai tính năng phụ huynh chủ động bật trong khu vực Phụ huynh: tải gói bài học `.zip` từ liên kết `https://` và gửi báo cáo Telegram. Lỗi mạng không làm chậm hay ảnh hưởng tới việc học và cộng phút.

**Trạng thái:** đã hoàn thành Phase 1–4 gồm pipeline tạo gói bài học, lõi đếm giờ và màn hình khóa (Phase 2), luồng học tiếng Anh lớp 1–5 đổi phút (Phase 3), và khu vực phụ huynh có mã PIN, điều chỉnh ví nhanh, bật/tắt Unit, nhập gói `.zip` từ bộ nhớ máy/HTTPS và báo cáo Telegram qua WorkManager (Phase 4).

## Học theo tuần

- Mỗi lớp chia thành các tuần khoảng 90 từ, để học một lượt hết bài của tuần thì kiếm được khoảng 3 tiếng mỗi ngày (2 phút mỗi câu đúng). Đổi mức thưởng mỗi câu thì số từ mỗi tuần tự đổi theo.
- Bài kiểm tra cuối tuần mở khi bé đã học hết bài của tuần và học trong 5 ngày khác nhau. Đề 20 câu, ưu tiên từ hay sai; đúng từ 80% thì mở tuần sau. Chưa qua vẫn được cộng phút và làm lại được ngay.
- Tuần đã mở và bài đã học từ trước luôn học lại được.
- **Ôn từ hay sai** gồm từ trong sổ câu sai và từ từng sai từ 2 lần trở lên đã đến hạn ôn lại.
- Các con số trên nằm ở `app/lib/core/policy/week_policy.dart`; mức 80% ở `reward_policy.dart`.

## Lưu ý về mã PIN phụ huynh

- Mã PIN (4–6 chữ số) được băm bằng `SHA-256` kèm salt ngẫu nhiên 16 byte và lưu cục bộ (`android:allowBackup="false"` để không sao lưu PIN hay token ra ngoài).
- **Quên mã PIN**: không có cơ chế khôi phục trực tuyến; phụ huynh phải vào Cài đặt hệ thống → Ứng dụng → BearTime → **Xóa dữ liệu ứng dụng** (sẽ mất lịch sử học, sổ câu sai và cấu hình hiện có). Nếu đang bật **Khóa gỡ cài đặt**, trước hết phải khởi động máy vào chế độ an toàn và tắt BearTime trong mục Ứng dụng quản trị thiết bị.

## Hướng dẫn tạo bot Telegram bằng BotFather

1. Mở Telegram trên điện thoại của phụ huynh, tìm tài khoản chính thức **`@BotFather`** và bấm **Start**.
2. Gửi lệnh `/newbot`, đặt tên hiển thị (ví dụ `BearTime Báo Cáo`) và đặt username kết thúc bằng `bot` (ví dụ `beartime_family_bot`).
3. `@BotFather` sẽ trả về **Bot Token** (dạng `123456789:AA...`). Không chia sẻ token này cho người khác.
4. Bấm vào liên kết bot vừa tạo trong tin nhắn của BotFather và gửi `/start` (hoặc một tin nhắn bất kỳ) cho bot.
5. Mở **BearTime → Khu vực Phụ huynh (sau khi nhập PIN) → Báo cáo Telegram**:
   - Dán **Bot Token**, bấm **Tìm chat id** và chọn tên của bạn để điền tự động Chat ID.
   - Bấm **Gửi thử** để xác nhận kết nối (hai mục *Sau mỗi phiên học* và *Tóm tắt cuối ngày (21:00)* sẽ tự bật sau khi gửi thử thành công).

| Thư mục | Nội dung |
|---|---|
| [`app/`](app/README.md) | Ứng dụng Flutter + Kotlin (lõi đếm giờ, bài học, SQLite, SM-2, khu vực phụ huynh, nhập `.zip`, báo cáo Telegram) |
| [`data-pipeline/`](data-pipeline/README.md) | Tạo gói bài học `gs1.zip`..`gs5.zip` |
| [`docs/beartime/phase-0.md`](docs/beartime/phase-0.md) | Khảo sát, kiến trúc, phân vai và giấy phép |

Tải APK thử: **Actions → BearTime CI**, chọn lần chạy mới nhất, mục `beartime-debug-apk`.
