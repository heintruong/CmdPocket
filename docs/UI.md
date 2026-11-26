# CmdPocket — UI spec (v1)

Behaviour lives in `SPEC.md`; this file only says what the user **sees**: layout, states, copy.
Wireframes are in Vietnamese (primary). Every string has a key; vi/en pairs are in §11.
Language = first of the system's preferred languages: `vi*` → Vietnamese, anything else → English.

## 0. Ground rules (cost first)

- Native controls only (SwiftUI `Toggle`, `Picker`, `Button`, `Form`; AppKit panels). System font
  everywhere (SF Pro / SF Mono digits via `.monospacedDigit()`). No custom fonts, no images except SF Symbols
  and app icons from `NSWorkspace`.
- Every SF Symbol below exists on macOS 14. Menu bar images are template images.
- **No animation anywhere** except the window slide owned by SPEC §4.3. Popover `animates = false`;
  panels `animationBehavior = .none`; nothing fades. No `TimelineView`, no `Timer` driven by UI.
- One material per surface, never nested. No per-row shadows. Only window-level shadows.
- Views are created on show and released on close (popover content, HUD, overlay, settings window).
- Text styles used (macOS sizes): `.headline` 13 semibold, `.body` 13, `.callout` 12, `.footnote` 10.
- Colours: system semantic colours only (`.secondary`, `.orange` for warnings, `.red` for errors,
  accent for selection). Exception: screenshot palette (§6), which is baked into images so uses fixed sRGB.

## 1. Menu bar icon

| State | Symbol | Accessibility label |
|---|---|---|
| Normal | `command` | `menubar.a11y` "CmdPocket" |
| Keeping awake (display-awake **or** lid-closed mode on) | `command.circle.fill` | `menubar.a11y.awake` |

- Template image, `NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)`.
- Swapped only on state-change events (toggle, helper result). Never polled.
- Left click toggles the popover. No right-click menu (Thoát lives in the popover footer).

## 2. Popover

`NSPopover`, behaviour `.transient`, `animates = false`, width **320 pt**, height = content
(cap 640 pt; if taller the card stack scrolls, header/footer stay). Default popover material; cards add
**no** material, only a fill.

Layout: outer padding 12. Header → [permission card] → module cards → footer. Card spacing 8.
Card = `RoundedRectangle(8)` filled `.quaternary`, inner padding 10, row spacing 6.
Card title row: symbol (`.callout`, `.secondary`) + name (`.callout` semibold).
Hints/status lines: `.callout`, `.secondary`. Warning lines: `.callout`, `.orange`, leading symbol
`exclamationmark.triangle.fill`. Error lines: `.callout`, `.red`.

```
┌────────────────────────────────────────┐ 320 pt
│ CmdPocket                ⚠ Thiếu quyền │ header: .headline; badge only if a needed permission is missing
├────────────────────────────────────────┤
│ ┌ ⚠ Cần cấp quyền ───────────────────┐ │ §3, only when something is missing
│ └────────────────────────────────────┘ │
│ ┌ ▥ Cửa sổ ──────────────────────────┐ │
│ │ [↘ Xếp từ trên trái] [↖ Xếp từ dưới phải]
│ │ ⌃⌥[ · ⌃⌥]   ⌃⌥ + mũi tên: chia nửa  │ │
│ └────────────────────────────────────┘ │
│ ┌ ⧉ Chuyển cửa sổ ───────────────────┐ │
│ │ Mở bằng ⌘Tab                        │ │
│ │ Vuốt 3 ngón                    [○ ] │ │
│ └────────────────────────────────────┘ │
│ ┌ ⌖ Chụp màn hình ───────────────────┐ │
│ │ [Chụp vùng màn hình]          ⌘⇧1   │ │
│ │ Cỡ ảnh   [ 1x | Gốc Retina ]        │ │
│ └────────────────────────────────────┘ │
│ ┌ ✂ Finder ──────────────────────────┐ │
│ │ ⌘X cắt · ⌘V chuyển vào thư mục đang mở │
│ └────────────────────────────────────┘ │
│ ┌ ☀ Giữ máy thức ────────────────────┐ │
│ │ Giữ màn hình sáng              [ ●] │ │
│ │ Gập máy vẫn chạy               [○ ] │ │
│ │ 🔥 Máy vẫn toả nhiệt khi gập — đừng bỏ vào balo.
│ └────────────────────────────────────┘ │
├────────────────────────────────────────┤
│ Cài đặt…  ⌘,                  Thoát ⌘Q │ footer: plain borderless buttons, .body
└────────────────────────────────────────┘
```

Header badge (`popover.badge.missing`): capsule, `exclamationmark.triangle.fill` + text, `.footnote`
semibold, `.orange` on `.orange.opacity(0.15)`. Not clickable (the card below has the buttons).
Only **enabled** modules get a card, in the order above (M1, M2, M4, M3, M5). No modules enabled → one line `popover.noModules` + button `popover.openSettings`.

Shortcut glyphs shown anywhere in the popover are read from the **current** bindings; an unbound action
is simply omitted from hint lines. Glyph order is Apple's: ⌃⌥⇧⌘ then key.

Actions that target "the frontmost window" (cascade) close the popover first, then run against the app
that was frontmost **before** the popover opened. "Chụp vùng màn hình" closes the popover, then starts
capture so the popover is never in the frozen image.

