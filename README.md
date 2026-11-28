<div align="center">

<img src="docs/images/icon.png" alt="" width="112" />

# CmdPocket

App menu bar gọn nhẹ cho macOS: 5 tiện ích hay dùng trong một icon, nghỉ là không tốn CPU.

[Trang chủ](https://cmdpocket.pages.dev) &nbsp;·&nbsp; [Bản phát hành công khai](https://github.com/heintruong/CmdPocket-releases) &nbsp;·&nbsp; [Build từ mã nguồn](#build-và-test) &nbsp;·&nbsp; [Tài liệu](#tài-liệu)

[![Swift 5.9](https://img.shields.io/badge/Swift-5.9-f05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-1c1d21?style=flat-square&logo=apple&logoColor=white)](#yêu-cầu)
[![Apple Silicon](https://img.shields.io/badge/Apple_Silicon-arm64-1c1d21?style=flat-square)](#yêu-cầu)
[![SwiftPM](https://img.shields.io/badge/SwiftPM-Command_Line_Tools-1c1d21?style=flat-square)](#yêu-cầu)
[![Idle CPU 0%](https://img.shields.io/badge/CPU_l%C3%BAc_r%E1%BA%A3nh-0.0%25-22c55e?style=flat-square)](docs/PERF.md)
[![Private](https://img.shields.io/badge/m%C3%A3_ngu%E1%BB%93n-ri%C3%AAng_t%C6%B0-6b7280?style=flat-square)](#giấy-phép)

<br />

<img src="docs/images/menu.png" alt="Menu CmdPocket trên thanh menu macOS" width="320" />

</div>

## Tổng quan

Giao diện tiếng Việt (tiếng Anh khi ngôn ngữ hệ thống không phải tiếng Việt). Mỗi module bật/tắt riêng;
module tắt thì không tốn gì và phím tắt của nó trả lại cho hệ thống.

| | Module | Làm gì |
|---|---|---|
| 🪟 | **Cửa sổ** | Chia nửa, góc, phóng to, căn giữa, chuyển màn hình; xếp chồng chéo, chia cột + xếp phần còn lại, đổi chỗ trong chồng. |
| 🔀 | **Chuyển cửa sổ** | ⌘Tab theo từng **cửa sổ** (có ảnh thu nhỏ), tuỳ chọn vuốt 3 ngón trên trackpad. |
| ✂️ | **Finder** | ⌘X cắt file, ⌘V chuyển vào thư mục đang mở. |
| 📸 | **Chụp màn hình** | Chọn vùng, chú thích (bút, mũi tên, khung, chữ, làm mờ), ⌘C chép PNG / ⌘S lưu. |
| ☕ | **Giữ máy thức** | Giữ màn hình sáng; giữ máy chạy khi gập nắp (kể cả không cắm màn ngoài; gập thì màn tắt, mở thì sáng lại). |
| 🔑 | **Mã 2FA** | Mã TOTP trên menu bar, bấm để chép; mở bằng Touch ID (khoá Secure Enclave). Nhập từ ảnh QR, camera hoặc link `otpauth://`, kể cả mã xuất từ Google Authenticator. |

### Cấu trúc mã nguồn

```
Sources/
├── CmdPocket/          app: menu bar, event tap, Cài đặt và 5 module
│   ├── Windows/        chia cửa sổ, xếp chồng, cột dọc
│   ├── AltTab/         trình chuyển cửa sổ, vuốt 3 ngón, cache ảnh thu nhỏ
│   ├── Finder/         ⌘X / ⌘V
│   ├── Screenshot/     vùng chọn, chú thích, xuất PNG
│   └── KeepAwake/      giữ màn hình sáng, gập máy vẫn chạy
├── CmdPocketHelper/    trình trợ giúp root (SMAppService) — chỉ bật/tắt chế độ không ngủ
└── CmdPocketKit/       logic thuần (hình học, phím tắt, cache…), được unit test
Tests/CmdPocketKitTests Swift Testing
scripts/                test.sh · perf.sh · setup-signing-identity.sh
docs/                   SPEC · ARCHITECTURE · UI · PERF · TESTING
```

### Phím tắt mặc định

Đổi được trong **Cài đặt › Phím tắt** (trừ ⌘Tab/⌥Tab và ⌘X/⌘V của Finder).

| Hành động | Phím |
|---|---|
| Nửa trái / phải / trên / dưới | ⌃⌥← / ⌃⌥→ / ⌃⌥↑ / ⌃⌥↓ |
| Phóng to / Căn giữa | ⌃⌥↩ / ⌃⌥C |
| Góc trên trái / trên phải / dưới trái / dưới phải | ⌃⌥U / ⌃⌥I / ⌃⌥J / ⌃⌥K |
| Khôi phục khung cũ | ⌃⌥⌫ |
| Sang màn hình kế / trước | ⌥⌘→ / ⌥⌘← |
| Xếp chồng từ trên trái / từ dưới phải | ⌃⌥[ / ⌃⌥] |
| Cột dọc rộng hơn / hẹp hơn (sau khi xếp chồng; hoặc kéo mép cột) | ⌃⌥= / ⌃⌥- |
| Đổi chỗ với cửa sổ trên / dưới | ⌃⌥⇧↑ / ⌃⌥⇧↓ |
| Mở trình chuyển cửa sổ | ⌘Tab (hoặc ⌥Tab, chọn trong Cài đặt) |
| Cắt / chuyển file trong Finder | ⌘X / ⌘V |
| Chụp vùng màn hình | ⌘⇧1 |

## Yêu cầu

- macOS 14 trở lên, máy Apple Silicon.
- Command Line Tools (`xcode-select --install`). Không cần Xcode.

## Build và test

```sh
scripts/test.sh              # unit test (Swift Testing)
./build.sh                   # build release, ký, đóng gói build/CmdPocket.app + .zip, cài đè /Applications và mở lại
./build.sh --no-install      # chỉ build + ký + zip, không cài
```

`./build.sh` thoát êm bản đang chạy (để nó dọn dẹp) trước khi cài đè.

## Phát hành và tự cập nhật

Menu **Kiểm tra cập nhật…** đọc bản mới nhất của [CmdPocket-releases](https://github.com/heintruong/CmdPocket-releases)
(GitHub API `releases/latest`), so tag với phiên bản đang chạy, rồi tải `CmdPocket.zip`, giải nén và **chỉ cài khi
bản tải về ký cùng chứng chỉ** với bản đang chạy (designated requirement). Sau đó app thay chính nó và mở lại. Không
có kiểm tra ngầm hay timer.

Mỗi bản phát hành: tăng `VERSION` trong `build.sh` → `./build.sh` (ký bằng `CmdPocket Self-Signed`) → tạo release
tag `vX.Y.Z` ở CmdPocket-releases, đính kèm `build/CmdPocket.zip` đúng tên đó. Ký bằng identity khác hay ad-hoc thì
bản cũ sẽ từ chối cập nhật.

## Tạo identity ký (một lần)

```sh
scripts/setup-signing-identity.sh
```

Tạo chứng chỉ tự ký `CmdPocket Self-Signed` trong login keychain. macOS gắn quyền Trợ năng / Ghi màn hình với
chữ ký của app, nên khi mọi bản build đều ký cùng một identity thì **quyền được giữ qua các lần build**.
Script hỏi mật khẩu đăng nhập (để tin cậy chứng chỉ); lần `codesign` đầu có thể hỏi quyền dùng khoá — chọn
"Luôn cho phép".

Chưa có identity thì `build.sh` ký ad-hoc và in cảnh báo: mỗi lần build macOS quên quyền (phải cấp lại), và
chế độ "Gập máy vẫn chạy" không dùng được (trình trợ giúp từ chối bản không ký).

## Cấp quyền

Mở **Cài đặt hệ thống › Quyền riêng tư & Bảo mật** (hàng "Cần quyền …" trong menu của CmdPocket mở thẳng đúng trang):

- **Trợ năng**: bật CmdPocket. Cần cho mọi phím tắt, chia cửa sổ, chuyển cửa sổ, Finder.
- **Ghi màn hình** (Ghi màn hình & âm thanh hệ thống): bật CmdPocket. Cần cho chụp màn hình; với chuyển cửa sổ
  chỉ dùng cho ảnh thu nhỏ. Có thể phải mở lại CmdPocket sau khi cấp.

## Cho phép trình trợ giúp "Gập máy vẫn chạy"

Chế độ này cần quyền root nên dùng một trình trợ giúp hệ thống (chỉ nhận lệnh bật/tắt, chỉ nghe CmdPocket đã ký).
Lần đầu bật công tắc, macOS yêu cầu cho phép một lần: **Cài đặt hệ thống › Cài đặt chung › Mục đăng nhập**,
mục **"Cho phép chạy nền"** → bật CmdPocket, rồi quay lại bật công tắc. Thoát app thì tắt trước khi thoát; nếu lúc
thoát (hoặc cập nhật) công tắc đang bật thì lần mở sau tự bật lại. Nếu app bị crash, lần mở sau nó tắt. Kiểm tra: `pmset -g | grep -i sleepdisabled` (1 = đang giữ).

**Sau khi cập nhật CmdPocket**, "Gập máy vẫn chạy" có thể cần được cho phép lại (bản tự ký không có Team ID nên macOS
có thể gắn quyền với bản build cũ). Khi bật công tắc mà menu hiện **"Cho phép / Bật lại trong Cài đặt hệ thống"**:
bấm vào đó → ở **"Cho phép chạy nền"** tắt CmdPocket rồi bật lại (macOS hỏi mật khẩu quản trị) → quay lại menu bật
công tắc lần nữa. Nếu vẫn chưa được, thoát CmdPocket rồi mở lại và bật công tắc.

Máy vẫn toả nhiệt khi gập — đừng bỏ vào balo.

## Không thấy icon trên thanh menu?

Thanh menu tự ẩn các icon không đủ chỗ (máy có notch, hoặc quá nhiều icon). CmdPocket vẫn chạy:

- Mở lại CmdPocket từ **Applications**, Spotlight hoặc Launchpad → hiện cửa sổ **Cài đặt**.
- Dọn chỗ: giữ ⌘ và kéo icon của app khác ra khỏi thanh menu, hoặc tắt bớt mục trong **Cài đặt hệ thống ›
  Thanh menu** (macOS 26 trở lên; bản cũ hơn: **Trung tâm điều khiển**).
- Giữ ⌘ và kéo icon CmdPocket tới chỗ muốn — vị trí được nhớ.

## Log chẩn đoán

`~/Library/Logs/CmdPocket/CmdPocket.log` (bật/tắt trong **Cài đặt › Chung › Chẩn đoán**, nút "Mở thư mục log").
`scripts/perf.sh latency` đọc độ trễ từ file này.

## Gỡ cài đặt

1. Tắt "Gập máy vẫn chạy" (nếu đang bật), rồi **Thoát** CmdPocket từ menu của nó.
2. Tắt CmdPocket trong **Cài đặt hệ thống › Cài đặt chung › Mục đăng nhập › Cho phép chạy nền** (nếu đã cho phép trình trợ giúp).
3. Xoá app và dữ liệu:

   ```sh
   rm -rf /Applications/CmdPocket.app
   defaults delete com.heintruong.cmdpocket
   rm -rf ~/Library/Logs/CmdPocket
   ```

4. Tuỳ chọn: xoá CmdPocket khỏi danh sách Trợ năng và Ghi màn hình. Ảnh đã lưu nằm ở `~/Downloads/Screenshots`.

## Hiệu năng

Nghỉ: 0.0 % CPU, không timer, không polling; bộ nhớ ~15–20 MB (phys_footprint); khởi động → nhận phím tắt ~95 ms;
.app < 2 MB (icon ~0.8 MB). Số đo đầy đủ và cách đo: [docs/PERF.md](docs/PERF.md) (`scripts/perf.sh`).

## Tài liệu

- [docs/SPEC.md](docs/SPEC.md) — đặc tả hành vi
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) — kiến trúc
- [docs/UI.md](docs/UI.md) — giao diện và câu chữ
- [docs/PERF.md](docs/PERF.md) — số đo hiệu năng
- [docs/TESTING.md](docs/TESTING.md) — checklist kiểm thử tay

## Giấy phép

© 2026 Hein Truong. Mã nguồn riêng tư, mọi quyền được bảo lưu.
Bản build phát hành công khai theo [giấy phép freeware](https://github.com/heintruong/CmdPocket-releases/blob/main/LICENSE)
tại [CmdPocket-releases](https://github.com/heintruong/CmdPocket-releases).
