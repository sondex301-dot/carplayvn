#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
REPO_DIR="$ROOT_DIR/repo"
DEB_SRC="${1:-$(ls -t "$ROOT_DIR"/packages/*.deb 2>/dev/null | head -n 1 || true)}"

if [[ -z "$DEB_SRC" || ! -f "$DEB_SRC" ]]; then
  echo "Không tìm thấy file .deb nào trong $ROOT_DIR/packages/" >&2
  exit 1
fi

DEB_NAME="$(basename "$DEB_SRC")"

rm -rf "$REPO_DIR"
mkdir -p "$REPO_DIR/debs"
cp "$DEB_SRC" "$REPO_DIR/debs/$DEB_NAME"

(
  cd "$REPO_DIR"
  dpkg-scanpackages -m debs > Packages
  gzip -9c Packages > Packages.gz
  bzip2 -9c Packages > Packages.bz2
  xz -9c Packages > Packages.xz

  python3 - <<'PY'
import hashlib, math, struct, zlib

# Generate 128x128 CydiaIcon.png (rounded teal #00674c badge with white CarPlay/play triangle)
W, H = 128, 128
radius = 28.0
bg = (0x00, 0x67, 0x4c)
ring = (0x75, 0xe2, 0xbe)
fg = (0xff, 0xff, 0xff)

def signed_dist_rounded_rect(x, y, cx, cy, hw, hh, r):
    dx = abs(x - cx) - hw + r
    dy = abs(y - cy) - hh + r
    return math.hypot(max(dx, 0.0), max(dy, 0.0)) + min(max(dx, dy), 0.0) - r

def dist_to_seg(px, py, ax, ay, bx, by):
    vx, vy = bx - ax, by - ay
    wx, wy = px - ax, py - ay
    t = max(0.0, min(1.0, (wx * vx + wy * vy) / (vx * vx + vy * vy)))
    return math.hypot(px - (ax + t * vx), py - (ay + t * vy))

def point_in_tri(px, py, a, b, c):
    def sign(p1, p2, p3):
        return (p1[0] - p3[0]) * (p2[1] - p3[1]) - (p2[0] - p3[0]) * (p1[1] - p3[1])
    d1 = sign((px, py), a, b)
    d2 = sign((px, py), b, c)
    d3 = sign((px, py), c, a)
    has_neg = (d1 < 0) or (d2 < 0) or (d3 < 0)
    has_pos = (d1 > 0) or (d2 > 0) or (d3 > 0)
    return not (has_neg and has_pos)

# Triangle vertices (play icon inside a subtle CarPlay rounded frame)
tri_a = (50.0, 38.0)
tri_b = (50.0, 90.0)
tri_c = (92.0, 64.0)

raw = bytearray()
for y in range(H):
    raw.append(0)  # PNG filter type 0 (None)
    for x in range(W):
        # 2x2 supersampling for smooth edges
        r_acc = g_acc = b_acc = a_acc = 0.0
        for sy in (0.25, 0.75):
            for sx in (0.25, 0.75):
                px, py = x + sx, y + sy
                sd_bg = signed_dist_rounded_rect(px, py, 64.0, 64.0, 62.0, 62.0, radius)
                if sd_bg <= 0.0:
                    cr, cg, cb = bg
                    # Subtle inner rounded screen border
                    sd_in = signed_dist_rounded_rect(px, py, 64.0, 64.0, 44.0, 40.0, 14.0)
                    if -3.5 <= sd_in <= 0.0:
                        cr = int(cr * 0.45 + ring[0] * 0.55)
                        cg = int(cg * 0.45 + ring[1] * 0.55)
                        cb = int(cb * 0.45 + ring[2] * 0.55)
                    # Rounded white play triangle
                    in_t = point_in_tri(px, py, tri_a, tri_b, tri_c)
                    d_edge = min(
                        dist_to_seg(px, py, tri_a[0], tri_a[1], tri_b[0], tri_b[1]),
                        dist_to_seg(px, py, tri_b[0], tri_b[1], tri_c[0], tri_c[1]),
                        dist_to_seg(px, py, tri_c[0], tri_c[1], tri_a[0], tri_a[1]),
                    )
                    if in_t or d_edge <= 3.0:
                        cr, cg, cb = fg
                    r_acc += cr
                    g_acc += cg
                    b_acc += cb
                    a_acc += 255.0
        raw.extend((int(r_acc / 4), int(g_acc / 4), int(b_acc / 4), int(a_acc / 4)))

def chunk(ctype, data):
    return struct.pack(">I", len(data)) + ctype + data + struct.pack(">I", zlib.crc32(ctype + data) & 0xFFFFFFFF)

png = bytearray(b"\x89PNG\r\n\x1a\n")
png += chunk(b"IHDR", struct.pack(">IIBBBBB", W, H, 8, 6, 0, 0, 0))
png += chunk(b"IDAT", zlib.compress(bytes(raw), 9))
png += chunk(b"IEND", b"")
open("CydiaIcon.png", "wb").write(png)

files = ["Packages", "Packages.gz", "Packages.bz2", "Packages.xz"]
md5_lines = []
sha256_lines = []
for name in files:
    data = open(name, "rb").read()
    size = len(data)
    md5_lines.append(f" {hashlib.md5(data).hexdigest()} {size} {name}")
    sha256_lines.append(f" {hashlib.sha256(data).hexdigest()} {size} {name}")

release = "\n".join([
    "Origin: CarPlayVN Repo",
    "Label: CarPlayVN",
    "Suite: stable",
    "Version: 1.0",
    "Codename: ios",
    "Architectures: iphoneos-arm64",
    "Components: main",
    "Description: CarPlayVN — Tweak mo moi app len CarPlay, chia doi man hinh, bong bong toc do GPS, tron am dan duong, ma QR thanh toan va loi chao tieng Viet (Dopamine Rootless iOS 15+).",
    "MD5Sum:",
    *md5_lines,
    "SHA256:",
    *sha256_lines,
    "",
])
open("Release", "w", encoding="utf-8").write(release)
PY
)

