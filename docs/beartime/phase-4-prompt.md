# Yêu cầu triển khai Phase 4: khu vực phụ huynh, nhập gói bài, báo cáo Telegram

Bạn là Senior Android/Flutter Engineer. Triển khai PHASE 4 cho repo BearTime. Trả lời bằng tiếng Việt.

## Nhánh và pull request
- Tạo nhánh `phase-4-parent` từ `origin/claude/project-thread-7jbn0l` (bằng `main` đã có Phase 0-3, cộng file này).
- Làm theo thứ tự mục 1 đến 6, mỗi mục ít nhất một commit, viết test trước khi viết code.
- Xong thì mở pull request NHÁP vào `main`. KHÔNG tự merge.

## Đọc trước
`docs/beartime/phase-0.md`, `docs/beartime/phase-3-prompt.md`, `app/README.md`, `app/lib/app.dart`, `guard_bridge.dart`, `learning_repository.dart`, `lesson_package_importer.dart`, `lesson_planner.dart`, `parent_screen.dart` và toàn bộ thư mục Kotlin `guard/`. Điền vào khung có sẵn, không tạo lại dự án.

## Phạm vi
Google Family Link lo khung giờ và việc cho phép/chặn từng ứng dụng. BearTime chỉ quản ví phút.
- KHÔNG làm: màn hình chọn app giám sát, `getInstalledApps`, `syncConfig`, `monitoredPackages`, lịch theo khung giờ. Phần này của bản kế hoạch gốc đã bị bỏ.
- KHÔNG làm: AccessibilityService, VPN, Device Admin, máy chủ riêng, tài khoản đăng nhập.

## Ràng buộc chung
- Đếm giờ, khóa máy, học bài, phát âm thanh vẫn chạy 100% khi không có mạng. Mạng chỉ dùng cho hai việc phụ huynh chủ động bật: tải gói bài từ URL và gửi Telegram. Lỗi mạng không được làm chậm hay hỏng hai luồng học và cộng phút.
- Kotlin là nơi duy nhất giữ ví phút. Flutter chỉ gọi qua `GuardBridge`.
- Giữ minSdk 29, targetSdk 35, mã gói, tên kênh hiện có, `package:material_ui/material_ui.dart`. Kênh mới đặt tên `vn.kidguard/parent`.
- Repo công khai: KHÔNG commit gói bài học, bot token, chat id, PIN. Test chỉ dùng giá trị giả. Không chép code từ StudyOnTV hay Mindful.
- Dùng chung một `LearningRepository` cấp app qua `_getOrCreateRepository`. Không mở cơ sở dữ liệu lần thứ hai.
- Không đổi lược đồ SQLite (không cần cho các mục dưới).

## 1. Mã PIN
Lưu và kiểm tra ở Kotlin, trong `parent/ParentPinStore.kt` (SharedPreferences `parent_pin`) và `parent/PinLockoutPolicy.kt` (thuần Kotlin, test trên JVM).
- PIN 4-6 chữ số. Lưu SHA-256(salt + PIN), salt ngẫu nhiên 16 byte từ `SecureRandom`, so sánh bằng `MessageDigest.isEqual`. Không ghi PIN ra log.
- Sai 5 lần liên tiếp thì khóa nhập 120 giây, sau đó đếm lại từ 0. Đúng thì về 0.
- Số lần sai và trạng thái khóa phải còn sau khi tắt app. Đếm 120 giây bằng `elapsedRealtime`, KHÔNG dùng giờ máy, vì bé có thể chỉnh đồng hồ. Khởi động lại máy khi đang khóa thì tính lại đủ 120 giây (nhận biết bằng `Settings.Global.BOOT_COUNT`).
- Lệnh trên kênh: `getPinStatus` → `{isSet, lockedRemainingMs, attemptsLeft}`; `setPin` chỉ chạy khi chưa có PIN; `verifyPin`; `changePin(oldPin, newPin)`, sai PIN cũ cũng tính vào 5 lần.
- Chốt chặn nằm trong chính `ParentScreen`, nên vào `/parent` bằng đường nào (nút, `openRoute`, route khởi động) cũng phải qua PIN.
- Chưa có PIN: màn hình tạo PIN, nhập hai lần. Màn hình chính nhắc "Phụ huynh chưa đặt mã PIN" cho tới khi đặt.
- Rời `ParentScreen` hoặc app xuống nền thì khóa lại ngay. Ngoại lệ duy nhất: đang mở trình chọn file (mục 4).
- Ghi vào README: quên PIN thì phải xóa dữ liệu app, mất lịch sử học.

