# BearTime: báo cáo Phase 0 và kiến trúc khung

Khảo sát ngày 31/12/2026, trên commit mới nhất của từng repo:
StudyOnTV `a5f1582`, vuong-quoc-hoc-vui `ff32806`, Mindful `b6eb68d`.

## Chốt stack

**Flutter + Kotlin**, `minSdk 29`, `targetSdk 35`, mã gói `com.trungtn87.beartime`.
Kotlin giữ ví phút và khóa máy; Flutter lo giao diện, bài học và lịch sử.
Mindful cũng dùng Flutter + Kotlin nên cách chia lớp tham khảo được trực tiếp.

## Kết quả khảo sát

### StudyOnTV

Bản mobile là **Kotlin native + WebView**, không phải Flutter; TV và mobile chung một mã nguồn, tách bằng flavor.
Đường dẫn dưới đây tính từ `app/native/app/src/main/java/com/studyontv/tv/`.

| Cần tham khảo | File |
|---|---|
| Ôn tập ngắt quãng | `StoreSpacedRepetition.kt` |
| Sổ câu sai | `StoreWrongAndExtra.kt` |
| Luồng hết giờ, làm bài, cộng phút | `GateMonitorLoop.kt`, `LearningEngine.kt` |
| Mật khẩu phụ huynh | `AdminAuth.kt` |
| Báo cáo webhook | `DailyReportWebhook.kt` |

**Repo này chỉ có SM-2, không có FSRS.** Khung chọn SM-2.

### vuong-quoc-hoc-vui

Từ vựng ở `src/english/data/g1.ts` đến `g5.ts`, tên Unit ở `src/english/units.ts`.
Mỗi dòng có dạng `từ|nghĩa|emoji|nhãn|thêm…`.

| Lớp | 1 | 2 | 3 | 4 | 5 | Tổng |
|---|---|---|---|---|---|---|
| Unit | 16 | 16 | 20 | 20 | 20 | 92 |
| Từ | 166 | 181 | 220 | 237 | 254 | 1.058 |

**Dữ liệu thiếu so với schema trong kế hoạch:** không chia theo Lesson, không có phiên âm, hầu như không có câu mẫu
gắn với từng từ. Trong `unit.schema.json`, các trường này để tùy chọn. Hệ quả:

- Bài "Điền từ vào câu" cần soạn hoặc sinh thêm câu mẫu ở Phase 1.
- Luật thưởng 100% / 30% / 0 đang tính theo Lesson. Cần chia Unit thành các nhóm từ nhỏ, hoặc tính theo Unit.

### Mindful

Đường dẫn tính từ `android/app/src/main/java/com/mindful/android/`.

| Cần tham khảo | File |
|---|---|
| Phát hiện ứng dụng đang mở (`queryEvents`) | `services/tracking/LaunchTrackingManager.kt` |
| Dịch vụ nền | `services/tracking/MindfulTrackerService.kt` |
| Màn hình phủ | `services/tracking/OverlayManager.kt`, `OverlayBuilder.kt` |
| Kiểm tra và xin quyền | `helpers/device/PermissionsHelper.kt` |
| Khởi động lại máy, khóa/mở màn hình | `receivers/DeviceBootReceiver.kt`, `DeviceLockUnlockReceiver.kt` |

Mindful vẫn chạy được khi không bật Accessibility: `LaunchTrackingManager` chuyển sang hỏi `queryEvents` mỗi 750 ms.
Đây là nhánh BearTime đi theo.

## Giấy phép

Repo BearTime đang **công khai**, nên đưa code lên đây cũng là phân phối lại.

| Repo | Giấy phép | Cách dùng trong BearTime |
|---|---|---|
| StudyOnTV | Chỉ dùng cá nhân, cấm phân phối lại bản phái sinh | Không chép code; tự viết SM-2 từ thuật toán công khai |
| Mindful | GPL-2.0 | Tự viết; nếu chép code thì BearTime phải theo GPL-2.0 |
| vuong-quoc-hoc-vui | Không có file giấy phép | Không commit dữ liệu trích ra; nên xin phép tác giả |

Code khung hiện tại không chép từ repo nào trong ba repo trên.

## Cấu trúc

```text
app/
├── lib/
│   ├── main.dart, app.dart          khởi động, giao diện chung, điều hướng
│   ├── core/guard/                  cổng nói chuyện với Kotlin
│   ├── core/content/                Unit và từ vựng
│   ├── core/policy/                 ngưỡng thưởng, chống lách luật
│   ├── core/database/               (Phase 3) SQLite
│   └── features/
│       ├── home/                    đồng hồ phút của bé
│       ├── onboarding/              (Phase 2) cấp quyền
│       ├── quiz/                    (Phase 3) ba dạng bài
│       └── parent/                  (Phase 4) khu vực phụ huynh
└── android/app/src/main/kotlin/com/trungtn87/beartime/guard/
    ├── GuardStateStore.kt           ví phút, nơi lưu duy nhất
    ├── GuardMethodHandler.kt        cầu nối với Flutter
    ├── TimeGuardService.kt          (Phase 2) đếm giờ
    ├── OverlayLockManager.kt        (Phase 2) màn hình khóa
    └── BootAndScreenReceiver.kt     (Phase 2) tự bật lại
data-pipeline/                       (Phase 1) tạo gói gsX.zip
```

Quyền hệ thống, service và receiver được khai báo trong manifest ở Phase 2, cùng lúc với phần code dùng chúng.

### Kênh Flutter và Kotlin

| Kênh | Hiện có | Phase 2 trở đi |
|---|---|---|
| `vn.kidguard/state` | Gửi trạng thái ví khi Flutter bắt đầu nghe | Gửi mỗi lần trừ hoặc cộng giờ |
| `vn.kidguard/control` | Chưa có lệnh | `addRewardSeconds`, `setForceLocked`, `syncConfig`, `getInstalledApps`, quyền |

Flutter không tự tính số phút; nó chỉ hiển thị số Kotlin gửi lên.

## Cần thử trên máy thật ở Phase 2

- `elapsedRealtime` về 0 khi khởi động lại, nên phải lưu ví thường xuyên và đặt lại mốc sau khi bật máy.
- Mốc reset 05:00 dựa vào đồng hồ hệ thống; bé đổi giờ máy có thể nhận ví mới nếu không chặn.
- Bé vẫn có thể thu hồi quyền, buộc dừng hoặc gỡ ứng dụng trong Cài đặt. Kế hoạch chưa có cách chặn việc này.
- Android 15 có thể chặn cấp quyền "Hiển thị trên ứng dụng khác" và "Truy cập dữ liệu sử dụng" cho APK cài ngoài
  cho đến khi phụ huynh chọn "Cho phép cài đặt bị hạn chế". Màn hình cấp quyền cần hướng dẫn bước này.