touch "$REPO_DIR/.nojekyll"

cat > "$REPO_DIR/index.html" <<HTML
<!doctype html>
<html lang="vi">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>CarPlayVN · Nguồn Sileo (Dopamine Rootless)</title>
  <style>
    :root {
      color-scheme: light dark;
      --bg: #ffffff;
      --fg: #181a1b;
      --muted: #5a6268;
      --accent: #00674c;
      --border: #e2e6e9;
      --card: #f7f9fa;
    }
    @media (prefers-color-scheme: dark) {
      :root {
        --bg: #111417;
        --fg: #eef1f3;
        --muted: #9aa4ac;
        --accent: #75e2be;
        --border: #252b31;
        --card: #181d22;
      }
    }
    * { box-sizing: border-box; }
    body {
      margin: 0;
      padding: 2.5rem 1.25rem 4rem;
      background: var(--bg);
      color: var(--fg);
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", system-ui, sans-serif;
      line-height: 1.6;
    }
    main {
      max-width: 42rem;
      margin: 0 auto;
    }
    h1 {
      font-size: 1.9rem;
      line-height: 1.2;
      margin: 0 0 0.4rem;
    }
    h2 {
      font-size: 1.15rem;
      margin: 2rem 0 0.6rem;
      padding-top: 1rem;
      border-top: 1px solid var(--border);
    }
    .subtitle {
      color: var(--muted);
      margin: 0 0 1.25rem;
    }
    ul {
      padding-left: 1.25rem;
      margin: 0.4rem 0 1rem;
    }
    li { margin: 0.35rem 0; }
    code {
      font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
      font-size: 0.88em;
      background: var(--card);
      border: 1px solid var(--border);
      border-radius: 5px;
      padding: 0.1rem 0.35rem;
      word-break: break-all;
    }
    .actions {
      display: flex;
      flex-wrap: wrap;
      gap: 0.75rem;
      margin: 1.25rem 0;
    }
    a.btn {
      display: inline-block;
      padding: 0.6rem 1.05rem;
      border-radius: 8px;
      border: 1px solid var(--accent);
      color: var(--accent);
      text-decoration: none;
      font-weight: 600;
      font-size: 0.95rem;
    }
    a.btn.primary {
      background: var(--accent);
      color: var(--bg);
    }
    .note {
      background: var(--card);
      border: 1px solid var(--border);
      border-radius: 10px;
      padding: 0.9rem 1rem;
      font-size: 0.93rem;
      margin-top: 1rem;
    }
    a { color: var(--accent); }
  </style>
