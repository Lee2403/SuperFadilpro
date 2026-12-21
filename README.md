# SuperFadilpro v1.2 — Chia đôi màn hình + Bong bóng tốc độ + Giọng nói trên CarPlay (iOS 15.8.5 + CarBridge)

Bản nâng cấp **`SuperFadilpro v1.2.0`** chạy trực tiếp trên **màn hình CarPlay của xe** (`com.apple.CarPlayApp`) và tự chuyển về màn hình iPhone khi rút cáp CarPlay.

## Điểm mới ở v1.2
- **Hiển thị trực tiếp trên CarPlay:** tự gắn bong bóng tốc độ (`km/h`), thanh nút **`⊞` / `🎙`**, thông báo toast và bảng chọn app lên `UIWindowScene` của màn hình xe.
- **Tăng tương phản biển giới hạn tốc độ:** chữ **đen đậm trên nền trắng viền đỏ dày**, kích thước lớn hơn (`30×30` trên CarPlay) để nhìn rõ dưới nắng.
- **Bổ sung lệnh giọng nói cho app Việt Nam:** hỗ trợ thêm **`"mở ai map"`**, **`"mở gofa"`**, **`"mở soundcloud"`** bên cạnh `google maps`, `bản đồ`, `youtube`, `spotify`, `zing`, `waze`, `vietmap`, `navitel`, `safari`, `nhạc`.
- **Tương thích CarBridge:** theo dõi `FBSceneManager` chỉ đọc, không chiếm quyền scene CarPlay.
- **Tối ưu iPhone 6s (2GB RAM):** không blur nặng, micro push-to-talk tự ngắt sau 5.5s, tự đóng khung phụ khi thiếu RAM.

## Cập nhật lên GitHub Actions
Đè các file trong gói zip này lên repo `Lee2403/SuperFadilpro` (tab `<> Code → uploading an existing file → Commit changes`). Workflow `.github/workflows/Build.yml` sẽ tự build bản `com.lee2403.superfadilpro_1.2.0_iphoneos-arm64.deb` trong ~50 giây!
