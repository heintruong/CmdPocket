# CmdPocket — Checklist kiểm thử tay (v1)

Những gì unit test (`scripts/test.sh`) và `scripts/perf.sh` không kiểm được: cần người, phần cứng thật, app thật.
Hành vi chuẩn nằm ở `SPEC.md`, chữ hiển thị ở `UI.md`.

## Chuẩn bị

- [ ] **Thoát HyperMac** (và mọi app khác bắt ⌘Tab, ⌃⌥ + mũi tên, ⌘X/⌘V trong Finder, ⌘⇧1) trước khi test:
      nó giữ cùng phím tắt, nên kết quả sẽ lẫn hành vi của hai app.
- [ ] Đã tạo identity ký (`scripts/setup-signing-identity.sh`), `./build.sh` không in cảnh báo AD-HOC.
- [ ] Mở `/Applications/CmdPocket.app`, cấp Trợ năng + Ghi màn hình, bật "Ghi log chẩn đoán" (Cài đặt › Chung).
- [ ] Sau khi test: `scripts/perf.sh latency` để xem độ trễ đã ghi trong log.

## Chung

- [ ] Lần mở đầu tiên (xoá `defaults delete com.heintruong.cmdpocket` trước): menu tự mở một lần dưới icon, có dòng chào và các hàng "Cần quyền …" (hàng đầu được chọn sẵn).
- [ ] Menu mở tức thì dưới icon, trông như menu Wi-Fi (không có thẻ nền xám); chỉ có mục của module đang bật (Finder không có mục);
      Esc / bấm ra ngoài đóng; ↑/↓ chọn, Return chạy; bấm hàng công tắc thì đổi trạng thái và menu vẫn mở; ⌘, mở Cài đặt, ⌘Q thoát.
      Thử cả giao diện Sáng/Tối.
- [ ] Thu hồi Trợ năng → menu có hàng "Cần quyền Trợ năng" dưới tiêu đề; bấm (hoặc Return) mở đúng trang.
      Cấp lại rồi quay về app → hàng biến mất ở lần mở menu sau.
- [ ] Cài đặt: 6 tab, cao vừa nội dung từng tab, chữ tiếng Việt đủ dấu, không bị cắt; thử cả giao diện Sáng/Tối.
- [ ] Ngôn ngữ hệ thống tiếng Anh (đặt English lên đầu, mở lại app) → toàn bộ chữ tiếng Anh.
- [ ] **Quyền giữ qua các lần build** (chỉ khi đã có identity): cấp quyền, `./build.sh` hai lần liên tiếp →
      phím tắt và chụp màn hình vẫn chạy, không phải cấp lại. Bản ad-hoc thì sẽ mất quyền (biết trước).

## Phím tắt (Cài đặt › Phím tắt)

- [ ] Bấm ô phím → "Nhấn tổ hợp phím…"; bấm tổ hợp mới → lưu, chạy ngay; phím cũ trả lại cho hệ thống.
- [ ] Trong lúc ghi, bấm một phím tắt đang có (vd. ⌘⇧1) → không kích hoạt hành động đó.
- [ ] **Esc** → huỷ, giữ phím cũ. **⌫ / ⌦** → bỏ gán ("—"). Bấm chỗ khác → huỷ.
- [ ] Chỉ ⇧ + phím hoặc phím trơn → báo "Cần có ⌘, ⌃ hoặc ⌥", vẫn đang ghi. F1–F20 đơn lẻ được chấp nhận.
- [ ] Tổ hợp đã dùng (vd. ⌃⌥C, ⌘Tab, ⌘X) → báo "Đã dùng cho “…”", không lưu.
- [ ] Nút ↺ chỉ hiện khi khác mặc định; bấm → về mặc định. Nếu mặc định đang bị hành động khác giữ → báo
      "Phím mặc định … đang dùng cho “…”".
- [ ] "Khôi phục mặc định" → hộp xác nhận → mọi phím về mặc định.
- [ ] Module tắt: tiêu đề nhóm có "(đang tắt)", vẫn sửa được; phím tắt của nó đi thẳng tới app đang dùng.

## 1. Cửa sổ

- [ ] ⌃⌥ ←/→/↑/↓, ⌃⌥↩, ⌃⌥C, ⌃⌥U/I/J/K, ⌃⌥⌫ trên **Finder, Safari, Chrome, một app Electron (VS Code/Slack),
      Terminal**: khung đúng ngay, không nhảy hai lần; khôi phục về đúng khung trước lần chia đầu.
- [ ] Cửa sổ có kích thước tối thiểu (vd. Cài đặt hệ thống) không vỡ bố cục; app treo không làm CmdPocket treo.
- [ ] **2+ màn hình**: ⌥⌘→ / ⌥⌘← chuyển màn; "Giữ nguyên kích thước" và "Co giãn theo tỉ lệ" đều đúng;
      cửa sổ đang nửa/góc/phóng to giữ bố cục trên màn đích; màn khác độ phân giải/scale; rút màn ngoài rồi ⌃⌥⌫
      → cửa sổ về màn gần nhất.