### 2.1 Card states

| Card | Normal | Needs permission | Other |
|---|---|---|---|
| **Cửa sổ** (`rectangle.split.2x1`) | Two equal-width `.bordered` buttons: `arrow.down.right` + `win.cascadeTL.short`, `arrow.up.left` + `win.cascadeBR.short`; tooltip = full action name + shortcut. Hint line `win.hint` built from bindings. | Buttons disabled; hint replaced by warning `perm.needAX`. | — |
| **Chuyển cửa sổ** (`rectangle.on.rectangle`) | Status `alttab.status` ("Mở bằng ⌘Tab"/"⌥Tab"). Toggle row `alttab.swipe`. When swipe on: second status line `alttab.swipeOn`. Toggle row `alttab.currentDisplay`. | Status → `perm.needAX`; toggle disabled. | Screen Recording missing (optional for this module): extra `.secondary` line `alttab.noThumbs`. |
| **Chụp màn hình** (`camera.viewfinder`) | `.borderedProminent` button `cap.button`, current shortcut right-aligned `.secondary`. Row `cap.size` + segmented `Picker` `cap.size.1x` / `cap.size.retina` (same setting as Settings). | Button disabled; warning `perm.needSR` (or `perm.needAX` if that's what's missing; SR wins if both). | — |
| **Finder** (`scissors`) | Status `finder.status`. If items are currently cut: second line `finder.pending` (count read on popover open). | Status → `perm.needAX`. | — |
| **Giữ máy thức** (`sun.max`) | See §2.2. | (needs no TCC permission) | Helper states §8. |

### 2.2 Giữ máy thức card

- Toggle `awake.display`: on = until turned off. No duration picker, no remaining-time line
  (owner decision 2026-11-24).
- Toggle `awake.lid`. Heat warning line `awake.lid.warn` with `flame.fill` is **always** shown under it:
  `.secondary` when off, `.orange` when on.
- Helper not ready → the lid toggle is replaced/annotated per §8.

## 3. Permission card

Two permissions. Status is read when the popover opens, when Settings opens, and on
`NSApplication.didBecomeActiveNotification` (user returning from System Settings). Never polled.

| Permission | Needed by | Pane opened by its button |
|---|---|---|
| Trợ năng / Accessibility | M1, M2, M3, all global shortcuts (M4 hotkey too) | `x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility` |
| Ghi màn hình / Screen Recording | M4 (required), M2 thumbnails (optional) | `x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture` |

**In the popover** (top, under header): shown only if Accessibility is missing while any of M1–M4 is on,
or Screen Recording is missing while M4 is on. Lists **only the missing** rows. Card fill `.orange.opacity(0.12)`.

```
┌ ⚠ Cần cấp quyền ────────────────────────┐   title: perm.card.title, .callout semibold
│ Trợ năng                    [Mở Cài đặt] │   name .body; button .bordered .small
│ Cho phím tắt, chia cửa sổ và Finder.     │   perm.ax.why, .callout .secondary
│ Ghi màn hình                [Mở Cài đặt] │
│ Cho chụp màn hình và ảnh thu nhỏ cửa sổ. │   perm.sr.why
│ Có thể cần mở lại CmdPocket sau khi cấp. │   perm.sr.relaunch, .footnote .secondary
└──────────────────────────────────────────┘
```

**In Settings › Chung** (always, both rows): each row = status symbol (`checkmark.circle.fill` green /
`exclamationmark.triangle.fill` orange) + name + status text (`perm.granted` / `perm.missing`) +
explanation + `perm.open` button (button shown only when missing). Screen Recording row adds
`perm.sr.optionalNote` when M4 is off.

Accessibility button: open the pane directly (do **not** use the system prompt dialog; one path only).

## 4. Settings window

**Toolbar tabs** (SwiftUI `Settings` scene with `TabView`, or `NSTabViewController` `.toolbar` style):
the standard macOS Settings pattern, 6 fixed panes, cheaper and more familiar than a sidebar split view.
Width fixed **600 pt**, height fits the tab (cap 560, then the `Form` scrolls). Each tab is a
`Form` with `.formStyle(.grouped)`. Window title = tab name. Opening it activates the app
(`LSUIElement` app). Closing releases the views.

Tabs (symbol / key): Chung `gearshape` / `tab.general` · Cửa sổ `rectangle.split.2x1` / `mod.win` ·
Chuyển cửa sổ `rectangle.on.rectangle` / `mod.alttab` · Chụp màn hình `camera.viewfinder` / `mod.cap` ·
Giữ máy thức `sun.max` / `mod.awake` · Phím tắt `keyboard` / `tab.shortcuts`.
**No Finder tab**: M3 has no options; its on/off is in Chung.

Every module tab starts with a section holding the module's own on/off toggle (`settings.moduleOn`, same
value as in Chung). When off, the rest of the tab is `.disabled(true)` (system greying).

### 4.1 Chung

