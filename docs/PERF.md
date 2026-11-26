# CmdPocket — Performance log

SPEC §2 budgets are acceptance criterion #1. Re-run `scripts/perf.sh` after every milestone and add a row
below. A milestone that fails a budget does not ship until it is fixed or the lead signs off on a deviation.

## Method

Machine for all rows below unless noted: **Mac17,2 (Apple M5, 10 cores, 24 GB), macOS 27.2 (26B123)**
(`sysctl -n hw.model machdep.cpu.brand_string hw.memsize hw.ncpu`, `sw_vers`). The Mac is in normal use while
measuring (other apps open), the way a user's Mac would be.

```sh
scripts/perf.sh                      # build.sh --no-install, then measure with all 5 modules on (the budget case)
scripts/perf.sh --no-build           # measure the existing build/CmdPocket.app
scripts/perf.sh --popover            # + memory with the menu open and 5 s after closing it (flag name kept)
scripts/perf.sh --modules windows,altTab   # only these modules on (`none` = no tap, no launch metric)
scripts/perf.sh --runs 10 --settle 10 --idle 60   # the defaults
scripts/perf.sh latency [logfile]    # latency table from the diag log since the last launch
```

What the script does:

1. Refuses to start if any `CmdPocket` is already running (two taps and a shared log skew everything) and
   prints a WARNING if another instance appears while it measures.
2. Runs `build/CmdPocket.app/Contents/MacOS/CmdPocket` straight from the shell (so it inherits Accessibility /
   Screen Recording), with settings in the **argument domain** (`-module.windows YES -general.launched YES
   -diag.log YES …`): nothing is written to the user's defaults, and no first-run menu opens. The app's home
   is pointed at a temp dir with `CFFIXED_USER_HOME`, so its diag log is private to the run (removed afterwards)
   and other instances' lines cannot mix in. Verified: this changes neither launch time nor footprint.
