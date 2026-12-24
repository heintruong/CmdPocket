# CmdPocket — Đặc tả hành vi (v1)

> Tài liệu này chỉ mô tả **hành vi** mong muốn (người dùng thấy gì, bấm gì, giới hạn gì).
> Không chứa và không được dựa trên mã nguồn của bất kỳ sản phẩm nào khác.
> Ngày chốt: 2026-11-24. Chủ sản phẩm: heintruong.

## 0. Quy tắc clean-room (bắt buộc)

- **Không đọc, không mở, không tìm kiếm** mã nguồn của HyperMac (`~/Developer/HyperMac` hay repo GitHub
  `mrgoose000000-gif/HyperMac`, `heintruong/HyperMac`), Flameshot, AltTab (lwouis), Shottr hay app
  tương tự. Chỉ dùng tài liệu chính thức của Apple (developer.apple.com, header SDK) và kiến thức chung.
- Không dùng tên, icon, hình ảnh, chuỗi giao diện, bundle ID của sản phẩm khác.
- Không đóng gói binary bên thứ ba (vd. công cụ `smc`). Chỉ dùng framework hệ thống.
- Chưa chọn license: không thêm file LICENSE, không thêm dependency ngoài (SwiftPM package bên thứ ba)
  trừ khi chủ sản phẩm đồng ý.

## 1. Sản phẩm

- **Tên:** CmdPocket. **Bundle ID:** `com.heintruong.cmdpocket`.
- App menu bar thuần native cho **macOS 14+, Apple Silicon**. Ẩn Dock (`LSUIElement`).
- Swift (SwiftPM, build được chỉ với Command Line Tools — máy không có Xcode), AppKit + SwiftUI.
- Giao diện **tiếng Việt** là chính, có bản tiếng Anh theo ngôn ngữ hệ thống.
- **5 module**, mỗi module bật/tắt độc lập trong cài đặt:
  1. Cửa sổ (chia, xếp chồng, đổi chỗ trong chồng)
  2. Chuyển cửa sổ (AltTab) + vuốt 3 ngón
  3. Cắt/dán file trong Finder
  4. Chụp màn hình có chú thích
  5. Giữ máy thức (chống sleep màn + gập máy vẫn chạy)
- **Ngoài phạm vi v1:** clipboard history, pin, độ sáng/độ phân giải/màn ảo, nhiệt độ/quạt/CPU,
  tốc độ ổ đĩa, ẩn icon menu bar, dọn rác/gỡ app, tự cập nhật.

## 2. Hiệu năng — tiêu chí số 1

Mọi quyết định kiến trúc/UI phải chứng minh được không vi phạm các ngưỡng sau (đo bằng script/Instruments,
ghi kết quả vào `docs/PERF.md` mỗi khi thêm module):

| Chỉ số | Ngưỡng |
|---|---|
| CPU khi nghỉ (không thao tác, menu đóng) | **0.0%**, không timer, không polling |
| Energy Impact khi nghỉ (Activity Monitor) | 0 |
| RAM (RSS) khi nghỉ, đủ 5 module bật | < 40 MB |
| Khởi động → sẵn sàng nhận phím tắt | < 200 ms |
| Phím tắt chia cửa sổ → cửa sổ đổi khung (không hiệu ứng) | < 16 ms / cửa sổ |
| ⌘Tab → HUD hiện khung đầu tiên | < 50 ms (thumbnail tải sau, không chặn) |
| Phím chụp màn hình → overlay hiện | < 100 ms |
| ⌘C trong overlay chụp → ảnh nằm trong clipboard | < 150 ms với vùng 2560×1440 @2x |
| Kích thước .app | < 8 MB |

Nguyên tắc:
- Module tắt = **không tốn gì** (không observer, không event tap, không cấp phát).
- **Một** event tap bàn phím duy nhất cho toàn app; callback chỉ tra bảng phím tắt O(1) và trả về ngay,
  không làm việc nặng/IPC trong callback. Event tap gesture trackpad là tap riêng, chỉ tồn tại khi bật vuốt.
- Không chạy tiến trình con (`Process`, shell) trong đường nóng. Gọi thẳng API hệ thống.
- Lệnh Accessibility tới app khác luôn có messaging timeout ngắn (≤ 100 ms) để app treo không kéo theo CmdPocket.
- Menu/HUD/overlay chỉ dựng view khi hiển thị; đóng là giải phóng ảnh lớn.