```
┌─[⚙ Chung][▥ Cửa sổ][⧉ Chuyển cửa sổ][⌖ Chụp màn hình][☀ Giữ máy thức][⌨ Phím tắt]─┐
│ Module                                                                           │
│  ▥ Cửa sổ                                                                  [ ●]  │
│    Chia nửa, góc, phóng to và xếp chồng cửa sổ bằng phím tắt.                    │
│  ⧉ Chuyển cửa sổ   …                                                       [ ●]  │
│  ⌖ Chụp màn hình   …                                                       [ ●]  │
│  ✂ Finder          …                                                       [ ●]  │
│  ☀ Giữ máy thức    …                                                       [ ●]  │
│ Quyền                                                                            │
│  ✓ Trợ năng      Đã cấp                                                          │
│  ⚠ Ghi màn hình  Chưa cấp                                        [Mở Cài đặt]    │
│    Cho chụp màn hình và ảnh thu nhỏ cửa sổ.                                      │
│ Chẩn đoán                                                                        │
│  Ghi log chẩn đoán                                                         [○ ]  │
│  Lưu tại ~/Library/Logs/CmdPocket                            [Mở thư mục log]    │
│                                                    CmdPocket 1.0 (42)            │
└──────────────────────────────────────────────────────────────────────────────────┘
```

Module row: `Toggle` (switch style) whose label is symbol + name (`.body`) with the description
(`mod.*.desc`) as a second `.callout .secondary` line. "Mở thư mục log" creates the folder if missing,
then reveals it. Version line `.footnote .secondary`, trailing.
**Launch at login: out of v1** (not in SPEC). If wanted later it is one `SMAppService.mainApp` toggle at
the top of Chung, key `general.launchAtLogin`.

### 4.2 Cửa sổ (M1)

- Section `win.moveMode.title`: radio `Picker` — `win.moveMode.keep` (default) / `win.moveMode.scale`.
  Footer `.secondary`: `win.moveMode.note`.
- Section with two compact rows (cascade cluster, SPEC 4.2): `win.cascadeMinWidth` (400–2000 pt, step 50,
  default 800) and `win.cascadePeek` (24–200 pt, step 8, default 64); each = label, value `"%d pt"` (monospaced
  digits), small `Stepper`. Read on every cascade.
- Footer line `win.reduceMotion.note` (slide is skipped when Reduce Motion is on), then `win.column.note`
  (how to re-split the portrait column, SPEC 4.5).
- Row button `settings.editShortcuts` → switches to Phím tắt tab.

### 4.3 Chuyển cửa sổ (M2)

- Radio `Picker` `alttab.trigger.title`: `alttab.trigger.cmd` (default; replaces macOS ⌘Tab) /
  `alttab.trigger.opt` (macOS ⌘Tab untouched). One control instead of "replace system ⌘Tab" + "trigger
  key": the two settings only make sense together.
- Toggle `alttab.currentDisplay` (same section, under the picker; default off): the HUD lists only windows
  whose centre is on the current display (the display under the mouse pointer; if it can't be resolved, the frontmost window's display) and appears there.
  Minimised/off-screen windows count by their last known frame.
- Toggle `alttab.swipe` with description `alttab.swipe.desc`.
- Below it, a hint box (shown always, `.secondary`, `info.circle`): `alttab.swipe.hint` +
  button `alttab.openTrackpad` → `x-apple.systempreferences:com.apple.Trackpad-Settings.extension`.
- If Screen Recording missing: `.secondary` line `alttab.noThumbs`.

### 4.4 Chụp màn hình (M4)

- Radio `cap.size.title`: `cap.size.1x.long` (default) / `cap.size.retina.long`.
- Row `cap.folder.title`: path `~/Downloads/Screenshots` (`.body`, `.textSelection(.enabled)`, fixed,
  not editable) + button `cap.folder.reveal` (creates the folder if missing, then reveals it).
- Row: `cap.button` with current shortcut glyphs + `settings.editShortcuts`.
- If Screen Recording missing: warning `perm.needSR` + `perm.open`.

### 4.5 Giữ máy thức (M5)

Same controls and states as the popover card (§2.2, §8), plus:
- Under the display toggle: `awake.display.desc`.
- Under the lid toggle: `awake.lid.desc`, then the heat warning `awake.lid.warn`.

### 4.6 Phím tắt

```
│ Cửa sổ                                                                      │
│  Nửa trái                                   [ ⌃⌥←        ]                  │
│  Nửa phải                                   [ ⌃⌥→        ]                  │
│  Góc trên trái                              [ ⌃⌥Y        ]  ↺               │ ↺ only when ≠ default
│  Phóng to                                   [ Nhấn tổ hợp phím… ]           │ recording
│                                    Đã dùng cho “Căn giữa”                   │ inline .red .callout
│  …                                                                          │
│ Chụp màn hình                                                               │
│  Chụp vùng màn hình                         [ ⌘⇧1        ]                  │
│ Chuyển cửa sổ (đang tắt)                                                    │ header suffix, rows label .secondary
│  Mở trình chuyển cửa sổ                       ⌘Tab   Đổi ở tab Chuyển cửa sổ │ read-only
│ Finder                                                                      │
│  Cắt                                          ⌘X     Cố định                 │ read-only
│  Chuyển mục đã cắt vào đây                    ⌘V     Cố định                 │ read-only
│                                                      [Khôi phục mặc định]   │
```