## 2. Bảng điều khiển nhanh
- `+10 phút`, `-10 phút`: thêm lệnh `adjustRemainingSeconds(delta)` ở `GuardStateStore`, validator, handler và `GuardBridge`. KHÔNG dùng lại `addRewardSeconds`: điều chỉnh của phụ huynh không được làm thay đổi `earnedTodaySeconds`, nếu không sẽ ăn vào trần 60 phút bé tự kiếm.
- Kotlin nhận delta khác 0, trong khoảng -3600 đến 3600; ví kẹp trong 0 đến 86400; reset 05:00 áp dụng trước khi cộng trừ; về 0 thì xóa phần lẻ mili giây. Trả về trạng thái mới kèm `appliedSeconds` là số giây thực sự thay đổi.
- Ghi `wallet_ledger` với `session_id = parent_<thời điểm>_<ngẫu nhiên>`, `lesson_id = parent_adjust`, `status = parent`, `seconds = appliedSeconds`. Ghi lỗi thì vẫn giữ kết quả của ví, không cộng lại.
- Chạm liên tiếp nhanh: mỗi lần chạm tính đúng một lần.
- `Khóa máy ngay` / `Mở khóa`: dùng `setForceLocked` có sẵn. Hiện rõ trạng thái đang khóa.
- Hiện số phút còn lại, đã kiếm, đã dùng hôm nay theo stream.

## 3. Bật/tắt Unit
- Danh sách theo lớp, mỗi Unit một công tắc, mỗi lớp có "Bật tất cả" / "Tắt tất cả". Mặc định bật hết; Unit mới nhập cũng bật.
- Lưu danh sách id bị TẮT trong `app_config`, khóa `disabled_unit_ids` (JSON). Không thêm cột vào `units`: bảng đó bị ghi đè khi nạp lại gói.
- Lọc Unit trước khi đưa vào `LessonPlanner`. Từ thuộc Unit tắt không xuất hiện trong bài, sổ câu sai, số từ đến hạn. Vẫn được dùng làm đáp án nhiễu. Giữ nguyên `review_state` để bật lại là tiếp tục.
- Bài nào cũng phải có 6-8 từ khác nhau, nếu không bé sẽ làm bài 1-2 câu mà vẫn được 15 phút:
  - Lớp còn 1-5 từ đang bật: không cho lưu, báo "Cần ít nhất 6 từ". Repository cũng ẩn lớp có dưới 6 từ.
  - Tổng 9, 10, 11 hoặc 17 từ: cho bài cuối mượn từ của bài trước để đủ 6 (hiện planner chia thành bài 4-5 từ).
  - Id bài của các trường hợp đang chia được 6-8 phải giữ nguyên như hiện tại.
- Tắt hết mọi lớp thì hỏi xác nhận. Khi đó màn học hiện "Phụ huynh chưa bật Unit nào", không hiện "Chưa có gói bài học".

## 4. Nhập gói bài `.zip`
Từ bộ nhớ máy (ưu tiên `file_selector`; không build được thì tự gọi `ACTION_OPEN_DOCUMENT` bằng Kotlin) và từ URL.

**Kiểm tra trước khi ghi bất cứ thứ gì**
- `units.json` đúng `data-pipeline/schema/unit.schema.json`; id Unit và id từ không trùng nhau; id từ bắt đầu bằng id Unit của nó; mọi Unit trong gói cùng một lớp; mỗi từ có file mp3 trong gói; `audio_file` chỉ là tên file, không có đường dẫn.
- Giới hạn: file zip 100 MB, tổng sau giải nén 200 MB (cộng kích thước khai báo và cả số byte thực khi giải nén), 5000 mục. Bỏ qua mục có đường dẫn thoát ra ngoài.
- Gói lỗi: báo lỗi dễ hiểu, dữ liệu cũ còn nguyên. File zip chứa các zip con (`beartime-lessons-gs1-5.zip`) thì báo "Hãy chọn từng gói gs1.zip đến gs5.zip".