## 3. Khung chung

- **Menu bar item** mở một menu native kiểu menu hệ thống (Wi-Fi, Pin, Âm thanh): mỗi module đang bật một mục
  (Finder không có mục vì không có nút), công tắc nhanh, hàng hành động, lối vào Cài đặt và Thoát. Menu mở
  tức thì, nền glass của hệ thống, Esc / bấm ra ngoài để đóng, ↑/↓/Return để chọn.
- **Quyền:** Accessibility (bắt buộc cho phím tắt, cửa sổ, Finder), Screen Recording (chụp màn hình,
  thumbnail AltTab). Quyền còn thiếu hiện thành một hàng trong menu, bấm là mở đúng trang System Settings;
  Cài đặt › Chung hiện trạng thái cả hai quyền.
- **Phím tắt:** mọi hành động đều đổi được phím; phát hiện trùng phím giữa các hành động; nút khôi phục mặc định;
  phím tắt của module đang tắt thì đi thẳng tới hệ thống như không có app.
- **Chữ ký:** build ký bằng một identity self-signed cố định (`CmdPocket Self-Signed`) để macOS giữ quyền
  Accessibility qua các lần build. Tạo identity là việc của chủ máy (cần mật khẩu keychain) — cung cấp script
  và hướng dẫn; khi chưa có identity thì build ad-hoc kèm cảnh báo.
- `build.sh`: build release, đóng gói `.app` + `.zip`, cài đè `/Applications/CmdPocket.app`, thoát êm bản cũ
  (để chạy cleanup) rồi mở lại.
- Log chẩn đoán ra file trong `~/Library/Logs/CmdPocket/`, có thể tắt.

## 4. Module 1 — Cửa sổ

### 4.1 Chia cửa sổ (cửa sổ đang focus)
| Hành động | Phím mặc định |
|---|---|
| Nửa trái / phải / trên / dưới | ⌃⌥← / ⌃⌥→ / ⌃⌥↑ / ⌃⌥↓ |
| Phóng to (vùng hiển thị) | ⌃⌥↩ |
| Căn giữa (giữ kích thước) | ⌃⌥C |
| 4 góc (1/4 màn) | ⌃⌥U (trên trái), ⌃⌥I (trên phải), ⌃⌥J (dưới trái), ⌃⌥K (dưới phải) |
| Khôi phục khung trước khi chia | ⌃⌥⌫ |
| Sang màn hình kế / trước | ⌥⌘→ / ⌥⌘← |

- Vùng hiển thị = khung màn hình trừ menu bar và Dock.
- Ghi nhớ khung gốc của cửa sổ trước lần chia đầu tiên; "Khôi phục" trả về khung đó (nếu khung gốc nằm ngoài
  mọi màn hình hiện tại thì đưa vào màn gần nhất).
- Sang màn hình khác: tuỳ chọn **giữ nguyên kích thước** (mặc định) hoặc **co giãn theo tỉ lệ** màn đích;
  cửa sổ đang phóng to/nửa/góc thì giữ đúng bố cục đó trên màn đích.
- Một số app không nhận khung ngay lần đầu: đặt lại một lần sau ~30 ms và kiểm tra sau ~75 ms, lệch > 2 pt thì đặt lại.

### 4.2 Xếp chồng (cascade)
- ⌃⌥[ : cửa sổ trước nhất ở góc trên trái, các cửa sổ sau lệch dần xuống dưới phải.
  ⌃⌥] : ngược lại (trước nhất ở góc dưới phải, các cửa sổ sau lệch dần lên trên trái). Có 2 hàng tương ứng trong menu.
- Áp dụng cho mọi cửa sổ chuẩn, đang hiện, không thu nhỏ, trên **màn hình chứa cửa sổ trước nhất**,
  theo thứ tự trước → sau.