</head>
<body>
  <main>
    <h1>CarPlayVN</h1>
    <p class="subtitle">Tweak mở rộng Apple CarPlay miễn phí cho iPhone jailbreak <strong>Dopamine Rootless (iOS 15.0+, đã tối ưu cho iOS 15.8.4)</strong>.</p>

    <div class="actions">
      <a class="btn primary" id="sileo-btn" href="sileo://source/">Thêm nguồn vào Sileo</a>
      <a class="btn" href="./debs/${DEB_NAME}">Tải trực tiếp ${DEB_NAME}</a>
    </div>

    <div class="note">
      <strong>URL nguồn APT (Sileo):</strong> <code id="repo-url"></code><br>
      Lưu ý: Sao chép URL này sau khi bạn đưa thư mục <code>repo/</code> lên GitHub Pages hoặc Cloudflare Pages.
    </div>

    <h2>Tính năng chính (v1.0.3)</h2>
    <ul>
      <li><strong>Mới trong v1.0.3:</strong> Sửa lỗi văng SpringBoard khi ấn <em>Mở Chia đôi màn hình ngay</em> do nhận nhầm <code>CADisplay</code> ảo trên iOS 15 và lỗi giải phóng bộ nhớ ARC khi khởi tạo cửa sổ; bỏ <code>makeKeyAndVisible</code> ở Chế độ thử nghiệm, ghi log đồng bộ từng bước khởi chạy và sửa gọi lặp danh sách ứng dụng.</li>
      <li><strong>Có từ v1.0.2:</strong> Sửa lỗi văng Cài đặt khi vào/thoát CarPlayVN do xung đột ARC <code>dealloc</code>; bổ sung <code>Preferences.log</code> chẩn đoán và gia cố vòng đời observer.</li>
      <li><strong>Có từ v1.0.1:</strong> Đồng bộ cài đặt qua <code>CFPreferences</code> &amp; SpringBoard (sửa lỗi lưu Chế độ thử nghiệm), mở rộng nhận diện màn hình CarPlay, cảnh báo kèm nút bật thử nghiệm 1 chạm khi chưa cắm xe, kiểm tra app chia đôi đã cài, và chuyển tiếp <code>CarPlay.log</code> qua SpringBoard.</li>
      <li><strong>Mở mọi ứng dụng lên CarPlay:</strong> Hỗ trợ các app không có CarPlay gốc (Grab Driver, Xanh SM, be, YouTube, TikTok, VTVgo, Zalo, Navitel…).</li>
      <li><strong>Chia đôi màn hình kéo giãn được:</strong> Chạy song song 2 ứng dụng; kéo thanh chia ở giữa để chỉnh tỷ lệ (35%–65%) hoặc chạm đúp thanh giữa để đổi chỗ 2 bên.</li>
      <li><strong>Chạy khi iPhone khóa màn hình:</strong> Giữ scene hoạt động và không bị tắt màn hình phụ khi khóa máy.</li>
      <li><strong>Bong bóng tốc độ GPS &amp; cảnh báo:</strong> Bong bóng kéo thả tự do, lưu vị trí, chạm để đổi giới hạn (50 / 60 / 80 / 100 / 120 / Tắt), đổi màu đỏ và phát âm báo khi vượt tốc độ.</li>
      <li><strong>Trộn âm dẫn đường với nhạc:</strong> Tự động bật <code>MixWithOthers</code> cho Navitel, Vietmap, Google Maps, Waze để cảnh báo không làm ngắt nhạc.</li>
      <li><strong>Lời chào tiếng Việt khi kết nối CarPlay:</strong> Phát file <code>greeting.mp3 / m4a / wav</code> hoặc đọc câu chào tiếng Việt bằng giọng nói TTS.</li>
      <li><strong>Mã QR thanh toán trên màn hình xe:</strong> Hiển thị ảnh QR cá nhân hoặc tự sinh mã từ chuỗi VietQR trong Cài đặt.</li>
      <li><strong>Lưới 5 cột &amp; hình nền tùy chỉnh:</strong> Đổi bố cục màn hình chính CarPlay lên 5 cột và thay hình nền riêng.</li>
      <li><strong>Cài đặt tiếng Việt đầy đủ:</strong> Tích hợp trong <em>Cài đặt iPhone → CarPlayVN</em>, kèm Chế độ thử nghiệm xoay ngang ngay trên màn hình iPhone.</li>
    </ul>

    <h2>Cách cài đặt</h2>
    <ul>
      <li><strong>Cách 1 (Sileo Repo):</strong> Đưa thư mục <code>repo/</code> lên GitHub Pages hoặc Cloudflare Pages, mở trang bằng Safari trên iPhone và bấm <em>Thêm nguồn vào Sileo</em>.</li>
      <li><strong>Cách 2 (Cài file .deb trực tiếp):</strong> Chép <code>${DEB_NAME}</code> vào iPhone → mở bằng <strong>Filza</strong> → chọn <em>Install</em> (hoặc chia sẻ trực tiếp sang <strong>Sileo</strong>) → nhấn <em>Restart SpringBoard</em>.</li>
    </ul>

    <h2>Thư mục tài nguyên tùy chỉnh</h2>
    <p>Sau khi cài đặt, đặt file của bạn vào <code>/var/mobile/Documents/CarPlayVN/</code>:</p>
    <ul>
      <li><code>wallpaper.jpg</code> hoặc <code>wallpaper.png</code> — Hình nền CarPlay &amp; nền chờ.</li>
      <li><code>qr.png</code> hoặc <code>qr.jpg</code> — Ảnh mã QR thanh toán (ưu tiên hơn mã tự sinh).</li>
      <li><code>greeting.mp3</code> / <code>greeting.m4a</code> / <code>greeting.wav</code> — Âm thanh chào mừng khi kết nối xe.</li>
    </ul>

    <h2>Tương thích &amp; ghi công</h2>
    <ul>
      <li><strong>Hệ điều hành:</strong> iOS 15.0+ (kiến trúc fat binary <code>arm64</code> + <code>arm64e</code>, gói <code>iphoneos-arm64</code> Rootless).</li>
      <li><strong>Yêu cầu:</strong> <code>mobilesubstrate</code> (ElleKit trên Dopamine), <code>preferenceloader</code>.</li>
      <li><strong>Ghi công mã nguồn mở:</strong> Dựa trên nền tảng App Bridge của <a href="https://github.com/EthanArbuckle/carplay-cast">CarPlayEnable</a> (Ethan Arbuckle) và <a href="https://github.com/prada097-netizen/CarScreenPlus">CarScreen+</a> (giấy phép Apache 2.0).</li>
    </ul>
  </main>
  <script>
    (function () {
      var url = window.location.origin + window.location.pathname.replace(/index\.html$/, '');
      if (!url.endsWith('/')) url += '/';
      document.getElementById('repo-url').textContent = url;
      if (window.location.protocol === 'https:' || window.location.protocol === 'http:') {
        document.getElementById('sileo-btn').href = 'sileo://source/' + url;
      }
    })();
  </script>
</body>
</html>
HTML

rm -rf "$ROOT_DIR/docs"
cp -a "$REPO_DIR" "$ROOT_DIR/docs"

echo "Đã tạo repo Sileo tại: $REPO_DIR và đồng bộ sang: $ROOT_DIR/docs"
ls -la "$ROOT_DIR/docs" "$ROOT_DIR/docs/debs"
