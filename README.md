# CarPlayVN (Dopamine Rootless · iOS 15.0+)

Tweak jailbreak mã nguồn mở cho **iPhone chạy Dopamine Rootless (đặc biệt tối ưu cho iOS 15.8.4)**, cho phép mở mọi ứng dụng lên màn hình Apple CarPlay, chia đôi màn hình kéo giãn được, bong bóng tốc độ GPS, trộn âm dẫn đường, lời chào tiếng Việt và mã QR thanh toán.

> Xây dựng dựa trên nền tảng App Bridge của [CarPlayEnable](https://github.com/EthanArbuckle/carplay-cast) (Ethan Arbuckle) và [CarScreen+](https://github.com/prada097-netizen/CarScreenPlus) theo giấy phép **Apache 2.0**.

---

## Cấu trúc thư mục

```text
CarPlayVN/
├── Makefile                  # Cấu hình build Theos rootless (arm64 + arm64e)
├── control                   # Metadata gói .deb (iphoneos-arm64)
├── CarPlayVN.plist           # Bộ lọc inject (CarPlayApp, SpringBoard, UIKit)
├── layout/DEBIAN/postinst    # Tạo thư mục tài nguyên /var/mobile/Documents/CarPlayVN
├── tools/fix_arm64e.py       # Vá cờ CPU_SUBTYPE_PTRAUTH_ABI cho arm64e khi build trên Linux
├── src/
│   ├── common.h              # Hằng số, notification, macro & khai báo chung
│   ├── Fixups.c              # Ký isa pointer cho CFString & global block trên arm64e
│   ├── Utilities.m           # Log chẩn đoán & safe hooking helper
│   ├── Preferences.m         # Đọc/ghi cấu hình plist
│   ├── AudioAndGreeting.m    # Hook AVAudioSession MixWithOthers & lời chào TTS/audio
│   ├── SpeedBubble.m         # Bong bóng tốc độ GPS kéo thả + cảnh báo quá tốc độ
│   ├── QROverlay.m           # Lớp phủ mã QR thanh toán (ảnh riêng hoặc CIQRCodeGenerator)
│   ├── CarplayWindow.m       # Cửa sổ hosting 1 app / 2 app chia đôi màn hình kéo giãn
│   ├── CarPlayHooks.m        # Mở khóa app, lưới 5 cột, hình nền, nhấn giữ chia đôi
│   ├── SpringBoardHooks.m    # Giữ app chạy khi khóa máy, IPC, sự kiện cắm/rút CarPlay
│   ├── AppHooks.m            # Ép xoay ngang, bỏ safe area tai thỏ, cài audio mix hook
│   └── Tweak.m               # Entry point constructor phân luồng tiến trình
├── prefs/
│   ├── Makefile              # Build CarPlayVNPrefs.bundle (PreferenceBundle)
│   ├── entry.plist           # Khai báo mục Cài đặt cho PreferenceLoader
│   ├── Resources/Info.plist
│   └── Prefs.m               # Giao diện Cài đặt tiếng Việt (runtime-registered classes)
├── scripts/
│   └── build_repo.sh         # Đóng gói kho nguồn APT tĩnh cho Sileo
├── packages/                 # Chứa file .deb sau khi build
└── repo/                     # Kho nguồn Sileo sẵn sàng đăng lên GitHub / Cloudflare Pages
```

---

## Tính năng nổi bật

- **Mở mọi ứng dụng lên CarPlay** (Grab Driver, Xanh SM, be, YouTube, TikTok, VTVgo, Zalo, Navitel…).
- **Chia đôi màn hình kéo giãn 2 khung:** kéo thanh giữa để đổi tỷ lệ (`35%–65%`), chạm đúp thanh giữa để hoán đổi 2 bên, nhấn giữ icon trên CarPlay `1.2s` để mở nhanh chế độ chia đôi.
- **Chạy khi khóa màn hình iPhone** (hook `SBSuspendedUnderLockManager`, `FBScene`, `BKSDisplayServicesSetScreenBlanked`).
- **Bong bóng tốc độ GPS** (kéo thả tự do, lưu vị trí, chạm để đổi giới hạn `50 / 60 / 80 / 100 / 120 / Tắt`, báo đỏ và kêu cảnh báo khi vượt tốc độ).
- **Trộn âm thanh dẫn đường** (hook `AVAudioSession` thêm `MixWithOthers | DuckOthers` cho Navitel, Vietmap, Google Maps, Waze).
- **Lời chào tiếng Việt khi kết nối xe** (phát file âm thanh riêng hoặc đọc TTS tiếng Việt).
- **Mã QR thanh toán** (ưu tiên ảnh riêng, hoặc tự tạo mã QR từ nội dung VietQR cấu hình trong Cài đặt).
- **Lưới 5 cột màn hình chính & hình nền tùy chỉnh**.
- **Chế độ thử nghiệm trên iPhone** để xem trước ngay khi chưa cắm xe.

---

## Hướng dẫn build lại từ mã nguồn

```bash
export THEOS=/home/antigravity/theos
cd /home/antigravity/CarPlayVN
make clean && make package FINALPACKAGE=1
chmod +x scripts/build_repo.sh
./scripts/build_repo.sh
```

File `.deb` đầu ra nằm trong `packages/`, và kho nguồn Sileo tĩnh được tạo trong `repo/`.

---

## Cài đặt trên iPhone (Dopamine Rootless iOS 15.8.4)

Đảm bảo trên Sileo đã cài sẵn **ElleKit** (cung cấp `mobilesubstrate`) và **PreferenceLoader**.

### Cách 1: Cài trực tiếp file `.deb`
1. Chép file `packages/com.carplayvn.tweak_1.0.0_iphoneos-arm64.deb` vào iPhone (AirDrop / Telegram / iCloud / SSH).
2. Mở file bằng **Filza** → nhấn **Install** (hoặc chia sẻ mở bằng **Sileo** → **Get** → **Confirm**).
3. Nhấn **Restart SpringBoard** (hoặc Userspace Reboot nếu icon chưa hiện trên CarPlay).
4. Mở **Cài đặt → CarPlayVN** để tùy chỉnh.

### Cách 2: Host kho nguồn Sileo miễn phí (GitHub Pages hoặc Cloudflare Pages)
- **GitHub Pages:** Tạo một repository GitHub, đẩy toàn bộ nội dung bên trong thư mục `repo/` lên nhánh chính (hoặc thư mục `docs/`), bật **Settings → Pages**. Sau đó mở URL trên Safari iPhone và nhấn **Thêm nguồn vào Sileo** (hoặc thêm thủ công `https://<user>.github.io/<repo>/` vào Sileo).
- **Cloudflare Pages:** Kết nối repo hoặc tải trực tiếp thư mục `repo/` lên Cloudflare Pages (giống kiểu `*.pages.dev`).

---

## Tài nguyên tùy chỉnh

Đặt các file sau vào thư mục `/var/mobile/Documents/CarPlayVN/` (tự động tạo khi cài `.deb`):

| File | Công dụng |
| :--- | :--- |
| `wallpaper.jpg` / `wallpaper.png` | Hình nền CarPlay và nền chờ khi mở app |
| `qr.png` / `qr.jpg` | Ảnh mã QR nhận chuyển khoản (ưu tiên hơn mã tự sinh) |
| `greeting.mp3` / `greeting.m4a` / `greeting.wav` | Âm thanh chào mừng khi kết nối CarPlay |

---

## Lưu ý an toàn & tương thích
- Chỉ sử dụng các tính năng video/ứng dụng không hỗ trợ lái xe khi xe đang đỗ an toàn.
- Kiểm tra trên iOS 15.8.4 bằng cách bật **Chế độ thử nghiệm trên iPhone** trước, sau đó cắm xe; nếu gặp lỗi, vào **Cài đặt → CarPlayVN → Sao chép log chẩn đoán** để xem tên class/method thực tế từ `/var/mobile/Library/Logs/CarPlayVN/`.
- Để cài lại/gỡ sạch: vào Sileo tìm **CarPlayVN** → **Uninstall** → **Restart SpringBoard**.