- **Cửa sổ ngang** (phần chồng, lệch chéo): mỗi cửa sổ to nhất có thể (không quá **kích thước tối đa** Mw × Mh, cài đặt, mặc định 1440 × 900 pt) nhưng không bao giờ bị che kín, để luôn bấm được
  vào bất kỳ cửa sổ nào. Vùng chồng = phần còn lại bên cạnh cột (hoặc cả vùng hiển thị), rộng W, cao H; n cửa sổ;
  d, e = **mép ngang / dọc lộ ra** (cài đặt, mặc định 48 pt). 1 cửa sổ = chiếm trọn vùng chồng. n ≥ 2: mọi cửa sổ cùng kích thước
  bước ngang d, bước dọc e: w = min(W − (n−1)·d, Mw), h = min(H − (n−1)·e, Mh); cửa sổ thứ i (trước nhất i = 0)
  ở (x + i·d, y + i·e) với ⌃⌥[, đối xứng với ⌃⌥]. Màn lớn, chạm mức tối đa → bước giãn ra
  ((W − w)/(n−1), (H − h)/(n−1)) để chồng luôn trải đều từ góc này tới góc đối diện của vùng chồng.
  Nhờ vậy mỗi cửa sổ luôn còn một ô d × e pt (mặc định 48 × 48)
  không cửa sổ nào khác che, **dù thứ tự trước/sau thế nào** (bấm vào cửa sổ nào cũng không làm cửa sổ khác bị che
  kín). Chặn suy biến: nếu w hoặc h xuống dưới 240 pt thì bước theo chiều đó co lại (tới 0) để mọi cửa sổ vẫn
  ≥ 240 pt (hoặc bằng cả vùng chồng) và nằm trọn trong vùng chồng.
- **Cửa sổ dọc** (cao > rộng × 1.15, vd. Android emulator, điện thoại giả lập): **giữ nguyên kích thước**, dời sát
  mép phải, căn trên; nhiều cái thì xếp cạnh nhau từ phải sang trái. Cửa sổ ngang cascade trong phần còn lại.
  Nếu toàn bộ là cửa sổ dọc → cascade bình thường.
- **Cột người dùng tự đặt:** cửa sổ cao trọn vùng hiển thị, sát mép trái hoặc phải và hẹp hơn màn hình (vd. sau ⌃⌥← /
  ⌃⌥→, hoặc cột đã chỉnh ở 4.5) cũng là **cột**, trên **mọi màn hình** — kể cả màn ngoài rộng, nơi nửa màn hình là
  cửa sổ ngang nên phép thử "cao > rộng × 1.15" không nhận ra. Cột giữ nguyên bề rộng và nằm ở **phía mép của nó**
  (cửa sổ cột trước nhất quyết định trái/phải); phần còn lại xếp chồng bên cạnh. Có cột tự đặt thì không áp tỉ lệ r
  đã lưu (4.5) cho lần xếp đó.
- Sau khi xếp, "Khôi phục" (⌃⌥⌫) vẫn đưa từng cửa sổ về khung trước khi xếp.

### 4.3 Hiệu ứng trượt
- Khi xếp chồng và đổi chỗ: đặt **kích thước cuối 1 lần**, rồi **chỉ trượt vị trí** từ chỗ cũ tới chỗ mới
  trong ~0.2 s, ease-out (cubic), ~60 khung/giây. Lý do: đổi kích thước bắt app vẽ lại; dời vị trí thì gần như miễn phí.
- Bỏ hiệu ứng khi quãng đường < 8 pt hoặc hệ thống bật **Giảm chuyển động**.
- Thao tác mới trên cùng cửa sổ trong lúc đang trượt → huỷ hiệu ứng cũ ngay. App không phản hồi → đặt thẳng khung cuối.
- Chia cửa sổ thường (4.1) không có hiệu ứng (giữ tức thì).

### 4.4 Đổi chỗ trong chồng
- ⌃⌥⇧↑ / ⌃⌥⇧↓: hoán đổi khung của cửa sổ đang focus với cửa sổ nằm **ngay trên / ngay dưới** nó trong chồng.
- "Chồng" = các cửa sổ chuẩn trên cùng màn hình với cửa sổ focus và **cùng kích thước** (sai lệch < 3 pt).
- "Trên/dưới" tính theo **vị trí trên màn hình** (theo cạnh trên, rồi cạnh trái), KHÔNG theo thứ tự z
  (vì bấm vào cửa sổ là nó nhảy lên trước). Không có hàng xóm → không làm gì.
- Cả hai cửa sổ trượt sang vị trí mới (4.3). Cửa sổ focus giữ focus.