**Cách nhập**
- Xem trước "Lớp 3: thêm 2 Unit, cập nhật 1 Unit, 24 từ" rồi phụ huynh mới bấm Nhập.
- Nhập theo từng Unit: Unit trùng id thì thay trọn nội dung, Unit khác giữ nguyên. Gói chỉ có 1 Unit mới không được làm mất các Unit còn lại của lớp.
- Giải nén vào thư mục mới `lessons/imported/<dấu vân tay>/`, xong mới ghi SQLite trong một transaction. Hỏng giữa chừng thì xóa thư mục dở. Dọn thư mục nhập cũ khi không còn từ nào trỏ tới.
- Unit nhập tay có `package_id = import_<dấu vân tay>`. `LessonPackageImporter` nạp gói nhúng sẵn phải BỎ QUA những Unit này, nếu không lần mở app sau sẽ ghi đè hoặc xóa chúng. Khi gói nhúng bị thay hết bằng gói nhập tay, app cũng không được nạp lại gói nhúng ở mỗi lần mở.
- Chạy giải nén ngoài luồng giao diện, có tiến độ, chặn bấm Nhập hai lần. Xong thì nạp lại danh mục của repository, không cần khởi động lại app.
- Màn hình bị đóng khi đang nhập (ví dụ bấm "Học ngay" trên lớp phủ): việc nhập vẫn chạy xong hoặc hủy sạch, không lỗi `setState` sau `dispose`.

**Từ URL**
- Chỉ `https`, kể cả khi bị chuyển hướng. Tải xuống file tạm, giới hạn 100 MB theo số byte thực nhận, có nút hủy, hết giờ chờ sau 30 giây không nhận được byte nào. Nội dung không phải zip thì báo "Liên kết này không tải thẳng ra file zip".

**Trình chọn file khi máy đang khóa**
- App Files của hệ thống không nằm trong danh sách miễn trừ, nên khi ví bằng 0 lớp phủ sẽ che mất nó. KHÔNG miễn trừ app này vĩnh viễn, vì bé có thể mở video từ đó.
- Thêm lệnh Kotlin `beginFilePick` / `endFilePick`: miễn trừ tạm đúng gói xử lý `ACTION_OPEN_DOCUMENT` (khai báo trong `<queries>`), chỉ gọi được từ khu vực phụ huynh đã mở khóa, chỉ giữ trong bộ nhớ, tự hết hạn sau 3 phút theo `elapsedRealtime`. Hết hạn thì khu vực phụ huynh cũng khóa lại.

## 5. Báo cáo Telegram
Gửi từ Kotlin bằng WorkManager (ràng buộc có mạng), vì app Flutter thường đã đóng lúc có mạng trở lại hoặc lúc cuối ngày. Dùng `HttpURLConnection`, không thêm thư viện HTTP.

**Cài đặt (sau PIN)**
- Ô nhập bot token (che ký tự, lưu xong chỉ hiện 4 ký tự cuối) và chat id. Nút "Tìm chat id": gọi `getUpdates` sau khi phụ huynh đã nhắn cho bot từ điện thoại của mình, hiện tên người nhắn để chọn. Nút "Gửi thử", nút "Xóa cấu hình".
- Hai công tắc: "Sau mỗi phiên học" và "Tóm tắt cuối ngày (21:00)". Mặc định bật sau khi gửi thử thành công.
- Ghi hướng dẫn tạo bot bằng BotFather vào README.

**Nội dung** (tiếng Việt, văn bản thuần, không dùng `parse_mode`)
- Sau phiên: tên bài, số câu đúng/tổng, số câu bấm quá nhanh, các từ sai, phút được cộng hoặc lý do không được, số phút còn lại.
- Cuối ngày: số phiên, số phiên đạt, phút đã kiếm, phút đã dùng, các từ sai nhiều nhất (tối đa 10). Ngày không học vẫn gửi.
- Không quá 4096 ký tự. Không gửi tên bé hay danh sách app.

