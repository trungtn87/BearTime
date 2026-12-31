# Yêu cầu triển khai Phase 3: học để kiếm phút

Bạn là Senior Android/Flutter Engineer. Triển khai PHASE 3 cho repo BearTime. Trả lời bằng tiếng Việt.

## Nhánh và pull request
- Tạo nhánh `phase-3-learning` từ `origin/claude/project-thread-xb55t5` (đã chứa Phase 2 và file này).
- Khi xong, mở pull request NHÁP vào `main`, ghi rõ "phụ thuộc PR #7". KHÔNG tự merge, KHÔNG đẩy commit vào `phase-2-guard`.

## Đọc trước
`docs/beartime/phase-0.md`, `app/README.md`, `app/lib`, `app/test`, `data-pipeline/README.md`, `data-pipeline/schema/unit.schema.json`, `GuardStateStore.kt`, `GuardMethodHandler.kt`. Điền vào khung có sẵn (`quiz_screen.dart`, `reward_policy.dart`, `learning_unit.dart`), không tạo lại dự án.

## Ràng buộc
- Offline 100%. Không thêm quyền INTERNET cho bản release, không AccessibilityService, không VPN.
- Kotlin là nơi duy nhất giữ ví phút. Flutter chỉ cộng qua `addRewardSeconds`.
- Giữ minSdk 29, targetSdk 35, mã gói và tên kênh. Giao diện import `package:material_ui/material_ui.dart`.
- Repo công khai: KHÔNG commit gói bài học (zip, units.json, mp3). Không chép code từ StudyOnTV (cấm phân phối lại) hay Mindful (GPL-2.0).
- Không làm Phase 4 (PIN, khu vực phụ huynh, bật/tắt Unit, import ZIP, Telegram). Không có bảng `monitored_apps`.

## Dữ liệu
- Gói `gs1.zip`..`gs5.zip` (mỗi gói có `units.json` + `audio/`) do `data-pipeline/` sinh ra. Chạy pipeline theo README của nó nếu máy chưa có.
- Đặt ở `app/assets/lessons/` (gitignore các zip, chỉ commit một file giữ chỗ) và thêm script nhỏ chép từ `data-pipeline/output/` sang. Nhúng cả 5 lớp (ôn lại từ cũ).
- App và test vẫn phải build/chạy được khi KHÔNG có zip (CI không có): hiện thông báo "Chưa có gói bài học".
- Lần mở đầu: giải nén vào thư mục của app, nạp SQLite (`sqflite`). Nạp lại được nếu lần trước dở dang; không nạp trùng.
- Bảng: `units`, `learning_items`, `study_sessions`, `wallet_ledger`, `review_state`, `app_config`.

## Chia bài
Nguồn không có Lesson và có Unit chỉ 1 từ. Một "bài" gồm 6–8 từ: chia Unit lớn, gộp Unit quá nhỏ với Unit liền kề cùng lớp. Id bài phải ổn định giữa các lần nạp. Bé chọn lớp rồi chọn bài.

## Ba dạng bài (một phiên 6–8 câu, trộn dạng)
1. Nghe và chọn: phát mp3 bằng `just_audio` (dự phòng `flutter_tts`), chọn 1 trong 4 đáp án không trùng nhau. Có nút nghe lại.
2. Ghép chữ: thẻ chữ cái xáo trộn; cụm nhiều từ thì ghép theo thẻ từ. Xử lý đúng chữ trùng, dấu nháy, gạch nối, chữ hoa.
3. Điền từ vào câu: dùng `example_en` + `blank_word`, chọn 1 trong 4. Từ thiếu dữ liệu thì chuyển sang dạng khác.

## Ôn tập
- Tự viết SM-2 từ thuật toán công khai (không dùng FSRS).
- Sổ câu sai: từ làm sai được ưu tiên ở các phiên sau, ra khỏi sổ khi đúng ngay lần đầu ở 2 phiên liên tiếp.

## Luật thưởng (hàm thuần Dart, có test)
- Đạt khi đúng ngay lần đầu ≥ 80% số câu (6 câu cần 5, 7 cần 6, 8 cần 7) → `addRewardSeconds(900)`.
- Trả lời dưới 1,2 giây (tính từ khi câu hiện và bấm được): cảnh báo, câu đó tính là sai. Chạm hai lần không được tính hai câu.
- Cùng một bài trong ngày: lần đạt 1 được 100%, lần 2 được 30%, từ lần 3 được 0.
- Trần 3600 giây mỗi ngày, tính theo `earnedTodaySeconds` do Kotlin trả về (không tự đếm riêng); chỉ cộng phần còn lại dưới trần.
- "Ngày" đổi lúc 05:00, khớp với ví.
- Mỗi phiên chỉ cộng một lần: ghi `wallet_ledger` theo id phiên duy nhất, không cộng lại khi mở lại màn hình, bấm lại, hoặc app bị tắt giữa chừng. Cộng lỗi thì báo cho bé, không ghi là đã cộng.
- Thoát giữa phiên thì không thưởng.

## Màn hình
- Route `/quiz` (nút "Học ngay" trên màn hình khóa đã mở route này) và một nút vào học ở màn hình chính.
- Cuối phiên: số câu đúng, số phút được cộng, lý do nếu được 0 hoặc ít hơn 15 phút.
- Chữ to, nút to, hợp trẻ tiểu học. Không tràn trên màn hình nhỏ.

## Kiểm tra
- Unit test: chia bài, luật thưởng (ngưỡng, 1,2 giây, lặp bài, trần, mốc 05:00, không cộng trùng), SM-2, sổ câu sai, nạp dữ liệu (dùng dữ liệu giả, `sqflite_common_ffi`). Widget test cho ba dạng bài và luồng cộng phút.
- Chạy trong `app/`: `flutter analyze`, `flutter test`, `flutter build apk --debug`; trong `app/android`: `./gradlew :app:testDebugUnitTest`.
- Build một APK có đủ zip trên máy này và ghi đường dẫn, kích thước vào PR.
- Cập nhật README và docs.

## Nghiệm thu trên máy thật
1. Hết phút → "Học ngay" → làm bài đạt ≥ 80% → ví +15 phút, lớp khóa tự ẩn, dùng lại được app.
2. Bấm bừa hoặc đạt < 80% → không cộng.
3. Bật chế độ máy bay: học và nghe âm thanh vẫn chạy.
4. Làm lại cùng bài: +4,5 phút, lần sau 0.

## Báo cáo
Đã làm gì, kết quả từng lệnh, chỗ nào tự quyết khác yêu cầu, mục nào chưa thử trên máy thật. Không ghi "đã đạt" cho mục chưa chạy. Sau đó dừng.
