# BearTime

Ứng dụng Android giúp trẻ học tiếng Anh lớp 1–5 để đổi phút dùng điện thoại, chạy song song với Google Family Link.

## Phân vai với Google Family Link

- **Google Family Link** quản lý khung giờ được dùng máy, giờ đi ngủ, cho phép/chặn và giám sát từng ứng dụng.
- **BearTime** chỉ quản lý ví phút bên trong khung giờ đó: còn phút thì dùng, hết phút thì khóa màn hình, học bài để có thêm phút. BearTime không đọc hay điều khiển Family Link, không có lịch khung giờ và không có danh sách chặn từng ứng dụng.

**Trạng thái:** đã hoàn thành lõi đếm giờ, màn hình khóa khi hết phút, màn hình cấp quyền (Phase 2) và luồng học tiếng Anh lớp 1–5 đổi phút offline (Phase 3). Chưa có khu vực phụ huynh (Phase 4).

| Thư mục | Nội dung |
|---|---|
| [`app/`](app/README.md) | Ứng dụng Flutter + Kotlin (lõi đếm giờ, bài học offline, SQLite, SM-2, sổ câu sai) |
| [`data-pipeline/`](data-pipeline/README.md) | Tạo gói bài học `gs1.zip`..`gs5.zip` |
| [`docs/beartime/phase-0.md`](docs/beartime/phase-0.md) | Khảo sát, kiến trúc, phân vai và giấy phép |

Tải APK thử: **Actions → BearTime CI**, chọn lần chạy mới nhất, mục `beartime-debug-apk`.
