# BearTime: báo cáo Phase 0 và kiến trúc khung

Khảo sát ngày 31/12/2026, trên commit mới nhất của từng repo:
StudyOnTV `a5f1582`, vuong-quoc-hoc-vui `ff32806`, Mindful `b6eb68d`.

## Chốt stack

**Flutter + Kotlin**, `minSdk 29`, `targetSdk 35`, mã gói `com.trungtn87.beartime`.
Kotlin giữ ví phút và khóa máy; Flutter lo giao diện, bài học và lịch sử.
Mindful cũng dùng Flutter + Kotlin nên cách chia lớp tham khảo được trực tiếp.

## Phân vai với Google Family Link

- **Google Family Link** lo khung giờ được dùng máy, giờ đi ngủ, cho phép/chặn và giám sát từng ứng dụng.
- **BearTime** chỉ kiểm soát số phút được dùng bên trong khung giờ đó: còn phút thì dùng, hết phút thì khóa, học bài để có thêm phút.
- BearTime không làm lịch khung giờ, không làm danh sách chọn/chặn từng ứng dụng (`monitoredPackages` và `getInstalledApps` bị loại khỏi thiết kế) và không đọc hay điều khiển Family Link. Mọi ứng dụng ngoài danh sách miễn trừ hệ thống (BearTime, launcher mặc định, ứng dụng gọi điện/màn hình cuộc gọi mặc định, Cài đặt, SystemUI, trình cấp quyền, Family Link nếu cài trên máy) đều được tính giờ.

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
├── assets/lessons/                  chỗ đặt gs1.zip..gs5.zip (gitignore zip, chỉ giữ .gitkeep)
├── tool/sync_lessons.py             script chép 5 gói zip từ data-pipeline/output/ sang assets
├── lib/
│   ├── main.dart, app.dart          khởi động, giao diện chung, điều hướng
│   ├── core/audio/                  phát mp3 cục bộ (`just_audio`) + dự phòng TTS offline
│   ├── core/guard/                  cổng nói chuyện với Kotlin (`vn.kidguard/control`, `vn.kidguard/state`)
│   ├── core/parent/                 cổng khu vực phụ huynh (`vn.kidguard/parent`)
│   ├── core/content/                Unit, kiểm tra/tải/giải nén zip và chia bài 6–8 từ ổn định
│   ├── core/database/               SQLite 6 bảng (`units`, `learning_items`, `study_sessions`, `wallet_ledger`, `review_state`, `app_config`)
│   ├── core/learning/               SM-2, sổ câu sai, sinh 3 dạng câu hỏi và đối soát thưởng
│   ├── core/policy/                 ngưỡng thưởng ≥ 80%, 1,2 giây, lặp bài 100%/30%/0%, trần 3600s, mốc 05:00
│   └── features/
│       ├── home/                    đồng hồ phút của bé, nhắc chưa đặt PIN và nút Học ngay
│       ├── onboarding/              (Phase 2) cấp quyền
│       ├── quiz/                    (Phase 3) chọn lớp/bài, 3 dạng bài, sổ câu sai và tổng kết thưởng
│       └── parent/                  (Phase 4) PIN, bảng điều khiển nhanh, bật/tắt Unit, nhập `.zip`, Telegram
└── android/app/src/main/kotlin/com/trungtn87/beartime/
    ├── audio/OfflineTtsHandler.kt   dự phòng đọc tiếng Anh offline qua `android.speech.tts.TextToSpeech`
    ├── parent/                      PIN (`ParentPinStore`, `PinLockoutPolicy`), miễn trừ chọn file tạm (`TemporaryFilePickExemption`), `ParentMethodHandler`
    ├── telegram/                    hàng đợi bền, định dạng tiếng Việt, `HttpURLConnection` và WorkManager gửi báo cáo Telegram
    └── guard/
        ├── GuardClockPolicy.kt      luật reset 05:00, chống vặn giờ, trừ giờ giữ phần lẻ ms
        ├── ExemptPackagesPolicy.kt  quy tắc miễn trừ & nhận diện màn hình khóa Family Link
        ├── GuardDecisionEngine.kt   quyết định trừ giờ / hiện màn hình khóa
        ├── ForegroundAppTracker.kt  xác định ứng dụng đang mở từ UsageEvents (lần đầu nhìn lại 24 giờ)
        ├── GuardMethodValidator.kt  kiểm tra dữ liệu đầu vào kênh điều khiển
        ├── GuardStateStore.kt       ví phút nguyên tử, singleton dùng chung
        ├── GuardMethodHandler.kt    cầu nối với Flutter
        ├── GuardPermissionsHelper.kt kiểm tra và mở trang cài đặt 4 quyền
        ├── ExemptPackagesResolver.kt lấy launcher mặc định, gọi điện mặc định/hệ thống từ API công khai
        ├── TimeGuardService.kt      foreground service specialUse đếm giờ mỗi 1,5 giây
        ├── OverlayLockManager.kt    màn hình khóa toàn màn hình
        └── BootAndScreenReceiver.kt tự bật lại sau khởi động máy
data-pipeline/                       (Phase 1) tạo gói gsX.zip
```

Quyền hệ thống, service kiểu `specialUse` và receiver khởi động máy đã được khai báo trong manifest ở Phase 2 (`SCREEN_ON`/`SCREEN_OFF`/`USER_PRESENT` đăng ký động trong `TimeGuardService`).

### Kênh Flutter và Kotlin

| Kênh | Trạng thái hiện tại (Phase 2–4) |
|---|---|
| `vn.kidguard/state` | Phát trạng thái ví ngay khi nghe và mỗi khi ví hoặc trạng thái khóa thay đổi |
| `vn.kidguard/control` | `addRewardSeconds`, `adjustRemainingSeconds`, `setForceLocked`, `setDebugRemainingSeconds` (chỉ bản debug), `getPermissionsStatus`, `openPermissionSettings`, `startGuardService`, `getState` và chiều Kotlin→Flutter `openRoute` |
| `vn.kidguard/tts` | (Phase 3) `speak`, `stop` dự phòng đọc tiếng Anh offline qua `android.speech.tts.TextToSpeech` khi thiếu mp3 hoặc lỗi `just_audio` |
| `vn.kidguard/parent` | (Phase 4) `getPinStatus`, `setPin`, `verifyPin`, `changePin`, `lockParentSession`, `beginFilePick`, `endFilePick`, `isFilePickActive`, `pickZipFile`, `getTelegramConfig`, `saveTelegramConfig`, `clearTelegramConfig`, `findTelegramChatIds`, `sendTelegramTest`, `recordSession` |

Flutter không tự tính số phút; nó chỉ hiển thị số Kotlin gửi lên.

## Cần thử trên máy thật ở Phase 2

- `elapsedRealtime` về 0 khi khởi động lại, nên phải lưu ví thường xuyên và đặt lại mốc sau khi bật máy.
- Mốc reset 05:00 dựa vào đồng hồ hệ thống; bé đổi giờ máy có thể nhận ví mới nếu không chặn.
- Bé vẫn có thể thu hồi quyền, buộc dừng hoặc gỡ ứng dụng trong Cài đặt. Kế hoạch chưa có cách chặn việc này.
- Android 15 có thể chặn cấp quyền "Hiển thị trên ứng dụng khác" và "Truy cập dữ liệu sử dụng" cho APK cài ngoài
  cho đến khi phụ huynh chọn "Cho phép cài đặt bị hạn chế". Màn hình cấp quyền cần hướng dẫn bước này.