### 4.5 Chia lại cột dọc và chồng ngang
Sau khi xếp chồng có cột cửa sổ dọc (4.2), người dùng chỉnh được bề rộng cột so với phần chồng ngang.
- **Tỉ lệ cột** r = bề rộng cột / bề rộng vùng hiển thị, giới hạn **15 %–65 %** (cột không quá hẹp, phần chồng
  còn ≥ 35 %). Chưa chỉnh lần nào → cửa sổ dọc giữ kích thước gốc như 4.2. Đã có r → cột rộng r × vùng hiển thị,
  cao trọn vùng hiển thị; nhiều cửa sổ dọc thì chia đều bề rộng cột, đứng cạnh nhau (trước nhất sát mép cột).
  Phần chồng ngang xếp chồng trong phần còn lại như 4.2. r được lưu lại và dùng cho các lần xếp chồng sau.
- **Phím tắt:** ⌃⌥= cột rộng hơn, ⌃⌥- cột hẹp hơn; mỗi lần ±10 % bề rộng vùng hiển thị (tính từ bề rộng **thật** của
  cột lúc bấm), chặn ở hai đầu. Đổi được phím như mọi hành động.
- **Bề rộng tối thiểu của app:** nhiều app không cho cửa sổ hẹp hơn một mức tối thiểu (y như khi kéo bằng chuột), và
  macOS không cho biết trước mức đó. Khi cột hẹp lại, CmdPocket đặt bề rộng mới rồi **đọc lại bề rộng thật một lần**:
  app từ chối → cột lấy bề rộng thật (nhiều cửa sổ dọc: theo cửa sổ có mức tối thiểu rộng nhất, vẫn chia đều), phần
  chồng xếp sát **mép thật** của cột (không bao giờ đè lên cột, cột không bị đẩy ra ngoài màn hình), r lưu là tỉ lệ
  thật — không bao giờ hẹp hơn cột thật. ⌃⌥- khi cột đã ở mức tối thiểu → không làm gì (không kêu); ⌃⌥= luôn rộng thêm
  một bước ngay, tính từ bề rộng thật. Áp dụng như nhau cho phím, kéo mép cột, và lần xếp chồng dùng r đã lưu.
- **Hiệu ứng khi chia lại** (phím hoặc kéo mép): như 4.3 — đặt kích thước cuối 1 lần, chỉ trượt vị trí (không co giãn
  dần kích thước; chủ sản phẩm chốt 2026-11-26). Cột hẹp lại → cột đổi khung trước (đọc lại bề rộng thật), rồi phần
  chồng trượt vào chỗ trống. Giảm chuyển động → đặt thẳng khung cuối.
- **Kéo mép cột** (cách dùng chính): kéo mép trong của cửa sổ trong cột → trong lúc kéo CmdPocket không làm gì
  (không giành cửa sổ với người dùng); thả chuột và ngừng ~0.18 s → độ lệch bề rộng cửa sổ vừa kéo cộng vào bề rộng
  cột, ra r, phần chồng xếp lại theo r, r được lưu. Kéo quá mức tối thiểu → sau khi thả cột bật về 15 % (hoặc mức tối thiểu của app nếu rộng hơn).
  Kéo mép ngoài (cột rời mép màn hình) → lấy bề rộng mới, cột dời lại sát mép.
- **Bố cục còn "sống"** khi: là lần xếp chồng gần nhất có cột dọc, các cửa sổ chồng ngang còn đúng khung đã xếp
  (sai lệch ≤ 3 pt) và cột còn trên cùng màn hình. Kiểm tra lười, chỉ khi có thao tác trên cột hoặc bấm phím.
  Hết sống (người dùng dời cửa sổ chồng, đóng cửa sổ cột, kéo cột sang màn khác, chỉ dời cột bằng thanh tiêu đề,
  đổi màn hình, hay bất kỳ phím chia/xếp/đổi chỗ nào khác) → thôi theo dõi, không làm gì; xếp chồng lại (⌃⌥[ / ⌃⌥])
  để có bố cục sống mới.
- **Không có cửa sổ dọc** (hoặc toàn cửa sổ dọc) hay bố cục đã hết sống → ⌃⌥= / ⌃⌥- **không làm gì**
  (áp cho "cửa sổ trước vs phần còn lại" bị loại: đã có ⌃⌥←/→ và dễ gây bất ngờ).