- Grouped by module in module order; every global action from SPEC is listed (M1: 19 actions — 4 halves,
  maximize, center, 4 corners, restore, next/prev display, 2 cascades, column wider/narrower (⌃⌥= / ⌃⌥-, SPEC 4.5),
  2 swaps; M4: 1). M5 has no shortcuts.
  ⌘Tab/⌥Tab and Finder ⌘X/⌘V are inherent to their behaviour → read-only rows (no recorder).
- Disabled module: header gets `sc.moduleOff`, labels `.secondary`, recorders **still editable** (so the
  user can free a combo without enabling the module).
- **Recorder field**: bordered button-like field, min width 140, `.body` glyphs (`⌃⌥←`), placeholder
  `sc.none` "—" in `.tertiary` when unbound.
  - Click → recording: accent focus ring, text `sc.recording` "Nhấn tổ hợp phím…". Global shortcut
    handling is paused while recording, so pressing an existing shortcut doesn't fire it.
  - **Esc** cancels (old value back). **⌫ / ⌦** clears to unbound. Clicking elsewhere cancels.
  - Valid = at least one of ⌘ ⌃ ⌥ (⇧ alone not enough), or any F1–F20 alone. Invalid → stays recording,
    inline `.red` `sc.err.modifier`.
  - Combo already used by another action (any module, enabled or not, including ⌘Tab/⌥Tab and ⌘X/⌘V)
    → **not saved**, stays recording, inline `.red` `sc.err.conflict` naming the action.
    Consequence: a persistent conflict state can never exist; no "which one wins" rule needed.
- **Per-row reset** `arrow.counterclockwise` borderless button, visible only when value ≠ default,
  tooltip `sc.reset`. If the default is now taken by another action → no change, inline
  `sc.err.defaultTaken`.
- **Khôi phục mặc định** (`sc.resetAll`) bottom-trailing → alert `sc.resetAll.confirm` with buttons
  `sc.resetAll.do` / `common.cancel`. Resets all rows at once (defaults never conflict).

## 5. AltTab HUD

**Choice: grid of fixed-size cards.** Thumbnails are the module's point, and fixed slots mean the layout
is computed once at show time; thumbnails just swap layer contents later (no relayout, no shift).
A list would be lighter but hides the thumbnails that SPEC already pays for.

- `NSPanel`, `.nonactivatingPanel`, borderless, level `.popUpMenu`, `hasShadow = true` (one shadow),
  no animation. Background `NSVisualEffectView` material `.hudWindow`, state `.active`, corner radius 16.
  (Behind-window blur over a mostly static desktop for a short-lived panel. If Instruments shows
  WindowServer cost, swap to solid `windowBackgroundColor` — layout unchanged.)