**Dữ liệu**
- Khi một phiên được chốt xong, Dart gọi `recordSession` với `sessionId` và số liệu. Kotlin cộng dồn theo ngày logic (đổi lúc 05:00) và bỏ qua `sessionId` đã nhận. Lỗi cộng phút còn thử lại được thì chưa gửi, đợi kết quả cuối.
- Gọi không chờ: kênh lỗi thì nuốt lỗi, kết quả học và số phút thưởng không đổi.
- Phút kiếm và phút dùng lấy từ `GuardStateStore`. Ví bị xóa lúc 05:00, nên khi reset phải giữ lại số liệu của ngày vừa qua, để bản tóm tắt bị gửi trễ vẫn đúng số của ngày đó.

**Hàng đợi**
- Lưu bền trong máy, tối đa 50 tin (đầy thì bỏ tin cũ nhất), gửi lần lượt theo thứ tự, mỗi tin có khóa chống trùng (`session_<id>`, `daily_<ngày>`).
- Mất mạng, lỗi 5xx: thử lại với thời gian chờ tăng dần. Lỗi 429: chờ đúng `retry_after`. Lỗi 400, 401, 403, 404: dừng, giữ tin, hiện lỗi trong khu vực phụ huynh; gửi tiếp khi cấu hình được sửa.
- Tóm tắt cuối ngày: lịch còn sau khi khởi động lại máy, tính lại khi đổi giờ hay múi giờ, mỗi ngày đúng một tin.
- URL của Telegram chứa token. KHÔNG đưa URL hay nguyên văn exception vào log, thông báo lỗi, hoặc trả về Dart. Có test cho điều này.

## 6. Manifest và tài liệu
- Chuyển quyền `INTERNET` vào manifest chính và bỏ đoạn gỡ quyền trong `src/release/AndroidManifest.xml`. Không cho phép HTTP không mã hóa.
- Đặt `android:allowBackup="false"`, để PIN và token không bị sao lưu ra ngoài.
- Sửa các câu "offline 100%", "gỡ quyền INTERNET", "chưa có Phase 4" trong README gốc, `app/README.md` và `docs/`.

## Kiểm tra
- Unit test cho từng luật ở trên, đặc biệt: khóa PIN qua lần tắt app, chỉnh giờ và khởi động lại; `-10 phút` khi ví còn ít hơn 10 phút; `earnedTodaySeconds` không đổi; lọc Unit với 5, 6, 9, 10, 11, 17 từ; gói zip hỏng không làm mất dữ liệu; mở lại app sau khi nhập tay không bị gói nhúng ghi đè; hàng đợi Telegram với từng loại lỗi; tóm tắt gửi trễ sau 05:00.
- Widget test: tạo PIN, sai 5 lần, khóa lại khi xuống nền, từng nút điều khiển. Không tràn trên màn hình nhỏ 320x568.
- Test không được gọi mạng thật.
- Chạy trong `app/`: `flutter analyze`, `flutter test`, `flutter build apk --debug`, `flutter build apk --release`; trong `app/android`: `./gradlew :app:testDebugUnitTest`.
- Build APK debug có đủ 5 zip trên máy này, ghi đường dẫn và kích thước vào PR.

## Nghiệm thu trên máy thật (ghi vào PR, để trống ô chưa thử)
1. Đặt PIN, nhập sai 5 lần, chỉnh đồng hồ máy tới 10 phút: vẫn bị khóa nhập.
2. `+10`, `-10`, `Khóa máy ngay`, `Mở khóa` có tác dụng ngay khi bé đang mở YouTube.
3. Ví bằng 0, nhập một `gsX.zip` từ bộ nhớ máy trong dưới 1 phút, bài mới hiện ra; đóng mở app vẫn còn.
4. Tắt một Unit: bài của Unit đó biến mất khỏi màn học.
5. Bật chế độ máy bay, học một bài, đóng app, bật mạng lại: tin Telegram tự tới.
6. Có tin tóm tắt lúc khoảng 21:00 (Android có thể trễ vài phút).

## Báo cáo
Đã làm gì, kết quả từng lệnh, chỗ nào tự quyết khác yêu cầu, mục nào chưa thử trên máy thật. Không ghi "đã đạt" cho mục chưa chạy. Sau đó dừng.