- Lần xếp chồng sau, cửa sổ còn nằm đúng chỗ lần trước đặt giữ vai trò cũ (cột rộng 65 % trông như cửa sổ ngang,
  cửa sổ chồng bị ép hẹp trông như cửa sổ dọc — vẫn không đổi phe).
- Chi phí: chỉ theo dõi cửa sổ trong cột, chỉ khi bố cục sống; nghỉ = 0 % CPU, không timer.

## 5. Module 2 — Chuyển cửa sổ (AltTab)

- Giữ **⌘** (hoặc **⌥**) và bấm **Tab** → HUD giữa màn hình liệt kê **cửa sổ** (không phải app) theo thứ tự
  dùng gần nhất (MRU), gồm mọi app; cửa sổ đang thu nhỏ được đánh dấu và vẫn chọn được.
- Bấm Tab tiếp = chọn kế; ⇧Tab hoặc ← = lùi; → = tới. Thả phím giữ → focus cửa sổ đã chọn (đưa lên trước,
  bỏ thu nhỏ nếu cần, kích hoạt app). **Esc** huỷ. Bấm ⌘Tab nhanh rồi thả = về cửa sổ trước đó.
- HUD hiện ngay với icon app + tiêu đề cửa sổ; **thumbnail** chụp nền và điền vào sau, không bao giờ làm chậm lần hiện đầu.
- Theo dõi MRU bằng thông báo kích hoạt app/focus cửa sổ (sự kiện), không polling.
- Tuỳ chọn: dùng cả ⌘Tab thay trình chuyển của hệ thống (mặc định tắt; ⌥Tab luôn bật) — khi tắt module, ⌘Tab về lại hệ thống.
- Tuỳ chọn: **chỉ cửa sổ trên màn hình hiện tại** (mặc định tắt) — màn hình đang có con trỏ chuột (không xác định được thì
  màn hình chứa cửa sổ trước nhất). HUD luôn hiện trên màn hình có chuột, dù bật hay tắt tuỳ chọn. Cửa sổ thu nhỏ/ngoài màn hình tính theo khung cuối cùng của nó.
- **Vuốt 3 ngón** (tuỳ chọn, mặc định tắt): vuốt ngang 3 ngón trên trackpad mở HUD (phải = tới, trái = lùi),
  vuốt tiếp mỗi bước = chọn kế/trước, nhấc ngón (số ngón ≠ 3) = chuyển tới cửa sổ đã chọn. Tap gesture chỉ
  **nghe** (không chặn sự kiện). Gợi ý người dùng đổi cử chỉ 3 ngón của macOS sang 4 ngón để tránh trùng.
  - Khi vuốt, thứ tự cửa sổ **cố định** (không theo dùng gần nhất): mỗi cửa sổ giữ vị trí lần đầu nó xuất hiện,
    cửa sổ mới thêm vào cuối, đổi focus không làm đảo chỗ. Lựa chọn bắt đầu từ cửa sổ đang focus rồi đi một bước
    theo hướng vuốt. Tới đầu/cuối danh sách thì **dừng lại**, không quay vòng.
  - ⌘Tab / ⌥Tab giữ thứ tự dùng gần nhất và quay vòng (bấm nhanh = về cửa sổ trước đó).

## 6. Module 3 — Cắt/dán Finder

- Chỉ khi **Finder** là app trước nhất và **không** đang sửa văn bản (đổi tên file, ô tìm kiếm):
  - ⌘X trên file/thư mục đang chọn = đánh dấu "cắt" (Finder vốn không có cắt file).
  - ⌘V trong thư mục đích = **di chuyển** các mục đã cắt vào đây (tương đương ⌥⌘V của Finder).
- Hiện toast nhỏ "Đã cắt N mục" / "Đã chuyển N mục". Huỷ trạng thái cắt khi copy thứ khác.
- Mọi app khác và mọi ô văn bản: ⌘X/⌘V giữ nguyên hành vi gốc.

## 7. Module 4 — Chụp màn hình

Luồng (kiểu bấm-là-kéo, không bao giờ hiện preview sau khi chụp):
1. Phím mặc định **⌘⇧1** (đổi được). Chụp tức thì **toàn bộ màn hình đang có con trỏ** (ScreenCaptureKit),
   phủ overlay tối mờ lên đúng màn đó; con trỏ chữ thập.