- Centered on the screen containing the mouse pointer (visible frame), whether `alttab.currentDisplay` is on or off
  (the current display is the mouse's display).
- Max size: 80% width × 70% height of that visible frame. Padding 16, gap 12.

```
╭──────────────────────────────────────────────────────────────────────╮
│ ┏━━━━━━━━━━━━━━━━┓  ┌────────────────┐  ┌────────────────┐            │
│ ┃                ┃  │                │  │            ⊖   │            │
│ ┃   thumbnail    ┃  │    [icon 48]   │  │   [icon 48]    │            │
│ ┃                ┃  │                │  │                │            │
│ ┗━━━━━━━━━━━━━━━━┛  └────────────────┘  └────────────────┘            │
│ ◧ Safari — Trang…    ◧ Ghi chú           ◧ Xem trước — a.png          │
╰──────────────────────────────────────────────────────────────────────╯
```

- **Card** = thumbnail area (16:10) + 20 pt title row (16 pt app icon + window title, `.callout`, one
  line, truncate tail; empty title → app name). Size tiers by width: **200 / 160 / 120 pt**.
  Pick the largest tier where all cards fit in the max size; columns = as many as fit (max 8), rows wrap,
  HUD hugs content. If even 120 pt doesn't fit: 120 pt and rows scroll to keep the selection visible
  (no scroll bar, no animated scroll).
- **Before thumbnail** (and permanently without Screen Recording): app icon (48 pt; 32 pt in the 120 tier)
  centered on a `.quaternary` rounded rect (radius 6). Thumbnail arrives → replaces it, aspect-fit,
  centered, radius 6. No fade. Request thumbnails at card pixel size (×backing scale), not window size.
- **Selection**: card background accent at 20% opacity + 2.5 pt accent stroke, radius 10. Changes
  instantly. Mouse hover does nothing; clicking a card selects and switches.
- **Minimized window**: badge `minus.circle.fill` (`.secondary`, 14 pt) at the thumbnail's top-right
  corner; title `.secondary`. Tooltip/a11y `alttab.minimized`.
- **Empty state**: small HUD (min 240×72) with `alttab.empty`, `.body` `.secondary`; closes on key release.
- Accessibility: panel role list; each card's label = "{app}, {title}" (+ `alttab.minimized`).

## 6. Screenshot overlay

Borderless window per capture at shielding level on the pointer's screen, showing the frozen image.
Overlay chrome is forced **dark appearance** (`NSAppearance(named: .darkAqua)`) so it reads on any image.

- **Dim**: black 45% everywhere outside the selection (single even-odd path; recomputed only on
  selection change). Before any selection the whole screen is dimmed.
- **Cursor**: crosshair while selecting and outside the selection; inside it: crosshair when a drawing
  tool is active, arrow when none, resize cursors on handles, open hand while Space is held.
- **Selection**: 1 pt white (90%) border; 8 handles, 7×7 pt white squares with 1 pt black (40%) border,
  hidden while a drawing tool is active. Before annotations exist, dragging outside the selection starts a
  new one; after the first annotation it does nothing (no accidental loss).
- **Size label** "{W} × {H}" in the unit that will be exported (1x → points, Gốc Retina → pixels).
  `.footnote` semibold monospaced digits, white on black 70% capsule, padding 3×6.
  Placement: above the selection, left-aligned with its left edge, gap 6. If less than 24 pt above → inside
  the selection, top-left inset 6. Clamp x to the screen. Shown while a selection exists.
- **Toolbar**: appears on mouse-up after a selection exists; hidden during selection drag/resize/move (no
  per-frame relayout). Placement order: (1) below the selection, right-aligned to its right edge, gap 8;
  (2) above, same alignment (size label then moves inside); (3) inside, bottom-right inset 8. Clamp x to
  [8, screenWidth − 8 − barWidth]. Bar = `NSVisualEffectView` `.hudWindow`, radius 10, height 36,
  buttons 28×28, symbols 15 pt; selected tool = accent fill radius 6; dividers 1×20 `.separator`.

```
┌────────────────────────────────────────────────────────────────────────────┐
│ ✎  ↗  ▭  T  ▦ │ ● ● ● ● ● ○ │ ·  •  ● │ ↶ │ ⤓  ⧉  ✕ │
└────────────────────────────────────────────────────────────────────────────┘
  tools          colours        widths   undo  save copy cancel
```

| # | Tool / action | Symbol | Key (when not typing) | Tooltip key |
|---|---|---|---|---|
| 1 | Bút vẽ / Pen | `pencil.tip` | P | `ov.pen` |
| 2 | Mũi tên / Arrow | `arrow.up.right` | A | `ov.arrow` |
| 3 | Khung chữ nhật / Rectangle | `rectangle` | R | `ov.rect` |
| 4 | Chữ / Text | `textformat` | T | `ov.text` |
| 5 | Làm mờ / Pixelate | `checkerboard.rectangle` | B | `ov.blur` |
| — | Colours (6 swatches, 14 pt circles; selected = 2 pt white ring) | — | — | `ov.color.*` |
| — | Stroke widths S/M/L: `circle.fill` drawn at 5/8/11 pt | — | 1 / 2 / 3 | `ov.width.*` |
| — | Hoàn tác / Undo | `arrow.uturn.backward` | ⌘Z | `ov.undo` |
| — | Lưu / Save | `square.and.arrow.down` | ⌘S | `ov.save` |
| — | Copy (accent-tinted, primary) | `doc.on.doc` | ⌘C, or double-click inside selection | `ov.copy` |
| — | Huỷ / Cancel | `xmark` | Esc | `ov.cancel` |

- Tooltip format: "{name} ({key})". Clicking the active tool again deselects it (back to move/resize).
- **Palette** (fixed sRGB, default red): Đỏ `#FF3B30`, Vàng `#FFCC00`, Xanh lá `#34C759`,
  Xanh dương `#007AFF`, Đen `#000000`, Trắng `#FFFFFF`.
- **Widths**: stroke 2 / 4 / 8 pt (default 4); text size 14 / 20 / 28 pt. Pixelate ignores colour and width
  (block 10 px).
- **Text tool**: click inside the selection places a native text field (real `NSTextView`, so IME
  Telex/VNI marked text works) at the click point, system font semibold at the current size/colour,
  no background. **Enter** commits (if IME has marked text, Enter goes to the IME first); ⇧Enter = new line;
  click outside commits; **Esc** cancels only that text; empty text commits nothing. While typing, letter
  keys and 1/2/3 type text, ⌘Z undoes text; ⌘C/⌘S commit the text first, then finish.
- **Finish**: ⌘C/Copy → PNG to clipboard, system sound `Tink`, overlay closes. ⌘S/Save → save + copy,
  same sound, closes. **No toast, no preview** on success (the sound is the feedback). Failure → toast §7.
- **First-use hint**: for the first 3 overlay sessions, a capsule (same style as the size label) at top
  center, 24 pt below the screen top: `ov.hint` (+ `ov.hint.tab` when >1 display). Removed on first
  mouse-down. Counter stored in defaults.
- **Multi-display**: Tab → overlay moves to the next display (fresh capture), selection and annotations
  are discarded.

## 7. Toasts

One reusable `NSPanel` (`.nonactivatingPanel`, borderless, level `.statusBar`, `ignoresMouseEvents = true`,
never key — no focus steal). `NSVisualEffectView` `.hudWindow`, radius 10, padding 10×16, symbol 15 pt +
text `.body` medium. Position: horizontally centered on the screen with the mouse, bottom edge 72 pt above
that screen's visible-frame bottom (clears the Dock). Shown for **1.5 s**, then `orderOut` (no fade).
A new toast replaces text and restarts the 1.5 s.

| When | Symbol | Key |
|---|---|---|
| Finder ⌘X marked N items | `scissors` | `toast.cut` |
| Finder ⌘V moved N items (shown once the items have left their folder, not on the key press) | `folder` | `toast.moved` |
| Finder ⌘V moved only k of N items (rest still at the source, still cut) | `folder` | `toast.movedPartial` |
| Finder move failed for N items | `exclamationmark.triangle.fill` | `toast.moveFailed` |
| Screenshot save failed (still copied) | `exclamationmark.triangle.fill` | `toast.saveFailed` |
| Screenshot capture failed | `exclamationmark.triangle.fill` | `toast.captureFailed` |

Screenshot success: no toast. Capture shortcut pressed without Screen Recording → no overlay; open the
popover programmatically (permission card on top) — that is the "hướng dẫn cấp quyền".

## 8. Lid-closed helper (M5) states

State comes from `SMAppService.daemon(...).status` + the last helper reply, read on popover/Settings open,
on app activation, and after each call. Same rendering in popover and Settings.

| State | Lid toggle | Extra row |
|---|---|---|
| Not registered (first time) | enabled, off | none. Turning it on registers the helper → goes to one of the states below. |
| Requires approval | **disabled**, off | `.orange` `awake.helper.needApproval` + `.bordered` button `awake.helper.allow` → `SMAppService.openSystemSettingsLoginItems()` |
| Approval pending (user clicked the button this session, status unchanged) | disabled, off | `hourglass` `.secondary` `awake.helper.pending`; button stays as `awake.helper.allow` |
| Enabled | enabled | none (heat warning as usual) |
| Busy (call in flight) | disabled, keeps value | small `ProgressView` (`.controlSize(.small)`) right of the toggle; no text |
| Error (helper call failed / no reply) | enabled, reverts to real state | `.red` `awake.helper.error` + button `common.retry` |
| Not available (ad-hoc build, `notFound`) | disabled, off | `.secondary` `awake.helper.unsigned` |

Lid mode is never remembered across launches: the toggle always starts off (`awake.lid.desc` says so).

## 9. First launch

No welcome window. On the very first launch (flag in defaults) the popover opens once by itself, anchored to
the menu bar icon. The header shows `popover.welcome` under the app name (`.callout .secondary`) in place of
the badge; the permission card follows (normally both rows); module cards below as usual.
Later launches: nothing opens. Default: all five modules on (SPEC defaults otherwise).

## 10. Accessibility basics

Every icon-only button has its tooltip text as its accessibility label. Toggles use their visible label.
Colour is never the only signal (warnings have a symbol + text; selection has a stroke). Respect Increase
Contrast / Reduce Transparency automatically by using system materials and colours.

## 11. Copy table

`%@` = string, `%d` = number (use `.stringsdict` for the en plural "item/items"; vi has no plural).

| Key | Tiếng Việt | English |
|---|---|---|
| menubar.a11y | CmdPocket | CmdPocket |
| menubar.a11y.awake | CmdPocket — đang giữ máy thức | CmdPocket — keeping awake |
| popover.badge.missing | Thiếu quyền | Permissions needed |
| popover.welcome | Chào bạn! Cấp quyền bên dưới để bắt đầu. | Welcome! Grant the permissions below to get started. |
| popover.noModules | Chưa bật module nào. | No modules are turned on. |
| popover.openSettings | Mở Cài đặt… | Open Settings… |
| popover.settings | Cài đặt… | Settings… |
| popover.quit | Thoát | Quit |
| mod.win | Cửa sổ | Windows |
| mod.alttab | Chuyển cửa sổ | Window Switcher |
| mod.finder | Finder | Finder |
| mod.cap | Chụp màn hình | Screenshot |
| mod.awake | Giữ máy thức | Stay Awake |
| mod.win.desc | Chia nửa, góc, phóng to và xếp chồng cửa sổ bằng phím tắt. | Snap, maximize and cascade windows with shortcuts. |
| mod.alttab.desc | Chuyển qua từng cửa sổ bằng ⌘Tab hoặc vuốt 3 ngón. | Switch between individual windows with ⌘Tab or a 3-finger swipe. |
| mod.finder.desc | Cắt và dán file trong Finder bằng ⌘X, ⌘V. | Cut and paste files in Finder with ⌘X and ⌘V. |
| mod.cap.desc | Chụp một vùng, chú thích rồi chép hoặc lưu. | Capture an area, annotate it, then copy or save. |
| mod.awake.desc | Giữ màn hình sáng và giữ máy chạy khi gập nắp. | Keep the display on and the Mac running with the lid closed. |
| tab.general | Chung | General |
| tab.shortcuts | Phím tắt | Shortcuts |
| settings.moduleOn | Bật module này | Turn on this module |
| settings.editShortcuts | Sửa phím tắt… | Edit Shortcuts… |
| settings.modules | Module | Modules |
| settings.permissions | Quyền | Permissions |
| settings.diagnostics | Chẩn đoán | Diagnostics |
| settings.log | Ghi log chẩn đoán | Diagnostic logging |
| settings.log.path | Lưu tại ~/Library/Logs/CmdPocket | Saved in ~/Library/Logs/CmdPocket |
| settings.log.open | Mở thư mục log | Open Log Folder |
| settings.version | CmdPocket %@ (%@) | CmdPocket %@ (%@) |
| general.launchAtLogin | Mở khi đăng nhập *(sau v1)* | Open at Login *(after v1)* |
| perm.card.title | Cần cấp quyền | Permissions needed |
| perm.ax | Trợ năng | Accessibility |
| perm.sr | Ghi màn hình | Screen Recording |
| perm.ax.why | Cho phím tắt, chia cửa sổ và Finder. | For shortcuts, window snapping and Finder. |
| perm.sr.why | Cho chụp màn hình và ảnh thu nhỏ cửa sổ. | For screenshots and window thumbnails. |
| perm.sr.relaunch | Có thể cần mở lại CmdPocket sau khi cấp. | You may need to reopen CmdPocket after granting. |
| perm.sr.optionalNote | Không bắt buộc: chỉ dùng cho ảnh thu nhỏ khi chuyển cửa sổ. | Optional: only used for switcher thumbnails. |
| perm.granted | Đã cấp | Granted |
| perm.missing | Chưa cấp | Not granted |
| perm.open | Mở Cài đặt | Open Settings |
| perm.needAX | Cần quyền Trợ năng | Needs Accessibility permission |
| perm.needSR | Cần quyền Ghi màn hình | Needs Screen Recording permission |
| win.cascadeTL.short | Xếp từ trên trái | From top left |
| win.cascadeBR.short | Xếp từ dưới phải | From bottom right |
| win.hint | %@ · %@ xếp chồng · %@ + mũi tên: chia nửa | %@ · %@ cascade · %@ + arrows: halves |
| win.moveMode.title | Khi chuyển sang màn hình khác | When moving to another display |
| win.moveMode.keep | Giữ nguyên kích thước | Keep size |
| win.moveMode.scale | Co giãn theo tỉ lệ màn đích | Scale to the target display |
| win.moveMode.note | Cửa sổ đang chia nửa, góc hoặc phóng to vẫn giữ bố cục đó. | Halves, corners and maximized windows keep their layout. |
| win.cascadeMinWidth | Rộng tối thiểu | Minimum width |
| win.cascadePeek | Dải lộ ra | Peek strip |
| win.reduceMotion.note | Hiệu ứng trượt tự tắt khi bật Giảm chuyển động. | The slide effect is off when Reduce Motion is on. |
| win.column.note | Sau khi xếp chồng, kéo mép cột cửa sổ dọc (hoặc phím tắt Cột dọc rộng/hẹp hơn) để chia lại chỗ; tỉ lệ được nhớ cho lần sau. | After cascading, drag the edge of the portrait column (or the Column wider/narrower shortcuts) to re-split; the ratio is remembered. |
| act.leftHalf / rightHalf | Nửa trái / Nửa phải | Left Half / Right Half |
| act.topHalf / bottomHalf | Nửa trên / Nửa dưới | Top Half / Bottom Half |
| act.maximize / center | Phóng to / Căn giữa | Maximize / Center |
| act.topLeft / topRight | Góc trên trái / Góc trên phải | Top Left / Top Right |
| act.bottomLeft / bottomRight | Góc dưới trái / Góc dưới phải | Bottom Left / Bottom Right |
| act.restore | Khôi phục khung cũ | Restore Previous Frame |
| act.nextDisplay / prevDisplay | Sang màn hình kế / Sang màn hình trước | Next Display / Previous Display |
| act.cascadeTL / cascadeBR | Xếp chồng từ trên trái / Xếp chồng từ dưới phải | Cascade from Top Left / Cascade from Bottom Right |
| act.cascadeWider / cascadeNarrower | Cột dọc rộng hơn / Cột dọc hẹp hơn | Wider Portrait Column / Narrower Portrait Column |
| act.swapUp / swapDown | Đổi chỗ với cửa sổ trên / Đổi chỗ với cửa sổ dưới | Swap with Window Above / Swap with Window Below |
| act.capture | Chụp vùng màn hình | Capture Area |
| act.switcher | Mở trình chuyển cửa sổ | Open Window Switcher |
| act.finderCut / finderMove | Cắt / Chuyển mục đã cắt vào đây | Cut / Move Cut Items Here |
| alttab.status | Mở bằng %@ | Opens with %@ |
| alttab.swipe | Vuốt 3 ngón | 3-finger swipe |
| alttab.swipeOn | Vuốt ngang 3 ngón để chuyển cửa sổ | Swipe sideways with 3 fingers to switch |
| alttab.swipe.desc | Vuốt phải để tới, vuốt trái để lùi, nhấc ngón để chọn. | Swipe right for next, left for previous, lift to switch. |
| alttab.swipe.hint | macOS cũng dùng vuốt 3 ngón. Hãy đổi các cử chỉ đó sang 4 ngón trong Bàn di chuột › Cử chỉ khác. | macOS also uses 3-finger swipes. Switch those gestures to 4 fingers in Trackpad › More Gestures. |
| alttab.openTrackpad | Mở cài đặt Bàn di chuột | Open Trackpad Settings |
| alttab.noThumbs | Chưa có quyền Ghi màn hình: chỉ hiện icon, không có ảnh thu nhỏ. | No Screen Recording permission: icons only, no thumbnails. |
| alttab.trigger.title | Mở trình chuyển bằng | Open the switcher with |
| alttab.trigger.cmd | ⌘Tab (thay trình chuyển của macOS) | ⌘Tab (replaces the macOS switcher) |
| alttab.trigger.opt | ⌥Tab (giữ nguyên ⌘Tab của macOS) | ⌥Tab (keeps macOS ⌘Tab) |
| alttab.trigger.locked | Đổi ở tab Chuyển cửa sổ | Change in the Window Switcher tab |
| alttab.currentDisplay | Chỉ cửa sổ trên màn hình hiện tại | Only windows on the current display |
| alttab.minimized | Đã thu nhỏ | Minimized |
| alttab.empty | Không có cửa sổ nào | No windows |
| finder.status | ⌘X cắt · ⌘V chuyển vào thư mục đang mở | ⌘X cuts · ⌘V moves into the open folder |
| finder.pending | Đang giữ %d mục đã cắt | %d items cut, ready to move |
| cap.button | Chụp vùng màn hình | Capture Area |
| cap.size | Cỡ ảnh | Image size |
| cap.size.title | Cỡ ảnh khi chép và lưu | Image size for copy and save |
| cap.size.1x | 1x | 1x |
| cap.size.retina | Gốc Retina | Full Retina |
| cap.size.1x.long | 1x — nhẹ, hợp gửi mạng xã hội (mặc định) | 1x — small, good for sharing (default) |
| cap.size.retina.long | Gốc Retina — nét nhất, file nặng hơn khoảng 4 lần | Full Retina — sharpest, about 4× larger |
| cap.folder.title | Thư mục lưu | Save folder |
| cap.folder.reveal | Hiện trong Finder | Show in Finder |
| ov.pen / arrow / rect | Bút vẽ / Mũi tên / Khung chữ nhật | Pen / Arrow / Rectangle |
| ov.text / blur | Chữ / Làm mờ | Text / Pixelate |
| ov.color.red / yellow / green | Đỏ / Vàng / Xanh lá | Red / Yellow / Green |
| ov.color.blue / black / white | Xanh dương / Đen / Trắng | Blue / Black / White |
| ov.width.s / m / l | Nét mảnh / Nét vừa / Nét đậm | Thin / Medium / Thick |
| ov.undo / save / copy / cancel | Hoàn tác / Lưu / Copy / Huỷ | Undo / Save / Copy / Cancel |
| ov.hint | Kéo để chọn vùng · Giữ Space để dời · ⌘C chép · ⌘S lưu · Esc huỷ | Drag to select · Hold Space to move · ⌘C copy · ⌘S save · Esc cancel |
| ov.hint.tab | · Tab: màn hình kế | · Tab: next display |
| awake.display | Giữ màn hình sáng | Keep display on |
| awake.display.desc | Màn hình không tự tắt khi bạn không dùng máy. | The display won't sleep while you're idle. |
| awake.lid | Gập máy vẫn chạy | Run with lid closed |
| awake.lid.desc | Máy không ngủ khi gập nắp, kể cả không cắm màn ngoài. Tự tắt mỗi lần mở lại CmdPocket. | The Mac stays awake with the lid closed, even without an external display. Turns off each time CmdPocket starts. |
| awake.lid.warn | Máy vẫn toả nhiệt khi gập — đừng bỏ vào balo. | Your Mac still gets warm when closed — don't put it in a bag. |
| awake.helper.needApproval | macOS cần bạn cho phép trình trợ giúp của CmdPocket một lần. | macOS needs you to allow CmdPocket's helper once. |
| awake.helper.allow | Cho phép trong Cài đặt hệ thống | Allow in System Settings |
| awake.helper.pending | Đang chờ bạn cho phép trong Cài đặt hệ thống… | Waiting for your approval in System Settings… |
| awake.helper.error | Không bật được. Trình trợ giúp không phản hồi. | Couldn't turn on. The helper didn't respond. |
| awake.helper.unsigned | Bản build chưa ký nên không cài được trình trợ giúp. | This build isn't signed, so the helper can't be installed. |
| sc.none | — | — |
| sc.recording | Nhấn tổ hợp phím… | Press shortcut… |
| sc.moduleOff | (đang tắt) | (off) |
| sc.locked | Cố định | Fixed |
| sc.reset | Khôi phục mặc định cho hành động này | Reset this shortcut |
| sc.err.modifier | Cần có ⌘, ⌃ hoặc ⌥ | Include ⌘, ⌃ or ⌥ |
| sc.err.conflict | Đã dùng cho “%@” | Already used by “%@” |
| sc.err.defaultTaken | Phím mặc định %@ đang dùng cho “%@” | Default %@ is used by “%@” |
| sc.resetAll | Khôi phục mặc định | Restore Defaults |
| sc.resetAll.confirm | Đưa mọi phím tắt về mặc định? | Reset all shortcuts to their defaults? |
| sc.resetAll.do | Khôi phục | Reset |
| common.cancel | Huỷ | Cancel |
| common.retry | Thử lại | Try Again |
| toast.cut | Đã cắt %d mục | Cut %d items |
| toast.moved | Đã chuyển %d mục | Moved %d items |
| toast.movedPartial | Đã chuyển %d/%d mục | Moved %d of %d items |
| toast.moveFailed | Không chuyển được %d mục | Couldn't move %d items |
| toast.saveFailed | Không lưu được ảnh — đã chép vào clipboard | Couldn't save the image — copied to clipboard |
| toast.captureFailed | Không chụp được màn hình | Couldn't capture the screen |
