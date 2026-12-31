# BearTime

Ứng dụng Android giúp trẻ học tiếng Anh lớp 1–5 để đổi phút dùng điện thoại, chạy song song với Google Family Link.

## Phân vai với Google Family Link

- **Google Family Link** quản lý khung giờ được dùng máy, giờ đi ngủ, cho phép/chặn và giám sát từng ứng dụng.
- **BearTime** chỉ quản lý ví phút bên trong khung giờ đó: còn phút thì dùng, hết phút thì khóa màn hình, học bài để có thêm phút. BearTime không đọc hay điều khiển Family Link, không có lịch khung giờ và không có danh sách chặn từng ứng dụng.

**Trạng thái:** đã hoàn thành lõi đếm giờ, màn hình khóa khi hết phút và màn hình cấp quyền (Phase 2). Chưa có bài học (Phase 3) và khu vực phụ huynh (Phase 4).

| Thư mục | Nội dung |
|---|---|
| [`app/`](app/README.md) | Ứng dụng Flutter + Kotlin |
| [`data-pipeline/`](data-pipeline/README.md) | Tạo gói bài học |
| [`docs/beartime/phase-0.md`](docs/beartime/phase-0.md) | Khảo sát, kiến trúc, phân vai và giấy phép |

Tải APK thử: **Actions → BearTime CI**, chọn lần chạy mới nhất, mục `beartime-debug-apk`.
