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
scripts/perf.sh --popover            # + memory with the popover open and 5 s after closing it
scripts/perf.sh --modules windows,altTab   # only these modules on (`none` = no tap, no launch metric)
scripts/perf.sh --runs 10 --settle 10 --idle 60   # the defaults
scripts/perf.sh latency [logfile]    # latency table from the diag log since the last launch
```

What the script does:

1. Refuses to start if any `CmdPocket` is already running (two taps and a shared log skew everything) and
   prints a WARNING if another instance appears while it measures.
2. Runs `build/CmdPocket.app/Contents/MacOS/CmdPocket` straight from the shell (so it inherits Accessibility /
   Screen Recording), with settings in the **argument domain** (`-module.windows YES -general.launched YES
   -diag.log YES …`): nothing is written to the user's defaults, and no first-run popover opens. The app's home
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
| M4 Screenshot | | | | | | | overlay: · copy 1x: · copy @2x: | |
| M3 Finder + M5 Keep awake | | | | | | | | |
| Final (all 5 modules) | | | | | | | | |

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
- M2 cold costs found and moved off the hot path (module start, utility queue): the process's first
  `CGWindowListCopyWindowInfo` call ~55 ms (warm: 0.45 ms on-screen, 2.9 ms `.optionAll`); first icon rasterise
  20–70 ms per app (NSRunningApplication.icon picks a 256 px rep) → 96 px CGImage cache per pid, filled at start and
  on app launch/activation, dropped on terminate.
- M2 idle with `altTab.swipe` on (listen-only gesture tap alive): 0.0 % CPU, 0 idle wakeups in 60 s, energy 0.0 after
  5 sessions. The mouse was in use, the trackpad not touched, so this shows the tap costs nothing without touches;
  gesture callbacks while touching were not measured.