- [ ] ⌃⌥[ / ⌃⌥] với 3–6 cửa sổ của nhiều app (Finder, Safari, Chrome, Electron, Terminal): cascade đúng thứ tự,
      cửa sổ sau lộ một dải; có cửa sổ dọc (vd. trình giả lập điện thoại) → dồn sát phải; hàng trong menu chạy
      với app đang đứng trước khi mở menu (menu đóng trước rồi mới xếp).
- [ ] Màn lớn (rộng hơn 1440 pt): ⌃⌥[ / ⌃⌥] → cửa sổ không quá kích thước tối đa, chồng trải từ góc này tới góc đối diện.
      Cài đặt › Cửa sổ › Xếp chồng: đổi chiều rộng/cao tối đa và mép ngang/dọc → lần xếp kế tiếp theo giá trị mới.
- [ ] Cột dọc (SPEC 4.5): sau ⌃⌥[ có trình giả lập điện thoại → ⌃⌥= / ⌃⌥- đổi bề rộng cột, phần chồng trượt theo;
      kéo mép trái cột → thả chuột mới xếp lại; dời một cửa sổ chồng rồi kéo cột → không xếp lại.
- [ ] ⌃⌥⇧↑ / ⌃⌥⇧↓ trong chồng: đổi chỗ đúng hàng xóm theo vị trí, cửa sổ đang focus giữ focus; không có hàng xóm → không làm gì.
- [ ] Hiệu ứng trượt mượt (~0.2 s); bật **Giảm chuyển động** (Trợ năng › Màn hình) → đặt thẳng, không trượt.

## 2. Chuyển cửa sổ

- [ ] ⌘Tab: HUD hiện ngay với icon + tiêu đề, ảnh thu nhỏ điền sau; Tab/⇧Tab/←/→ chọn; thả ⌘ → cửa sổ đó lên trước;
      Esc huỷ; ⌘Tab nhanh → về cửa sổ trước. Cửa sổ thu nhỏ có dấu ⊖ và mở lại được.
- [ ] **Trình chuyển của macOS (Dock) không hiện chớp** khi bấm ⌘Tab — kiểm khi HyperMac **không** chạy.
- [ ] Chọn "⌥Tab" trong tab Chuyển cửa sổ → ⌥Tab mở HUD, ⌘Tab về trình chuyển của macOS. Tắt module → ⌘Tab của macOS.
- [ ] 20+ cửa sổ, nhiều màn hình: HUD nằm giữa màn có con trỏ, cỡ thẻ nhỏ dần, cuộn giữ thẻ đang chọn trong khung.
- [ ] **Vuốt 3 ngón trên trackpad thật** (bật "Vuốt 3 ngón"): vuốt phải/trái mở HUD và chọn tới/lùi, nhấc ngón → chuyển.
- [ ] Đổi cử chỉ 3 ngón của macOS sang 4 ngón (Bàn di chuột › Cử chỉ khác, nút "Mở cài đặt Bàn di chuột") →
      vuốt 3 ngón không còn đổi Space/mở Mission Control cùng lúc. Để 3 ngón → ghi lại xung đột thấy được.
- [ ] Tắt "Vuốt 3 ngón" → vuốt không còn tác dụng (tap cử chỉ đã gỡ).

## 3. Finder

- [ ] Chọn vài file, ⌘X → toast "Đã cắt N mục".
- [ ] Sang thư mục khác, ⌘V → file được **chuyển** (không phải chép), toast "Đã chuyển N mục".
- [ ] Copy thứ khác sau ⌘X → ⌘V trong Finder là dán bình thường; dòng đang giữ biến mất.
- [ ] Đang đổi tên file / gõ ô tìm kiếm Finder: ⌘X/⌘V cắt/dán chữ như bình thường.
- [ ] Ở app khác (TextEdit, Safari): ⌘X/⌘V không đổi hành vi.
- [ ] Chuyển vào thư mục không có quyền ghi / ổ chỉ đọc → toast "Không chuyển được N mục".

## 4. Chụp màn hình

- [ ] ⌘⇧1 → overlay tối trên màn có con trỏ ngay; kéo chọn vùng, kích thước W×H hiện cạnh vùng; kéo cạnh/góc,
      giữ Space để dời; Tab sang màn kế (khi có 2+ màn).
- [ ] Công cụ bút, mũi tên, khung, chữ, làm mờ; 6 màu; 3 cỡ nét (cả ba chấm đều nhìn rõ trên thanh công cụ); ⌘Z từng bước.
- [ ] **Gõ tiếng Việt Telex và VNI** trong công cụ chữ: "Tiếng Việt có dấu" hiện đúng khi gõ (gạch chân IME) và
      sau khi Enter; ⇧Enter xuống dòng; Esc chỉ huỷ ô chữ; ⌘C/⌘S khi đang gõ thì chốt chữ trước.
- [ ] ⌘C / nút Copy / double-click → âm thanh, overlay đóng, dán vào app khác ra PNG đúng vùng (1x mặc định; Gốc Retina sắc nét gấp đôi).
- [ ] ⌘S → `~/Downloads/Screenshots/Screenshot_yyyy-MM-dd_HH.mm.ss.png` + đã copy. Esc → huỷ.
- [ ] **Chưa có quyền Ghi màn hình** (thu hồi trong Cài đặt hệ thống): ⌘⇧1 → không có overlay, menu tự mở với
      hàng "Cần quyền Ghi màn hình" ở đầu; hàng "Chụp vùng màn hình" bị mờ; HUD ⌘Tab chỉ có icon + dòng "Chưa có quyền Ghi màn hình…".
      Cấp lại (có thể cần mở lại app) → chụp được.

## 5. Giữ máy thức

- [ ] "Giữ màn hình sáng" bật → icon menu bar đổi sang `⌘` trong vòng tròn; để máy nghỉ quá thời gian tắt màn → màn vẫn sáng.
      `pmset -g assertions | grep -i CmdPocket` có assertion; tắt công tắc hoặc thoát app → assertion mất.
- [ ] **Helper gập máy, lần đầu**: bật "Gập máy vẫn chạy" → dòng cam "macOS cần bạn cho phép…" + nút mở
      **Cài đặt hệ thống › Cài đặt chung › Mục đăng nhập** → trong "Cho phép chạy nền" bật CmdPocket → quay lại app,
      bật công tắc lần nữa → bật được (có vòng xoay nhỏ khi đang gọi helper).
- [ ] Đang bật: `pmset -g | grep -i sleepdisabled` → `SleepDisabled 1`. Tắt công tắc → `SleepDisabled 0`.
- [ ] Bật rồi **thoát app** (⌘Q) → `SleepDisabled 0`. Bật rồi `kill -9` app → helper tự nhả; mở lại app → công tắc tắt, `SleepDisabled 0`.
- [ ] **Gập nắp thật**, không cắm màn ngoài, đang tải file hoặc chạy nhạc: máy không ngủ, mở nắp thấy việc vẫn chạy.
      Tắt chế độ rồi gập → máy ngủ bình thường.
- [ ] Bản build ad-hoc (chưa có identity): công tắc gập máy bị tắt, dòng "Bản build chưa ký…".
- [ ] Mở lại app → "Gập máy vẫn chạy" luôn ở trạng thái tắt.

## 6. Mã 2FA

- [ ] Menu › Mã 2FA chỉ có "Hiện mã…" và "Thêm mã…". "Thêm mã…" → hộp chọn 3 cách (ảnh QR / camera / dán link), Huỷ hoặc Esc → không làm gì.
- [ ] "Thêm mã…" › "Từ ảnh QR…" → chọn ảnh chụp màn hình "Xuất tài khoản" của Google Authenticator (chọn nhiều ảnh nếu có nhiều mã QR)
      → toast "Đã thêm N tài khoản"; "Hiện mã…" → Touch ID → cửa sổ "Mã 2FA" riêng, mỗi tài khoản có mã + số giây, chạy từng giây; mã trùng với điện thoại.
- [ ] "Thêm mã…" › "Quét bằng camera…": lần đầu hỏi quyền Camera; đưa từng mã QR xuất từ Google Authenticator → dòng trạng thái đếm số tài khoản đã thêm.
      Quét lại cùng mã → không thêm trùng. Đóng cửa sổ → đèn camera tắt.
- [ ] Nháy đúp một tài khoản trong cửa sổ (hoặc chuột phải › Chép mã) → chép mã (toast), dán được; 30 giây sau clipboard bị xoá.
- [ ] Sau 90 giây, nút "Khoá", hoặc khoá màn hình / cho máy ngủ → cửa sổ "Mã 2FA" tự đóng; "Hiện mã…" bấm → hộp Touch ID; Huỷ → không báo lỗi, vẫn khoá.
- [ ] Trong cửa sổ: ⌘-bấm / ⇧-bấm / ⌘A chọn nhiều → nút "Xoá (N)" (hoặc phím Delete, chuột phải › Xoá…) → hộp xác nhận liệt kê
      các tài khoản → Xoá → toast "Đã xoá N tài khoản", danh sách cập nhật; Huỷ → không đổi gì.
      Để kho tự khoá (90 giây) trong lúc hộp xác nhận đang mở rồi bấm Xoá → hỏi Touch ID lại, các tài khoản khác vẫn còn.
- [ ] Sau khi nhập xong: xoá ảnh chụp QR (cả trong "Đã xoá gần đây").