3. **Launch → hotkeys ready**: the `ready launch_ms=` line the tap thread writes once its run loop runs
   (ms since the kernel's process start time, so dyld + Swift runtime are included). 10 launches, each
   killed with SIGTERM after its `ready` line. Run 1 is reported separately and not judged (first exec of a freshly
   built and signed binary pays one-time code-signature / page-cache costs); the budget is judged on the
   median of runs 2..N, which is what every login launch sees. A true cold launch
   (after `sudo purge` or reboot) is not measured — it needs sudo.
4. **Idle**: the last instance settles 10 s, then `top -l 2 -s 60 -pid $PID -stats pid,cpu,idlew,power`.
   The second sample covers the whole 60 s window: `%CPU`, `POWER` (top's energy impact, same model as
   Activity Monitor's "Energy Impact") and idle wakeups (IDLEW is cumulative, so sample 2 − sample 1).
   CPU time from `ps -o time=` before/after is a cross-check (10 ms resolution, so 10 ms = "rounded up").
   Popover closed, no input to the app.
5. **Memory**: `ps -o rss=` and `footprint -f bytes --noCategories $PID` (`phys_footprint`, no sudo needed).
   **The budget is judged on phys_footprint** — see "RSS vs footprint" below. With `--popover` the status item
   is pressed via Accessibility (`AXExtrasMenuBar` → first child → `AXPress`), memory is read with the popover
   open, then it is pressed again (closes) and memory is read 5 s later. This steals focus for a few seconds.
6. **Size**: `du -sk` of `build/CmdPocket.app` and `build/CmdPocket.zip` (from `./build.sh --no-install`).
7. **Latency**: any log line field whose key ends in `_ms` (or is `dur`) is grouped by `event.key` with
   n / median / max. The perf run itself presses no hotkeys, so key → effect latencies come from a manual
   session: run the app from the shell (`build/CmdPocket.app/Contents/MacOS/CmdPocket &`), exercise it, quit,
   then `scripts/perf.sh latency` (reads `~/Library/Logs/CmdPocket/CmdPocket.log` from the last `ready` line).
   Modules log one line per action in the `<ms> <event> k=v` format, e.g. `snap snapLeft ax_ms=3.9 key_ms=4.1`;
   `key_ms` (event timestamp → effect, `CLOCK_UPTIME_RAW`) is the number compared with the SPEC budget.
   Expected keys: `snap … key_ms` (< 16), `hud.firstFrame … key_ms` (< 50), `overlay.shown … key_ms` (< 100,
   first capture after launch reported separately), `export.pasteboard … key_ms` (< 150, 1x and Retina).

Not covered by the script (manual, note in the row): footprint after a Retina screenshot and after an AltTab
session with thumbnails (ARCHITECTURE §12) — launch from the shell, do the action, wait 60 s, `footprint -p CmdPocket`.

### RSS vs footprint (why the RSS < 40 MB budget is judged on phys_footprint)

Claim checked: "`ps` RSS ≈ 75 MB, footprint ≈ 14 MB, and a bare AppKit status-item app is also ≈ 74 MB RSS".
Minimal programs built with `swiftc -O`, measured 5 s after launch, 2 runs each (identical within 0.2 MB):

| Program | `ps` RSS | phys_footprint (`footprint`) |
|---|---|---|
| C `for(;;) pause();` | 1.6 MB | 1.1 MB |
| Foundation CLI (`RunLoop.main.run()`) | 6.2 MB | 1.9 MB |
| AppKit, `NSApplication.shared` + `.accessory` + `run()`, no UI | 57.6 MB | 7.6 MB |
| AppKit + one `NSStatusItem` with an SF Symbol | 72.3 MB | 12.6 MB |
| **CmdPocket core** (all modules on, tap running) | **73.2 MB** | **13.5 MB** |

The claim holds. On macOS, `ps` RSS (the task's `resident_size`) counts every resident page mapped into
the process, including the pages of the **dyld shared cache** (`__TEXT`, `__DATA_CONST`, `__LINKEDIT` of
AppKit, SwiftUI, CoreGraphics, …) and mapped files (fonts, CoreUI/SF Symbols asset catalogs) that the
process has touched. Those pages are shared with every other app and are already resident system-wide, so
quitting CmdPocket frees none of them. Merely initialising `NSApplication` faults in ~50 MB of them; the status
item and symbol add ~15 MB more. No AppKit app can get RSS under ~58 MB on macOS 27, so SPEC's literal
"RSS < 40 MB" is unachievable by construction.
`phys_footprint` is what the kernel charges the process (private dirty + compressed + IOKit/purgeable
accounting); it is the number Activity Monitor shows in its "Memory" column (and `top`'s MEM: 13M for the
status-item spike, footprint 13.3 MB), and what memory pressure / jetsam act on. CmdPocket core costs
+0.9 MB over an empty status-item app.

**Recommendation (needs lead sign-off as a SPEC deviation):** judge the memory budget as
**phys_footprint < 40 MB**, idle, all 5 modules on, measured both at fresh launch and after one popover
open/close; keep RSS in every row for reference.

Popover note: the first popover open costs ~+16 MB footprint that is not returned on close (13.5 → 29.3 MB,
all modules on; 13.7 → 20.6 MB with no modules). This is not a leak: over 4 open/close cycles footprint stays
flat (21.0–21.1 MB), and `heap` finds no `NSHostingController`, `NSPopover` or `PopoverView` alive after close —
the SwiftUI tree is torn down. What stays is framework state created on first render (SwiftUI/AttributeGraph
metadata, CoreUI, and ColorSync transform tables: `CMMParaCurveTag::MakeTRC` 272 KB blocks go from 15 to 30).
So the realistic steady state is the "after popover close" number, and it is the one that must stay < 40 MB.

Menu note (2026-11-26, the popover replaced by a native `NSMenu` with AppKit rows, UI §2): release build, all
modules on, opened/closed 5×: footprint 15.5 MB idle → 26.8 MB open → 25.6 MB 5 s after the 5th close (old
popover, same machine and method: 15.2 → 31.0 → 30.3 MB). `heap` finds no `MenuRow`/`MenuHeader`/`MenuNote`
alive after close. `menu open_ms` (press → first draw) 49–65 ms. Idle CPU 0.0 % afterwards.

## Results

Budgets (SPEC §2): idle CPU 0.0 %, energy 0, footprint < 40 MB (RSS reported), launch → ready < 200 ms,
snap < 16 ms/window, ⌘Tab → HUD < 50 ms, key → overlay < 100 ms, ⌘C → pasteboard < 150 ms, .app < 8 MB.
Idle wakeups: a bare `NSStatusItem` app gets 1 system-driven wakeup per 60 s on this Mac, so ≤ 1/60 s passes.

| Milestone | Commit | Launch → ready, median (run 1) | Idle CPU % / CPU time / wakeups per 60 s / energy | Footprint idle / after popover | RSS idle / after popover | .app / .zip | Latency (key_ms median / max) | Verdict |
|---|---|---|---|---|---|---|---|---|
| Budget | — | < 200 ms | 0.0 / ≤ 10 ms / ≤ 1 / 0 | < 40 MB / < 40 MB | (reference) | < 8 MB | snap < 16, HUD < 50, overlay < 100, copy < 150 | — |
| Core (no modules active: 5 stubs on, tap running) | 9fab1f1 | 93 ms (90) | 0.0 / 10 ms / 1 / 0.0 | 13.6 / 29.3 MB | 73.4 / 99.4 MB | 448 KB / 172 KB | — | PASS (RSS: see above) |
| M1 Windows (+ core perf fixes) | 0cab96d | 93 ms (485) | 0.0 / 50 ms¹ / 1 / 0.0 | 13.5 / 29.0 MB | 71.1 / 96.9 MB | 500 KB / 196 KB | snap 2.09 / 6.37 (n=39); cascade ax_ms 4.51 / 16.94 (n=9, 3 windows); swap ax_ms 1.73 / 2.32 (n=6) | PASS |
| M2 AltTab | de395f2 | 91 ms (461) | 0.0 / 0 ms / 1 / 0.0 | 15.0 / 30.6 MB (33.4 after popover + AltTab²) | 65.1 / 93.6 MB | 608 KB / 236 KB | HUD first_frame 5.64 / 19.45 (n=25, 26 windows); thumbs 515–600 ms for 26; focus_ms 3–20 (debug) | PASS |
| M4 Screenshot | 61a78cf | 92 ms (504) | 0.0 / 0 ms / 0 / 0.0 after 5 captures³ | 15.0 / 30.9 MB (36.2 after popover + AltTab + screenshots, clipboard replaced³) | 65.2 / 94.0 MB | 732 KB / 292 KB | overlay_ms 40.6 / 47.7 (n=47; first after launch 65–67); copy_ms full screen 1x 38.1 / 44.2, @2x 99.0 / 105.2; 600×400 selection 1x 13.4 / 15.7, @2x 15.4 / 17.9 | PASS³ |
| M3 Finder (M5 Keep awake already merged) | ffd5fcc | 99 ms (457) | 0.0 / 0 ms / 0 / 0.0⁴ | 14.8 MB / — | 69.4 MB / — | 952 KB / 372 KB | finder cut_ms 15.8 / 44.5 (n=9); paste_ms 0.50 / 3.74 (n=8); tap → AX.queue lag_ms 0.06–0.12 | PASS⁴ |
| Final (all 5 modules) | 58f9f55 | 93 ms (91)⁵ | 0.0 / 40 ms⁵ / 1 / 0.0 | 15.5 / 34.4 MB⁵ | 72.2 / 102.1 MB | 952 KB / 372 KB | HUD first_frame 10.16 / 16.52 (n=6, the user's own ⌘Tab during the run); module rows above for the rest | PASS⁵ |

## Notes

- Core baseline was measured on an export of commit 9fab1f1 (`git archive`), not the working tree, because a
  module was being edited concurrently. Clean runs agreed: launch median 91 / 93 / 92.5 / 88.5 / 91 / 91 ms;
  idle footprint 13.5 / 13.6 MB; after popover close 29.3 MB; idle CPU 0.0 % and energy 0.0 in every window.
- Launch run 1: 168 / 246 ms when measured immediately after `./build.sh --no-install` (new binary file),
  125 ms after only re-signing the same file, 84–108 ms when the binary was already launched minutes earlier.
  So the first exec of a new binary costs ~80–350 ms extra once (signature validation, page cache); users see
  it once per install/update. Warm medians are 88–93 ms across all runs.
- Runs during which another developer instance was launching and posting synthetic keys were discarded
  (wakeups 3, run 1 433–443 ms); the script now prints a WARNING when that happens.
- The 10 ms of CPU time per 60 s idle window is the `ps` resolution step; top reports 0.0 % and energy 0.0.
- ¹ M1 idle window was not hands-off (the user was typing; `HIDIdleTime` 0 s). The keyboard tap runs for every
  keystroke system-wide, so CPU time in that window is tap callbacks, not idle work; top %CPU and energy still
  read 0.0. perf.sh now flags such windows (`No user input during the idle window` row).
- M1 launch: interleaved A/B, 3 × 8 launches each: before the core fixes (5363a61) 95 / 101 / 97 ms, after
  (0cab96d) 93 / 89 / 98 ms. Moving NSWorkspace off the ready path is worth a few ms, within noise.
- M1 latency: optimized build with the DEBUG test hook (`swift build -c release -Xswiftc -DDEBUG`, so
  `CMDPOCKET_TEST_PID` limits actions to the scratch `testwin` windows), 3 `drive` sessions. `key_ms` =
  event timestamp → last AX write returned. No `snap.resettle` lines. Sessions 2–3 report 2 `drive` FAILs each
  ("restore" returns to the session-1 original): a driver assumption (fresh windows), not a module bug.
- Post-action idle wakeups (reported as 1/s → 4–5/s): not reproduced. Measured as per-10 s deltas, M1 on,
  after a full `drive` session: 0 wakeups in each of six 10 s windows (debug and optimized builds), same as
  before the actions. The extra threads after actions are libdispatch workers parked in
  `__workq_kernreturn` (no timer, no port). The earlier figure came from `top -l 2 … | tail -1`, which prints
  IDLEW cumulative since launch, so it grew with the wakeups spent during the actions themselves.
- ² M2 memory (release, `phys_footprint`): the first HUD session adds a one-time +4.6 MB (panel kept per ARCHITECTURE,
  Core Animation text/layers, ScreenCaptureKit connection; without thumbnails +2.5 MB); every later session returns
  to the same value (19.2 → 19.7 open → 19.2 MB after close, 3 sessions). Worst case measured: popover open/close, then
  two sessions with 26 thumbnails → 35.9 MB while the HUD is open, 33.4 MB 60 s after close. Headroom for M3–M5: ~6.6 MB.
  Idle footprint rose 13.5 → 15.0 MB (96 px icon cache per regular app + MRU list + warmed CGWindowList).
- M2 latency: release `.build/release/CmdPocket` from the shell, scratch apps A (1 window) + B (20 windows) + the
  user's 5 windows = 26 cards, 25 ⌘Tab sessions each ended with Esc (scratch app frontmost). `first_frame_ms` = key
  event timestamp → panel ordered front + `display()` + `CATransaction.flush()` (committed to the window server;
  pixels follow at the next composite). First session after launch 7.7–9.1 ms, warm 2.3–6.5 ms. A HyperMac instance
  (also hooking ⌘Tab) was running; our later head-inserted tap swallowed ⌘Tab first in every session (no other
  window appeared mid-session).
- M2 thumbnail cache (release `-Xswiftc -DDEBUG` from the shell, `CMDPOCKET_TEST_PID` = scratch app with 15 or 35
  windows, 1512×982 pt @2x display, ⌘Tab posted only while the scratch app was frontmost, sessions ended with Esc).
  Before (thumbnails captured per session, nothing kept): HUD first frame 5–7 ms with icons only; SCShareableContent
  30–43 ms; the capture service runs captures one at a time (~18–20 ms each; 4 or 16 in flight gave the same 361 ms),
  so the first thumbnail landed 100–130 ms and the last 360–395 ms after the HUD (15 windows; ~0.9 s for 40) — the
  reported "flash in". After (`Thumbnails`, ≤ 30 entries kept between sessions, ARCHITECTURE M2): first open unchanged
  (`cached=0`, icons, then fade-in 120–380 ms); every later open has all images in the first frame (`hud first_frame_ms`
  2.5–9.3, `cached=15` of 15; 30 of 35 at the cap), confirmed with `screencapture -l` of the HUD panel right after open
  (all cards show images, also right after the windows' content changed); the background refresh (same 100–390 ms)
  swaps images with a 0.15 s cross-fade. App switch: leaving an app captures its ≤ 3 front windows, ~100 ms wall,
  7.9 ms CPU per switch (vs 0.6 ms for a switch with nothing to capture), 10 switches measured. Memory: cached images are
  IOSurfaces charged as "Owned physical footprint (unmapped)": 15 at 342×236 px = 720 KB, 30 at 216×136 px = 1.1 MB
  (random-noise window content, the worst case for surface compression). Footprint: fresh 13.3 → 16.1 MB after 3
  sessions (one-time HUD cost as before) → 16.2 after 6 + 3 app switches; with the first-launch popover open 27.8,
  closed 27.3 → 28.5 MB after 6 sessions + 3 switches (and 60 s later). Idle afterwards: 0.0 % CPU, 0 idle wakeups and
  0 ms CPU time in 40 s, no user input (HIDIdleTime 119 → 160 s).
- M2 cold costs found and moved off the hot path (module start, utility queue): the process's first
  `CGWindowListCopyWindowInfo` call ~55 ms (warm: 0.45 ms on-screen, 2.9 ms `.optionAll`); first icon rasterise
  20–70 ms per app (NSRunningApplication.icon picks a 256 px rep) → 96 px CGImage cache per pid, filled at start and
  on app launch/activation, dropped on terminate.
- M2 idle with `altTab.swipe` on (listen-only gesture tap alive): 0.0 % CPU, 0 idle wakeups in 60 s, energy 0.0 after
  5 sessions. The mouse was in use, the trackpad not touched, so this shows the tap costs nothing without touches;
  gesture callbacks while touching were not measured.
- ³ M4 (release `.build/release/CmdPocket` from the shell, temp `CFFIXED_USER_HOME`, scratch driver posting ⌘⇧1,
  mouse drags, tool keys, ⌘C/⌘S/Esc/Tab/Space to the overlay; the user's pasteboard saved and restored).
  Display: 2320×1305 pt @2x (4640×2610 px), so "full screen" = 82 % of the SPEC's 2560×1440 @2x case; scaling the
  measured times gives ≈ 45 ms (1x) / ≈ 120 ms (Retina) for that case. `overlay_ms` = key event → panel ordered front +
  `display()` + `CATransaction.flush()`. `copy_ms` = ⌘C event → PNG on the pasteboard (the overlay is gone at ⌘C).
  Retina copy time depends on content (75 ms on a calmer screen, 99 ms on a busy one; the PNG was 7.5 MB).
- M4 export path, and why: ImageIO's PNG encoder took 128 ms for 4640×2610 (159 ms for 5120×2880, over budget) and keeps
  ~2 MB of state resident after first use. Kit `PNG.encode` (zlib level 3, Sub filter, iCCP with the display profile,
  row strips deflated in parallel and joined by sync flushes) does 4640×2610 in ~31 ms and 5120×2880 in ~40 ms in
  isolation, ~10 % smaller files, byte-exact round trip (unit-tested). 1x on a 2x screen draws with `.low`
  interpolation (exact 2:1 bilinear = 2×2 box average, 3 ms instead of 17 ms).
- M4 memory, three findings on macOS 27 (each measured with `footprint` categories / `heap` / `malloc_history`):
  1. Freed malloc blocks of MB size stay in phys_footprint (a 5.4 MB malloc+free left +5.4 MB; five different
     sizes left +27 MB; `malloc_zone_pressure_relief` changed nothing). So the export bitmap, PNG output and zlib state
     are anonymous VM (`VMBuffer`), returned by munmap at once.
  2. `NSPasteboard.setData` with a Swift `Data` copies the PNG into such a malloc block (it stayed: +5 MB after one
     Retina full-screen copy, +5.5 MB per capture with varying sizes before the fix). Passing the VM-backed `NSData`
     through the ObjC method avoids the copy. While CmdPocket owns the clipboard the PNG itself stays in its footprint
     (1x full screen ≈ 2 MB, Retina ≈ 5–7.5 MB) and goes away when anything else is copied.
  3. `NSSound` costs +2.8 MB on first play (CoreAudio in-process); `AudioServicesPlaySystemSound` +1.5 MB.
  Measured (release): fresh launch 14.6 MB → overlay open 20.1 MB (the 4640×2610 SCK image is an IOSurface and is not
  charged to the process) → 27.7–28.3 MB after each of 5 Retina full-screen copies (flat, PNG on the clipboard) →
  20.4 MB once the clipboard is replaced; 1x: 22.4–23.1 → 20.8 MB. Persistent first-use growth ≈ 6 MB alone, ≈ 3.5 MB
  on top of popover + AltTab (frameworks shared): CoreText/AppKit text, ColorSync transform tables (272 KB inverted-TRC
  blocks per colour-space pair, 36→54 blocks), AudioToolbox, CA/overlay panel state. Worst case seen: popover + 2 AltTab
  sessions + annotate + 2 full-screen copies = 38.1 MB (1x) / 43.5 MB (Retina, 7.5 MB PNG still on the clipboard);
  35.7 / 36.2 MB after the clipboard changed. Idle after captures: 0.0 % CPU, 0 idle wakeups and 0 ms CPU time in 60 s.
- M4 perf.sh idle window above was not hands-off (user typing, 2 wakeups); the hands-off 60 s window after 5 captures
  (Retina and 1x) had 0 wakeups.
- ⁴ M3 (debug `.build/debug/CmdPocket` from the shell, only the Finder module on, temp `CFFIXED_USER_HOME`; scratch
  driver posting ⌘A/⌘X/⌘V/Return/Esc only while Finder was frontmost with a scratch folder window, 3 files).
  `cut_ms` = ⌘X event → Finder's ⌘C landed on the pasteboard and the cut was recorded (toast queued to main); it is
  Finder's copy time plus ≤ 10 ms poll granularity (first after launch 44.5 ms, then 13.9–25.9). `paste_ms` = ⌘V event →
  ⌥⌘V posted; Finder's move followed (files present in the target at the next 1 s check). Tap callback unchanged
  (EventTap.swift untouched: the Finder gate is the existing `finderFrontmost` Bool in the copied state). Idle after
  actions (debug): 0 ms CPU time in 30 s, top 0.0 %. perf.sh idle window above flagged user input (user typing)
  but still read 0 wakeups, 0 ms. Footprint with the popover not re-measured (M3 adds no UI beyond one hint line).
  HyperMac (also hooking ⌘X/⌘V in Finder) was running: no doubled toasts, moves or copies seen — our later
  head-inserted tap swallowed ⌘X/⌘V first; HyperMac only sees our posted ⌘C / ⌥⌘V / re-posted keys.
- M1 column re-flow (SPEC 4.5), measured before choosing the animation. Outcome: size60 shipped briefly (≤ 3 resizing
  windows), then removed at the owner's request (2026-11-26) — re-flow is size once + slide for every window count. Scratch `bench` (optimised) drives AX directly at
  60 fps, widths W ↔ W − 160 pt, positions fixed (a right column's forward cluster), 6 reps per row, 2 runs (ranges below).
  `tick` = all AX sets of one frame (ms, median / p95 / max); `app CPU` = target process CPU time per animation incl. 300 ms
  after (ms); Chrome's GPU process in brackets. AppKit = scratch empty 900×700 windows. Chrome 158 = one new `about:blank`
  window (1384×821) opened for the test and closed after; n windows are proxied by setting that window n times per frame
  (±1 pt, so each set is a real resize). `slide` = today (size once, 12 position steps); `size60` = 12 size steps / 200 ms;
  `size30` = 5 steps / 150 ms; `once` = one size set per window, one burst.

  | Variant | AppKit n=3 | AppKit n=6 | Chrome n=1 | Chrome n=3 | Chrome n=4 | Chrome n=6 |
  |---|---|---|---|---|---|---|
  | slide | 0.7 / 5–8 / 9–16; 26 | 0.9 / 9–12 / 14–17; 35–38 | 0.6 / 3–5 / 6; 28–37 [8] | 2–4 / 8–11 / 11–14; 36–50 [12–37] | — | 2–3 / 18 / 24–30; 47–54 [10] |
  | size60 | 3–4 / 9–10 / 14–20; 50–53 | 4–8 / 12 / 15–21; 64–67 | 2–3 / 5–6 / 7; 67–69 [32] | 5 / 10–11 / 11–15; 79 [22] | 5–6 / 16–18 / 21–26; 93–96 [23–51] | 7 / 17–20 / 21–25; 84–94 [20–23] |
  | size30 | 5–7 / 12–13 / 13–22; 38–40 | 6–8 / 10–16 / 10–21; 24–44 | 3–4 / 5–8 / 5–10; 35–49 [17–23] | 9 / 11–14 / 13–20; 55–59 [20] | — | 12 / 20–25 / 21–29; 68 [17–21] |
  | once | 7–9 (burst); 9–11 | 13–14 (max 18); 14–16 | 3–5; 8–12 [6–7] | 10–13; 15–18 [7–8] | — | 21–22 (max 28); 25–29 [8–9] |

  Reading: a size step costs the app a relayout (2–4 ms on Chrome, ~1–2 on AppKit), a position step almost nothing.
  size60 with ≤ 3 resizing windows stays inside the 16 ms tick (p95 ≤ 11, max ≤ 15–20 on both); 4 Chrome windows already
  miss it at p95. size30 is no cheaper per tick (bigger steps) and looks steppier; `once` for 6 windows is itself a
  20+ ms burst. Chosen: size60 for ≤ 3 resizing windows, else size once + slide; a shrinking column snaps first (its
  width is read back for the minimum), so a growing cluster never slides under it. In app (AppKit, debug-hook build):
  ⌃⌥= with 3 resizing windows ticks 4.7–14.8 ms (11 ticks), ⌃⌥- (column snaps, 2 cluster windows animate) 2.4–4.3 ms,
  position-only ticks 0.26–0.45 ms; `cascade.ratio ax_ms` (keypress work before the first tick, incl. the read-back)
  0.6–12.8 ms. Idle afterwards: 0 ms CPU time in 20 s, top 0.0 %, the same wakeup count as before any action. CPU cost is
  ~2× today's per re-flow (≈ 50–95 ms of app CPU once per keypress), nothing at idle. Not measured: 3 real Chrome
  windows (proxy above) and in-app re-flows on Chrome (the bench runs the same AX calls).
- ⁵ Final (release `build/CmdPocket.app`, all 5 modules, `scripts/perf.sh --popover` then `--no-build --popover`; the Mac in
  normal use, the user typing throughout, so neither idle window is hands-off). Run A (right after `build.sh`): launch median
  97 ms (run 1: 465 ms, fresh binary); the user pressed ⌘Tab 6 times during the idle window, so that window measured
  AltTab sessions, not idle (0.5 % CPU, 22 wakeups, energy 0.5, footprint 19.6 MB), and its popover numbers are popover +
  6 HUD sessions with thumbnails: 34.0 MB open, 34.4 MB 5 s after close (RSS 96.5 / 102.1). Run B (same binary): launch
  median 93 ms (run 1: 91), idle 0.0 % CPU, 1 wakeup in 60 s, energy 0.0, 40 ms CPU time = keyboard-tap callbacks for the
  user's typing (top still 0.0 %; hands-off windows in M2/M4 read 0 ms), footprint 15.5 MB, RSS 72.2 MB. The status item
  was not exposed via Accessibility in run B (the menu bar was full; macOS left the new item unplaced), so the popover
  number in the row is run A's. Latency: no new key → effect sessions were driven for this row; the per-module numbers
  measured by the module engineers (rows above) stand.

## Verdict (v1, all 5 modules)

Memory is judged on **phys_footprint** (Activity Monitor's "Memory", what the kernel charges and jetsam acts on), with RSS
reported alongside: `ps` RSS counts the shared dyld-cache and mapped framework pages every AppKit app touches, so a bare
status-item app is already ~72 MB RSS and the SPEC's literal "RSS < 40 MB" is unachievable by construction (see "RSS vs
footprint" above). On RSS literally, every row fails (65–73 MB idle); on footprint, every row passes.

| SPEC §2 budget | Measured (source) | Result |
|---|---|---|
| Idle CPU 0.0 %, no timers/polling | 0.0 % (Final B, top, 60 s); 0 ms CPU time in the M2 and M4 60 s windows | PASS |
| Energy impact idle 0 | 0.0 (Final B; every earlier row) | PASS |
| Idle wakeups (≤ 1/60 s floor of a bare status-item app) | 1 (Final B); 0 hands-off after actions (M3, M4) | PASS |
| Memory idle, all 5 modules, < 40 MB | footprint 15.5 MB (Final B); RSS 72.2 MB | PASS (footprint) |
| Memory after popover open/close, < 40 MB | footprint 34.4 MB incl. 6 AltTab sessions (Final A); 29–31 MB popover only (Core–M4) | PASS (footprint) |
| Memory, worst cases measured | AltTab 26 thumbnails: 35.9 MB HUD open, 33.4 MB after (M2); popover + 2 AltTab + annotate + 2 full-screen copies: 38.1 MB (1x) / **43.5 MB (Retina, 7.5 MB PNG we still own on the clipboard)**, 35.7 / 36.2 MB once the clipboard changes (M4) | PASS, except the Retina case while our PNG is on the clipboard (transient, returns < 40 MB) |
| Launch → hotkeys ready < 200 ms | 93 ms median (Final B), 97 ms (Final A); first exec of a new build 465 ms once | PASS |
| Snap < 16 ms / window | key_ms 2.09 median / 6.37 max, n=39 (M1, `snap … key_ms`) | PASS |
| ⌘Tab → HUD first frame < 50 ms | 5.64 / 19.45 ms, n=25, 26 windows (M2, `hud.first_frame_ms`); 10.16 / 16.52, n=6 (Final A) | PASS |
| Key → overlay < 100 ms | 40.6 / 47.7 ms, n=47; first after launch 65–67 ms (M4, `shot overlay_ms`) | PASS |
| ⌘C → PNG on pasteboard < 150 ms (2560×1440 @2x) | 4640×2610 px screen: Retina 99.0 / 105.2 ms, 1x 38.1 / 44.2 ms; scaled to the SPEC case ≈ 120 / 45 ms (M4, `copy_ms`) | PASS |
| .app < 8 MB | 952 KB (.zip 372 KB) | PASS |
| (no SPEC budget) Finder ⌘X / ⌘V | cut_ms 15.8 / 44.5 (n=9), paste_ms 0.50 / 3.74 (n=8) (M3) | — |
| (no SPEC budget) cascade / swap | ax_ms 4.51 / 16.94 (3 windows), 1.73 / 2.32 (M1) | — |

Needs a human (docs/TESTING.md): latencies on Finder/Safari/Chrome/Electron/Terminal windows other than the scratch test
windows, gesture-tap cost while touching the trackpad, and a true cold launch after reboot.
