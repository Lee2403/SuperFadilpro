# LiteSplitCB v1.1 — Chia đôi màn hình + Bong bóng tốc độ + Giọng nói (iPhone 6s iOS 15.8.5 + CarBridge)

Bộ mã nguồn Theos (rootless, `iphoneos-arm64`) tối ưu siêu nhẹ cho **iPhone 6s (A9, RAM 2GB)** chạy **iOS 15.8.5**, tương thích an toàn với **CarBridge / CarPlay**.

## Tính năng chính

1. **Chia đôi màn hình siêu nhẹ**
   - Chỉ inject vào `com.apple.springboard` (`LiteSplitCB.plist`). Không inject vào `DashBoard`, `CarPlay` hay từng app.
   - Nút `⊞` ở thanh nổi cạnh phải: mở danh sách chọn app chia đôi (tự động ẩn các app đang chạy trên CarBridge).
   - Hỗ trợ xoay dọc (Trên / Dưới) & ngang (Trái / Phải), kéo thanh chia đổi tỉ lệ (`28%–72%`), chạm đúp để chuyển nhanh `50/50` → `35/65` → `65/35`.
   - Tự đóng khung phụ khi máy báo thiếu RAM (`UIApplicationDidReceiveMemoryWarningNotification`) để tránh respring trên iPhone 6s 2GB RAM.

2. **Bong bóng cảnh báo tốc độ GPS (`km/h`)**
   - Hiển thị tốc độ thời gian thực qua `CoreLocation` (`distanceFilter = 2m`, tự bỏ nhiễu `< 2 km/h` khi đứng yên).
   - **Đổi màu trực quan:** Xanh (an toàn) → Vàng (gần ngưỡng `-5 km/h`) → Đỏ + âm báo ngắn mỗi 4 giây (vượt ngưỡng).
   - **Kéo thả tự do** vị trí trên màn hình chính.
   - **Chạm 1 lần** vào bong bóng để xoay nhanh ngưỡng tốc độ: `50 → 60 → 80 → 90 → 100 → 120 km/h` (tự lưu lại).
   - **Nhấn giữ** vào bong bóng để tắt/bật âm cảnh báo.
   - Có nút `km/h` trong bảng chọn app để ẩn/hiện bong bóng (ẩn đi sẽ tự dừng GPS tiết kiệm pin).

3. **Ra lệnh giọng nói tiếng Việt (`vi-VN`, Push-to-Talk)**
   - Chạm nút `🎙` dưới nút `⊞` để nói lệnh (tự ngắt sau 5.5 giây và giải phóng ngay `AVAudioEngine` để tiết kiệm RAM/pin).
   - Dùng `AVAudioSessionCategoryOptionMixWithOthers` nên **không làm tắt nhạc/chỉ đường trên CarPlay**.
   - Các lệnh hỗ trợ:
     - `"mở youtube"`, `"mở bản đồ"`, `"mở google maps"`, `"mở spotify"`, `"mở zing"`, `"mở waze"`, `"mở vietmap"`, `"mở navitel"`, `"mở safari"`, `"mở nhạc"`, `"mở ghi chú"`, `"mở tin nhắn"`
     - `"chia đôi"` / `"đóng chia đôi"` / `"toàn màn hình"`
     - `"đổi tỉ lệ"` / `"50 50"`
     - `"giới hạn 60"` / `"tốc độ 80"` / `"cảnh báo 50"` (hỗ trợ 20–180 km/h)
     - `"tắt tiếng"` / `"bật tiếng"` / `"tắt cảnh báo"` / `"bật cảnh báo"`
     - `"ẩn tốc độ"` / `"hiện tốc độ"`

## Cách build file `.deb`

### Cách 1: Tự build trên GitHub Actions (khuyên dùng, không cần máy Mac)
1. Upload toàn bộ thư mục `LiteSplitCB` lên một repo GitHub mới.
2. Vào tab **Actions** → chọn **Build LiteSplitCB (iOS 15 Rootless)** → **Run workflow**.
3. Tải file `.deb` trong mục **Artifacts**.

### Cách 2: Build cục bộ bằng Theos
```bash
export THEOS=~/theos
make clean package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=rootless
```

> **Nếu dùng palera1n rootful:** xóa dòng `THEOS_PACKAGE_SCHEME = rootless` trong `Makefile` và đổi `Architecture: iphoneos-arm` trong `control`.

## Lưu ý quyền trên iOS 15.8.5 (SpringBoard)
- **GPS (Location):** `SpringBoard` mặc định có quyền vị trí nên bong bóng tốc độ hoạt động ngay khi bật Định vị trên máy.
- **Nhận diện giọng nói & Micro:** do `SpringBoard` là tiến trình hệ thống, nếu iOS chặn quyền `Speech` / `Microphone` ở lần đầu bấm `🎙`, bạn có thể dùng thông báo toast hiển thị trên màn hình để kiểm tra trạng thái cấp quyền (với jailbreak rootless có thể cấp quyền hoặc thử qua TCC helper).
- **CarBridge:** mọi app đang hiển thị trên màn hình xe (`!isMainDisplay`) sẽ tự động bị bỏ qua khỏi danh sách chia đôi để không xung đột scene với CarBridge.