2. Kéo chuột chọn vùng; hiện kích thước (W×H) cạnh vùng. Kéo lại/kéo cạnh/kéo góc để chỉnh; giữ **Space** để dời
   cả vùng. **Tab** chuyển sang màn hình kế khi có nhiều màn.
3. Thanh công cụ cạnh vùng: bút vẽ, mũi tên, khung chữ nhật, chữ (gõ tiếng Việt Telex/VNI qua IME hệ thống
   phải chạy đúng), **làm mờ/pixel hoá**, bảng màu, cỡ nét. **⌘Z** hoàn tác từng thao tác.
4. Kết thúc:
   - **⌘C** (hoặc nút Copy, hoặc double-click vùng): copy ảnh vào clipboard **chỉ ở dạng PNG** (không TIFF),
     phát âm thanh nhẹ, **đóng overlay ngay**.
   - **⌘S**: lưu `~/Downloads/Screenshots/Screenshot_yyyy-MM-dd_HH.mm.ss.png` **và** copy, đóng ngay.
   - **Esc**: huỷ.
- **Cỡ ảnh khi copy/lưu:** tuỳ chọn "1x (nhẹ, hợp gửi mạng xã hội)" — **mặc định** — hoặc "Gốc Retina".
  1x = kích thước điểm của vùng chọn (nhẹ ~4 lần trên màn Retina).
- Ảnh chú thích phải khớp pixel với vùng chọn; bản Gốc giữ độ nét Retina.
- Chưa có quyền Screen Recording → không hiện overlay, mở hướng dẫn cấp quyền.

## 8. Module 5 — Giữ máy thức

- **Chống sleep màn:** công tắc giữ màn hình sáng (power assertion chống idle display sleep). Bật = giữ đến khi
  tắt, không có tuỳ chọn thời hạn (chủ sản phẩm chốt 2026-11-24). Tắt app = nhả assertion.
- **Gập máy vẫn chạy:** công tắc giữ máy **không ngủ khi gập nắp**, kể cả không cắm màn ngoài (màn hình vẫn tắt).
  - Gập nắp khi không có màn ngoài → app cho màn hình ngủ (màn tích hợp tắt, máy vẫn chạy); mở nắp → màn sáng lại
    như trước. Có màn ngoài → macOS tự tắt màn tích hợp (clamshell), app không can thiệp. Đang bật "Giữ màn hình
    sáng" thì gập nắp vẫn tắt màn tích hợp; mở nắp ra màn tiếp tục được giữ sáng. Chỉ theo dõi nắp khi chế độ này
    đang bật (sự kiện IOKit, không polling).
  - Cần quyền root → một **privileged helper** cài qua `SMAppService` (người dùng duyệt 1 lần trong System
    Settings), helper chỉ nhận đúng lệnh bật/tắt này, kiểm tra caller là CmdPocket đã ký.
  - Thoát app → tắt đồng bộ trước khi thoát. Nếu lúc thoát **sạch** (Thoát, cập nhật/cài lại, đăng xuất) công tắc
    đang bật → lần mở sau tự bật lại (nếu trình trợ giúp cần cho phép lại thì menu hiện dòng cho phép). App crash khi
    đang bật → lần mở sau tự tắt và để tắt (chủ sản phẩm chốt 2026-11-26, thay cho "không nhớ qua lần mở app").
  - Cảnh báo trong UI: máy vẫn toả nhiệt khi gập, đừng bỏ vào balo.
- Hai công tắc độc lập; trạng thái hiện cả trên icon menu bar (biến thể icon khi đang giữ thức).

## 9. Kiểm thử & bàn giao

- Unit test cho logic thuần: hình học chia cửa sổ/xếp chồng/đổi chỗ, khôi phục khung, chuyển màn,
  bảng tra phím tắt + phát hiện trùng, bộ nhận diện vuốt, tính vùng chụp/scale 1x.
- Script đo hiệu năng (CPU/RSS khi nghỉ, thời gian khởi động) → `docs/PERF.md`.
- Checklist kiểm thử tay cho từng module trong `docs/TESTING.md`.
- README tiếng Việt: build, cài, cấp quyền, tạo identity ký.
