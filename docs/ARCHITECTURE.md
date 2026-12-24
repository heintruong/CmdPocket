# CmdPocket — Architecture (v1)

Source of truth for behaviour: `docs/SPEC.md`. This doc says **how**. Performance (SPEC §2) wins every
trade-off. Clean-room: Apple docs, SDK headers and general knowledge only (SPEC §0).

Ground rules for engineers:
- Swift 5 language mode (`// swift-tools-version: 5.9`), macOS 14, arm64, Command Line Tools only.
- No third-party packages, no resource bundles, no Swift macros except Swift Testing in tests.
- No protocol/abstraction with one implementation. No caches until a measurement asks for one.
- Disabled module = zero observers, taps, timers, allocations. Idle app = zero timers, zero polling.
- Run the app only from the signed bundle (`build.sh`); `swift run` loses TCC grants.

## 1. Targets and file layout

```
Package.swift                 targets below; products: CmdPocket, CmdPocketHelper
build.sh                      release build → bundle → sign → zip → install → relaunch (§10)
scripts/test.sh               swift test with the CLT Testing plugin flags (see below)
scripts/perf.sh               idle CPU/RSS/wakeups + latency extraction from the diag log → docs/PERF.md
scripts/make-identity.sh      creates "CmdPocket Self-Signed" (owner runs it; needs keychain password)
Packaging/Info.plist          app Info.plist template (§10)
Packaging/com.heintruong.cmdpocket.helper.plist   launchd plist for the helper (§9)
Sources/CmdPocketKit/         pure logic: Foundation + CoreGraphics only, 100% unit-tested
  Geometry.swift              AX↔AppKit rect conversion, snap layouts, layout matching, cascade,
                              stack neighbour (swap), next/prev display mapping, restore + clamp
  Hotkeys.swift               Action, ModuleID, Hotkey, defaults, HotkeyTable build + conflicts, key names
  Swipe.swift                 SwipeRecognizer state machine
  ThumbCache.swift            switcher thumbnail cache: LRU by MRU use, staleness, eviction
  Capture.swift               selection drag/resize/move math, pixel crop rect, 1x output size, export transform
  RestoreStore.swift          original-frame memory (pure dictionary logic)
  HelperProtocol.swift        @objc XPC protocol shared by app and helper
Sources/CmdPocket/            the AppKit app (executable)
  main.swift                  NSApplication bootstrap, AppDelegate, SIGTERM source, launch timing
  Registry.swift              Module protocol, ModuleRegistry, Settings keys, AppModel (ObservableObject)
  EventTap.swift              keyboard tap thread, TapState, dispatch, synthetic posting
  AX.swift                    Accessibility helper (§5)
  Support.swift               L(), Log, Permissions (checks + deep links), Toast panel
  MenuBar.swift               NSStatusItem + its NSMenu (built on press, dropped on close), AppKit row views
  Copy.swift                  shared copy: module/action names, permission and warning strings
  SettingsView.swift          SwiftUI settings window content + shortcut recorder + keep-awake controls
  Windows/WindowsModule.swift      snap, cascade, swap, restore, display move
  Windows/Slide.swift              slide animator
  Windows/Column.swift             live cascade column: ⌃⌥= / ⌃⌥-, edge-drag observer (SPEC 4.5)
  AltTab/AltTabModule.swift        MRU, session, window list, focusing
  AltTab/HUD.swift                 HUD panel + cells
  AltTab/Thumbnails.swift          SCK captures + thumbnail cache (outlives the HUD)
  AltTab/SwipeTap.swift            gesture listen tap → SwipeRecognizer
  Finder/FinderModule.swift        cut/paste
  Screenshot/ScreenshotModule.swift  hotkey → permission → capture → overlay
  Screenshot/Overlay.swift         panel, view, layers, tools, text input
  Screenshot/Export.swift          render + PNG + pasteboard + save
  KeepAwake/KeepAwakeModule.swift  display assertion, lid-closed client (XPC)
Sources/CmdPocketHelper/main.swift  root LaunchDaemon (§9), depends on CmdPocketKit (protocol only)
Tests/CmdPocketKitTests/      GeometryTests, HotkeyTests, SwipeTests, CaptureTests, RestoreTests
```

`Package.swift`: `platforms: [.macOS(.v14)]`; `.target("CmdPocketKit")`, `.executableTarget("CmdPocket",
deps: Kit)`, `.executableTarget("CmdPocketHelper", deps: Kit)`, `.testTarget("CmdPocketKitTests", deps: Kit)`.
No resources, no unsafeFlags. Tests use `import Testing` / `@Test` / `#expect`; `scripts/test.sh` is:

```sh
CLT=/Library/Developer/CommandLineTools
swift test -Xswiftc -plugin-path -Xswiftc $CLT/usr/lib/swift/host/plugins/testing \
  -Xswiftc -F -Xswiftc $CLT/Library/Developer/Frameworks \
  -Xlinker -rpath -Xlinker $CLT/Library/Developer/Frameworks "$@"
```

## 2. Localisation

Confirmed: no `.lproj`, no `Bundle.module`. In `Support.swift`:

```swift
let isVietnamese = Locale.preferredLanguages.first?.hasPrefix("vi") ?? false   // computed once
@inline(__always) func L(_ vi: String, _ en: String) -> String { isVietnamese ? vi : en }
```

SwiftUI: always `Text(verbatim: L(...))` (never a string literal, which would become a
`LocalizedStringKey` lookup). Info.plist sets `CFBundleDevelopmentRegion = vi`,
`CFBundleLocalizations = [vi, en]`, `CFBundleAllowMixedLocalizations = true` so AppKit's own strings
(text view context menu, etc.) follow the system language.

## 3. Module system and settings

```swift
protocol Module: AnyObject {          // 5 implementations
    var id: ModuleID { get }          // .windows .altTab .finder .screenshot .keepAwake (Kit)
    func start()                      // main thread; installs observers/taps it needs
    func stop()                       // main thread; removes everything, releases memory
    func handle(_ action: Action)     // called on Action.queue (main or AX.queue)
}
```

`ModuleRegistry` (main thread) owns the 5 module instances (instances are tiny; their heavy state is
created in `start()`/on use). On launch and on every settings change it:
1. starts/stops modules to match `module.*` keys;
2. builds `HotkeyTable` (Kit) from **enabled** modules' actions + user overrides;
3. publishes a new immutable `TapSnapshot { table: [UInt32: Action], modules: [ModuleID: Module] }` to
   `EventTap`; starts the tap if the table is non-empty, stops it if empty (keep-awake-only = no tap).

`Action` (Kit enum, `String` raw values used as settings keys) carries `module`, `defaultHotkey`,
`queue` (`.main` or `.ax`) and `isFixed`. Actions:
`snapLeft/Right/Top/Bottom, maximize, center, cornerTL/TR/BL/BR, restore, nextDisplay, prevDisplay,
cascadeForward, cascadeBackward, cascadeWider, cascadeNarrower, swapUp, swapDown` (windows, `.ax`);
`altTabCmd` (⌘Tab, only if `altTab.replaceCmdTab`), `altTabOpt` (⌥Tab) (altTab, `.main`);
`finderCut` ⌘X, `finderPaste` ⌘V (finder, `.ax`, **fixed**: they mirror Finder's own edit keys);
`screenshot` ⌘⇧1 (`.main`).
AltTab triggers also register `mods+⇧` as "previous". Conflict detection (Kit): two enabled actions
with the same `Hotkey` → `[Conflict]`; the recorder refuses to save a conflicting binding and the
settings UI marks it red. "Restore defaults" = remove the `hotkeys` key.

`Hotkey { keyCode: UInt16; mods: UInt8 }` where `mods` = ⌘⌥⌃⇧ bits only. Normalisation drops
`fn`, `numericPad`, caps lock and device bits (arrow keys carry fn+numpad). Table key =
`UInt32(keyCode) << 8 | mods`. Key names: static ANSI table in Kit (layout-independent).
ponytail: US-ANSI key names; use `UCKeyTranslate` if non-US users complain.

Settings (UserDefaults, `register(defaults:)` at launch; nothing else persisted):

| Key | Type | Default |
|---|---|---|
| `module.windows` / `.altTab` / `.finder` / `.screenshot` / `.keepAwake` | Bool | true |
| `hotkeys` | [String: String] action → `"keyCode:mods"`, `""` = unbound; overrides only | absent |
| `windows.displayMove` | `"keepSize"` / `"scale"` | `keepSize` |
| `windows.cascadeRatio` | Double, portrait column / visible width (SPEC 4.5) | absent = natural size |
| `windows.cascadePeek` | Double pt, cascade cluster step d (SPEC 4.2), clamped 24–200 | 48 |
| `windows.cascadePeekY` | Double pt, vertical step e, clamped 24–200 | 48 |
| `windows.cascadeMaxWidth` / `.cascadeMaxHeight` | Double pt, largest cluster window (SPEC 4.2), clamped 640–3840 / 400–2400 | 1440 / 900 |
| `altTab.replaceCmdTab` | Bool | false |
| `altTab.swipe` | Bool | false |
| `screenshot.retina` | Bool (false = 1x) | false |
| `diag.log` | Bool | true |

Keep-awake and lid-closed on/off are never persisted (SPEC §8).

UI state: one `AppModel: ObservableObject` (`@Published` module flags, keep-awake state + end date,
permission flags). Modules write it on main. No `@Observable` (avoid macro plugins in the app target).

## 4. Threading model

```
 Main thread (AppKit run loop)
   NSStatusItem, menu, settings, AltTab HUD, screenshot overlay, toasts, AppModel
   NSWorkspace notifications → TapState.frontmost; AltTab MRU
   ModuleRegistry; publishes TapSnapshot
   handles Action.queue == .main  (altTab*, screenshot)
        ▲ DispatchQueue.main.async(action)
        │
 Tap thread "cmdpocket.tap" (Thread, QoS .userInteractive, own CFRunLoop)
   keyboard CGEventTap callback: O(1) lookup, swallow, dispatch — never blocks
   gesture tap (only when altTab.swipe) → SwipeRecognizer → main
        │ AX.queue.async(action)
        ▼
 AX.queue (serial DispatchQueue, .userInitiated)
   every AX call to other apps: snap/cascade/swap/restore/display move, slide timer,
   AltTab AX enumeration + focusing, Finder focused-role check + event re-posting
   (results that touch UI hop to main)

 SCK completion queues → main (overlay image, HUD thumbnails)
 Export: global(.userInitiated) for render+PNG → main for pasteboard
 Log queue (serial, .utility): exists only after the first log write
```

Decision: AX work runs on one serial `AX.queue`, not main. A hung target app can cost up to 100 ms
per call; on main that would freeze the HUD/overlay. Serial = no locking for window state
(RestoreStore, active animations), and actions on windows execute in key-press order.
`NSScreen.screens` is not main-actor-annotated in the SDK; read it on `AX.queue` per action (no cache,
no staleness).

## 5. Keyboard event tap (`EventTap.swift`)

- Created with `CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
  options: .defaultTap, eventsOfInterest: keyDown|keyUp|flagsChanged, …)`; the run-loop source is
  added to the tap thread's run loop. Exists only while `TapSnapshot.table` is non-empty and
  `AXIsProcessTrusted()`. If creation fails (no permission) → permission row in the menu; retried on
  menu open / app activation (no polling).
- `TapState` behind one `OSAllocatedUnfairLock` (uncontended, ~20 ns): `snapshot`, `session: UInt8?`
  (AltTab hold mask), `recording: Bool`, `frontmostPID`, `finderFrontmost`, `finderSuspended` (screenshot overlay up). Main writes
  everything except `session`; the tap thread sets `session`, main only clears it when the HUD closes by click/swipe. `swallowedDown` (128-bit set of keyCodes) is
  tap-thread-only, no lock.
- Synthetic events: posted with `CGEventSource(stateID: .privateState)` and
  `eventSourceUserData = 0x434D4450` ("CMDP"), at `.cgSessionEventTap`.

Callback (load-bearing, keep exactly this shape):

```
switch type
  tapDisabledByTimeout / tapDisabledByUserInput:
      CGEvent.tapEnable(tap, true); if session != nil && hold keys released (CGEventSource.flagsState) → commit
      return event
if event[.eventSourceUserData] == MARK → return event                       // our own posts
flagsChanged: if let hold = session, mods(event) & hold != hold → session = nil; main.async(commit)
              return event                                                    // one bit test otherwise
keyUp:        if swallowedDown.remove(keyCode) → return nil; return event
keyDown:
  if session != nil && hold keys not in event.flags → session = nil; main.async(commit)   // missed release
  if recording → main.async(recorded(keyCode, mods)); swallow                // lets users record ⌘Tab etc.
  if session != nil, let a = sessionKey(keyCode, mods)   // Tab, ⇧Tab, ←, →, Esc, Return (switch, O(1))
       → swallowedDown.insert; main.async(a); return nil  (Esc/Return also end session)
  guard let action = snapshot.table[key(keyCode, mods)] else return event
  if action.module == .finder && (!finderFrontmost || finderSuspended) → return event
  if action is altTab trigger → session = trigger mods minus ⇧
  swallowedDown.insert(keyCode); action.queue.async { module.handle(action[, event copy]) }; return nil
```

- Autorepeat: held Tab produces repeated keyDowns → each is "next" via `sessionKey`. Works for free.
- Quick ⌘Tab-and-release: `open` then `commit` are queued to main in order. `open` builds the list
  with selection = index 1 (previous window) and orders the HUD in; `commit` focuses index 1 and orders
  it out. Both usually run in one run-loop turn, so Core Animation never commits a HUD frame (no flash).
- Recording is cancelled (as Esc) when another app activates, so it can't keep swallowing keys system-wide.
- Frontmost tracking: one `NSWorkspace.didActivateApplicationNotification` observer owned by
  `EventTap` (exists only with the tap) writes `frontmostPID` and `finderFrontmost`
  (bundle id `com.apple.finder`). No IPC in the callback, ever.
- Known limitation: Secure Event Input (password fields, Terminal secure entry) blinds all taps;
  hotkeys do nothing there. Documented in README.

## 6. AX helper (`AX.swift`)

- At launch: `AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.1)` — the header says the
  system-wide element sets the **global** timeout for the process, so every element gets ≤ 100 ms
  without per-element calls (refines the per-element plan).
- `focusedWindow()` = `AXUIElementCreateApplication(TapState.frontmostPID)` → `kAXFocusedWindowAttribute`.
- `frame(w)` / `setFrame(w, r)`: AX/CG coords (origin top-left of primary display). Set order
  size → position → size. If the app element's `AXEnhancedUserInterface` is true, set it false for the
  duration of the call and restore it (otherwise some apps animate frame changes slowly).
- Settle check (SPEC 4.1): after `setFrame`, `AX.queue.asyncAfter(30 ms)`: read frame, re-set if off
  by > 2 pt; again at 75 ms. (Re-set only when off, instead of unconditionally — same result, fewer AX
  calls.) Two one-shot blocks per action, nothing at idle.
- `windowID(w)`: private `_AXUIElementGetWindow(AXUIElement, UnsafeMutablePointer<CGWindowID>)`,
  resolved once with `dlsym(RTLD_DEFAULT, …)` and cast to `@convention(c)`. If nil: AltTab falls back
  to app-level focusing and RestoreStore keys by `CFHash(element)`. (dlsym instead of `@_silgen_name`:
  a missing symbol must not crash launch.)
- `windows(pid)`, `isStandard(w)` (subrole `AXStandardWindow`), `isMinimized`, `raise(w, pid)`:
  `kAXMinimizedAttribute=false` if needed → app element `kAXFrontmostAttribute=true` →
  `kAXMainAttribute=true` + `kAXRaiseAction` on the window; `NSRunningApplication.unhide()` if hidden.
  AX-based activation is chosen because macOS 14 cooperative activation may ignore
  `NSRunningApplication.activate` from a background accessory app.
- Conversion (Kit): `axRect = (x, primaryH - y - h, w, h)` where `primaryH` is the height of the
  screen whose frame origin is (0,0). Same function both ways.
- Every AX error is non-fatal: log + give up on that window. `kAXErrorCannotComplete` = app hung.

## 7. Modules

### M1 Cửa sổ (`WindowsModule`, all work on `AX.queue`)

`start()`/`stop()`: nothing to install (hotkeys come via the registry); `stop()` cancels animations and
clears RestoreStore.

- **Snap** (no animation): `focusedWindow` → `frame` → screen = screen containing the window's
  centre → `RestoreStore.record(id, current: frame)` → `Geometry.layout(.left, visible)` → `setFrame`
  → settle check. Visible frame = `NSScreen.visibleFrame` converted to AX coords.
- **RestoreStore** (Kit): `[key: (original, lastApplied)]`. `record` keeps the existing original unless
  the window's current frame ≠ `lastApplied` (user moved it by hand → current becomes the new original).
  `restore` → `Geometry.clampToScreens(original, visibleFrames)` (no intersection → nearest screen by
  centre distance, size clamped to it), then remove the entry.
  ponytail: entries for closed windows are never pruned (≈40 B each); prune on miss if it ever matters.
- **Display move**: screens ordered by (minX, minY) in AX coords, cyclic. `Geometry.matchLayout(frame,
  visible)` (2 pt tolerance) → if it matches a snap layout, apply the same layout on the target;
  else `keepSize` (size clamped, same relative centre) or `scale` (proportional to visible frames).
- **Cascade**: `CGWindowListCopyWindowInfo(.optionOnScreenOnly ∪ .excludeDesktopElements)` gives
  front-to-back order (layer 0, not ours) → screen = the one holding the frontmost window → per pid,
  `AX.windows(pid)` mapped by `windowID`, keep standard + not minimized + centre on that screen →
  `Geometry.cascade(frames, visible, reverse:)`: portrait (`h > w·1.15`) keep size, right-aligned, top,
  right-to-left; landscape (the cluster) diagonal, `Geometry.clusterLayout`: same size (W − (n−1)·d) × (H − (n−1)·e)
  capped at `windows.cascadeMaxWidth` × `windows.cascadeMaxHeight` (then the steps widen so the cluster still spans the area corner to corner),
  steps d (x) and e (y) = `windows.cascadePeek` / `windows.cascadePeekY`, all read per cascade (a step shrinks if its side would drop below
  240 pt), n = 1 → full area; forward = frontmost top-left, backward = bottom-right; each window keeps a d × e
  patch uncovered in any z-order. Cascading happens in the area beside the portrait strip; all portrait → treat all as landscape. Every
  cascade remembers each window's role (`lastLaid`) for the next one. Record originals, then slide.
- **Column split** (SPEC 4.5, `Column.swift`): a cascade with both a column and a cluster becomes the one
  `live: Live` (windows, roles, visible frame, laid frames). `Geometry.cascade(…, ratio:, portrait:)` lays it out;
  roles are fixed for the layout (a 65 % column looks landscape) and remembered per window for the next cascade
  while the window is still where we put it. ⌃⌥= / ⌃⌥- read the column windows' sizes (one AX read each), step
  `Geometry.stepColumnRatio` from that real width and re-flow. Re-flow (keys, drag settle, and a cascade with the
  saved ratio) goes through `fitColumn`: no app exposes a minimum size via AX (`AXMinimumSize` & co. answer
  kAXErrorAttributeUnsupported, checked on AppKit), so column windows that shrink get their size set and read back
  once, right after the set (never per frame); `Geometry.adoptColumnRatio` widens the equal split to the widest
  window, the cluster is laid out against that real edge and only that ratio is persisted. Those windows then take
  their final frame at once; the rest go through Slide (size once + position slide; a size animation was measured and
  dropped by the owner, docs/PERF.md). Edge drag: one `AXObserver` per column app
  (resized/moved/destroyed on the column windows only), source on the **main** run loop (always running, never
  the tap thread); the callback only hops to `AX.queue`. Our own changes are filtered by a quiet window
  (slide + 150 ms), after which the actual frames are read once and become the reference (Terminal rounds
  sizes). First user event: lazy liveness (cluster frames within 3 pt, column on the display) → else tear down.
  Then a one-shot 180 ms `DispatchSourceTimer` re-armed per event, re-armed again while the left button is down
  (never set a frame mid-drag); on settle column width += dragged window's width change → clamp → re-flow →
  persist. Same width = moved by title bar → tear down. Any other M1 action, screen change, module stop or a
  destroyed column window tears down (observer + timer gone). Idle: no timer; an AX observer costs nothing
  until the app posts.
- **Swap**: stack = standard windows on the focused window's screen with size within 3 pt of it;
  `Geometry.stackNeighbor(focused, others, .up/.down)` sorts by (minY, minX) and returns the previous/next
  one. Exchange origins (sizes are equal), slide both, then re-assert focus on the original window.
- **Slide** (`Slide.swift`): set final size once, then animate position only. One
  `DispatchSourceTimer` on `AX.queue` at 1/60 s (leeway 1 ms) exists only while
  `active: [CGWindowID: Anim]` is non-empty; each tick sets every active window's position from
  `easeOutCubic(elapsed / 0.2 s)` (time-based: slow ticks drop frames, never lengthen the animation).
  New action on a window removes its entry first (cancellation). Skip animation if distance < 8 pt or
  `NSWorkspace.shared.accessibilityDisplayShouldReduceMotion`. Any `kAXErrorCannotComplete` → remove
  entry and set the final frame once. Display link rejected (one line): we don't draw the target window,
  so vsync alignment buys nothing and it needs a run loop on this queue.

### M2 AltTab (`AltTabModule`, `HUD`, `SwipeTap`; UI on main, AX on `AX.queue`)

`start()`: `didActivateApplication` + `didTerminateApplication` observers maintaining `appMRU: [pid_t]`
(seeded from `runningApplications`, frontmost first); `SwipeTap` if `altTab.swipe`. `stop()`: remove
both, end session, release the HUD panel.

Open (main, budget < 50 ms, all cheap synchronous data):
1. `CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)`; keep layer 0,
   alpha > 0, ≥ 50×50 pt, owner is a `.regular` app, not us.
2. On-screen windows first in returned (z = MRU on this Space) order; then off-screen ones ordered by
   `appMRU` rank, stable by CG order. Cap 40 items.
3. `WindowItem { id, pid, title, icon, isMinimized=false, ax: AXUIElement? }`; title = `kCGWindowName`
   (present only with Screen Recording permission) else app name; icon = `NSRunningApplication.icon`.
4. Show HUD (NSPanel `[.borderless, .nonactivatingPanel]`, level `.popUpMenu`, created on first use and
   kept, cells are layer-backed views: icon, title, thumbnail layer), selection = 1, on the mouse's
   screen. Log `hud.firstFrame` from `CATransaction` completion.

Fill-in (async, never blocks the first frame; dropped if the session ended — session token):
- `AX.queue`: per pid with off-screen items, `AX.windows(pid)` → `windowID` match → set `ax`,
  `isMinimized` (badge), AX title. Off-screen items with no AX match and no title are dropped
  (they are usually invisible helper windows); those with a title stay (other Space).
- Thumbnails (only with Screen Recording; `Thumbnails`, owned by the running module, freed on stop): a cache of
  ≤ 30 `CGImage`s keyed by window id (Kit `ThumbCache`: LRU by switcher MRU order, staleness, eviction) outlives the
  HUD, so cards are built with their cached image before the first frame; then every listed window whose image is
  > 1 s old is re-captured and swapped in with a 0.15 s `CATransition` fade (icon tile → image likewise). Captures:
  `SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)` once per burst of requests (also
  drops cache entries of windows that no longer exist; a failed capture drops its entry) → `SCScreenshotManager.
  captureImage(contentFilter: SCContentFilter(desktopIndependentWindow:))`, aspect-fit in the HUD well of the last
  layout × backing scale, `showsCursor=false`, `ignoreShadowsSingleWindow=true`; ≤ 4 in flight (the capture service
  runs them serially, ~20 ms each). Event-driven fill, no timer: switcher open (urgent, before queued work) and
  `didActivateApplication` → the app just left gets its ≤ 3 front on-screen windows captured as last drawn. Queued
  work finishes after the HUD closes. Minimized windows keep the icon. Close → cards and `ax` refs released, panel kept empty.

Commit: `AX.raise` on `AX.queue` (unminimize, frontmost, main, raise); no AX element (other Space
without AX exposure, or the app refuses AX) → activate the owning app only (documented limitation).
App activation = AX `kAXFrontmostAttribute`; if the app answers an error (an Electron app was seen answering
`kAXErrorAPIDisabled` to a trusted client) → `NSRunningApplication.activate()`. Esc → close, no focus.

Swipe (`SwipeTap`, only while `altTab.swipe`): second tap on the tap thread, `.listenOnly`, mask
`1 << 29` (NSEventTypeGesture). Callback: `NSEvent(cgEvent:)?.allTouches()` → `[(id, normalizedPosition)]`
→ `SwipeRecognizer.feed(t, touches)` (Kit) → emits `.begin(dir)`, `.step(dir)`, `.end` → main.
Recognizer: active only with exactly 3 touches; accumulates mean Δx; a step fires when |Δx| ≥ 0.10
(normalized) and |Δx| > 2|Δy|, then resets the accumulator; touch count ≠ 3 while active → `.end`
(commit). Thresholds are `SwipeRecognizer.Config` constants (calibration knob, not a setting).
Settings hint: set macOS 3-finger gestures to 4 fingers.

### M3 Finder cut/paste (`FinderModule`, `AX.queue`)

No observers while idle (only kqueue sources while a paste is unconfirmed); uses `TapState.finderFrontmost`. The tap swallows ⌘X/⌘V only when Finder
is frontmost and hands `handle` a copy of the event. Off-callback:

1. Text check: Finder app element → `kAXFocusedUIElementAttribute` → role ∈ {AXTextField, AXTextArea,
   AXComboBox} or subrole AXSearchField → **re-post** the original key (down+up, marked) and stop.
   AX timeout/error → re-post too (safe default = native behaviour).
2. ⌘X: `before = NSPasteboard.general.changeCount`; post marked ⌘C (down+up). Wait for Finder's copy
   with one-shot checks at 30/60/120/240 ms on `AX.queue` (bounded, only during the action — there is no
   pasteboard notification on macOS). On change: `count` = file URLs on the pasteboard
   (`readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])`); count > 0 →
   `cut = CutState(changeCount, count)` + toast "Đã cắt N mục". No change by 240 ms → nothing selected, no state.
3. ⌘V: `cut != nil && changeCount == cut.changeCount` → post marked ⌥⌘V (Finder "Move Item Here")
   and confirm asynchronously (Finder may show its collision dialog; Dừng moves nothing): a
   `DispatchSource.makeFileSystemObjectSource` (`.write/.delete/.rename`, `O_EVTONLY`) per distinct source
   folder re-checks the cut's source paths on each event, plus one 5-min one-shot timeout. All gone →
   toast "Đã chuyển N mục", `cut = nil`. Timeout with some gone → "Đã chuyển k/N mục", pasteboard + cut
   narrowed to what's left. None gone → silent, cut kept. A newer ⌘V settles the old watch first.
   Else (no valid cut) re-post plain ⌘V. Copying anything else bumps `changeCount`, so the cut state
   invalidates itself — no observation.

No AppleScript, no Automation permission. Known edge: a key typed within ~5 ms after ⌘X/⌘V can land
before the re-posted event (accepted).

### M4 Chụp màn hình (`ScreenshotModule`, `Overlay`, `Export`; main)

1. Hotkey → `CGPreflightScreenCaptureAccess()`; false → no overlay, toast + open the Screen Recording
   pane (`CGRequestScreenCaptureAccess()` on first ask). Overlay already open → ignore.
2. Target screen = `NSScreen` containing `NSEvent.mouseLocation`.
3. Capture: macOS ≥ 15.2 → `SCScreenshotManager.captureImage(in: screenRectInDisplaySpace)` (no
   `SCShareableContent` enumeration — that enumeration is the expensive part). macOS 14.x →
   `SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)` → `SCDisplay` by
   `NSScreenNumber` → `SCContentFilter(display:excludingWindows: [])`, config width/height = points ×
   `backingScaleFactor`, `showsCursor=false`, `captureResolution=.best`. Gate: verify on day 1 that
   `captureImage(in:)` returns full backing resolution; if not, use the 14.x path everywhere.
   Nothing is prefetched (idle cost stays 0).
4. Overlay: `NSPanel` subclass `[.borderless, .nonactivatingPanel]`, `canBecomeKey = true`, level
   `.screenSaver`, frame = screen frame, opaque, no shadow, created per capture. It becomes key without
   activating the app (cooperative activation can't block it) so keys and the IME reach it.
   Layers: base `CALayer.contents = CGImage` (uploaded once, never redrawn); dim = `CAShapeLayer`
   even-odd path (screen minus selection, black 40 %); selection border + handles; size label
   `CATextLayer`; toolbar = small AppKit view shown next to the selection after the first drag.
   Cursor: crosshair. All updates are layer property changes inside `CATransaction` with actions disabled.
5. Selection (Kit `Capture`): drag-create, edge/corner resize, move, Space-held move, normalise,
   clamp to screen, snap to whole points. Tab → next screen: capture that screen on demand, move the
   panel, drop the previous image.
6. Annotations (app target, `Overlay.swift`): `enum Annotation { pen([CGPoint]), arrow(a,b), rect(r),
   text(NSAttributedString, origin), pixelate(r) }` + colour + width, in overlay points. Live: one
   `CAShapeLayer` per vector annotation (pen appends points); `⌘Z` pops the last annotation and its
   layer. Text: an `NSTextView` subview while editing (system IME, Telex/VNI), committed to a
   `CATextLayer` with the same attributed string. Pixelate (preview == export, pure CG, no Core Image):
   draw the region into a small context (region/12 px, `.high` interpolation), set it as layer contents
   with `magnificationFilter = .nearest`.
7. Export (`Export.swift`), ⌘C / Copy / double-click / ⌘S: `orderOut` the overlay immediately, then on a
   background queue: `crop = image.cropping(to: Capture.pixelRect(sel, scale))` (no copy) →
   bitmap context of output size (1x: selection points; Retina: pixels) with the source image's
   colour space and `premultipliedFirst | byteOrder32Little` (no conversion) → draw crop → apply
   `Capture.exportTransform(sel, outputScale)` → draw annotations (vector, via `NSGraphicsContext`
   wrapping the CGContext so text uses the same attributed string) → `CGImageDestination` PNG →
   main: `pb.declareTypes([.png], owner: nil); pb.setData(png, forType: .png)` (PNG only, no TIFF) →
   `NSSound(named: "Tink")`. ⌘S additionally writes
   `~/Downloads/Screenshots/Screenshot_yyyy-MM-dd_HH.mm.ss.png` (dir created on demand,
   `en_US_POSIX` formatter). Esc = close.
8. Release: close sets the panel reference to nil, every layer's `contents = nil`, annotations and the
   `CGImage` dropped. SCK images are IOSurface-backed and export buffers are large (mmap) allocations,
   so RSS returns on release.

Rejected (one line): lazy pasteboard promise — keeps the full-res image alive in RSS.

### M5 Giữ máy thức (`KeepAwakeModule`, main)

- Display: `IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleDisplaySleep, kIOPMAssertionLevelOn,
  name, &id)`. On = until turned off (no durations, owner decision 2026-11-24), so no timer at all.
- Lid-closed: `HelperClient` (in the same file): `NSXPCConnection(machServiceName:
  "com.heintruong.cmdpocket.helper", options: .privileged)`, created only when the toggle is used.
  First use: `SMAppService.daemon(plistName: "com.heintruong.cmdpocket.helper.plist").register()`;
  status `.requiresApproval` → `SMAppService.openSystemSettingsLoginItems()` + explanation.
  The connection stays open while "on" (the helper's crash safety relies on it). UI warning about heat.
- Lid panel: SleepDisabled keeps the Mac awake but leaves the built-in panel lit on lid close when nothing else is
  connected. While `model.lidClosed` is true (its `didSet` calls `watchLid`), `IOServiceAddInterestNotification`
  (`kIOGeneralInterest` on IOPMrootDomain, port on the main queue) receives `kIOPMMessageClamshellStateChange`
  (bit 0 = closed; decoding + decision in Kit `Clamshell`). Close, no external display → run `/usr/bin/pmset
  displaysleepnow` once (no root; measured with a real lid on macOS 27: `IORequestIdle` on IODisplayWrangler returns
  success with no effect, SkyLight `SLSDisplayManagerRequestDisplaysIdle()` returns 1002 without arguments). Open → `IOPMAssertionDeclareUserActivity` wakes it. External display →
  nothing (macOS clamshell mode darkens the built-in panel). Display sleep isn't persistent state (lid open or any
  input wakes it), so lid-mode off / quit / crash have nothing to restore. Logs `awake.lid clamshell closed|open
  external=… action=…` and, 2 s after a close, `awake.lid after-close builtin=on|off|gone asleep=…`.
- Launch: off the launch path (utility queue, after "ready"), read the setting without root via
  `IOPMCopySystemPowerSettings()` (exported by IOKit, not in public headers → `dlsym`) key
  `"SleepDisabled"`; if true and `SMAppService` status is `.enabled` → connect and send `set(false)`.
  So the helper is spawned at launch only when a stale "on" exists.
- Quit: `applicationShouldTerminate` → if lid-closed is on, `synchronousRemoteObjectProxyWithErrorHandler`
  `set(false)` (reply waited, 2 s cap) → `.terminateNow`. Display assertion dies with the process.

`stop()` of the module = release assertion, cancel timer, send `set(false)` if on, drop the connection.

## 8. Menu bar, menu, settings, permissions, log, toast

- `NSStatusItem` (variable length) with SF Symbol `command` / `command.circle.fill` while either
  keep-awake switch is on; `image.isTemplate = true`.
- Menu (UI §2): the button acts on mouse-down; the press builds an `NSMenu`, sets it as `statusItem.menu` and
  calls `button.performClick` (system placement, highlight of the item, material, keyboard). `menuDidClose`
  sets `statusItem.menu = nil` and drops every reference, so nothing exists while closed (verified with `heap`).
  Rows needing an icon/switch are `NSMenuItem.view` with a small AppKit view (no SwiftUI hosting: open ~50 ms,
  ~10 MB first-open footprint vs ~16 MB for the old SwiftUI popover). The menu neither redraws view items on
  highlight nor sends their action on Return, so `menu(_:willHighlight:)` tracks the highlight and makes the
  row first responder (its `keyDown` handles Return). Action rows store the action, `cancelTracking()`, and run
  it from `menuDidClose` via the main queue. While the menu tracks, the main run loop is in event-tracking mode:
  model changes reach the open menu through `objectWillChange` → main queue (common modes); programmatic opens
  (`show()`: first launch, capture without Screen Recording) are deferred with `RunLoop.main.perform`, never
  started inside a main-queue block (that would hold back every main-queue block until the menu closes).
- Settings: an `NSWindow` with `NSHostingView`, created on open, `isReleasedWhenClosed = false` and our
  reference nilled in `windowWillClose`. Tabs: modules on/off, per-module options, shortcuts,
  permissions, diag log. Shortcut recorder: sets `TapState.recording = true`; the tap delivers the next
  keyDown (so ⌘Tab/⌘⇧1 can be recorded), Esc cancels; Kit validates conflicts before saving.
- Permissions: `AXIsProcessTrusted()`, `CGPreflightScreenCaptureAccess()`, re-checked on menu open
  and `NSApplication.didBecomeActiveNotification` (no polling). Deep links:
  `x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility` and
  `…?Privacy_ScreenCapture`. After a new Screen Recording grant macOS may need a relaunch: offer
  "Thoát & mở lại".
- Log (`Support.swift`): `Log.on` mirrors `diag.log`. `Log.write(_ s: @autoclosure () -> String)`
  evaluates nothing when off; when on, a serial utility queue appends to
  `~/Library/Logs/CmdPocket/CmdPocket.log` (FileHandle opened on first write; truncated at open if > 5 MB).
  Line format: `<ms since process start> <event> k=v…`. Nothing is logged at idle.
- Toast: a small non-activating, mouse-ignoring panel created on show, ordered out and released by one
  `asyncAfter(1.2 s)`.
- SIGTERM: `signal(SIGTERM, SIG_IGN)` + `DispatchSource.makeSignalSource(.main)` → `NSApp.terminate`
  (so `build.sh`'s `pkill` runs the lid-closed cleanup). Zero idle cost (kqueue).

## 9. Privileged helper and XPC

- Plist `Contents/Library/LaunchDaemons/com.heintruong.cmdpocket.helper.plist`:
  `Label` = `com.heintruong.cmdpocket.helper`, `BundleProgram` = `Contents/MacOS/CmdPocketHelper`,
  `MachServices` = `{com.heintruong.cmdpocket.helper: true}`,
  `AssociatedBundleIdentifiers` = `[com.heintruong.cmdpocket]`. No RunAtLoad/KeepAlive (on-demand).
- Protocol (Kit): `@objc(CmdPocketHelperProtocol) protocol HelperProtocol { func setLidSleepDisabled(_ on:
  Bool, reply: @escaping (Bool) -> Void) }`. Nothing else is exported.
- Helper `main.swift`: `NSXPCListener(machServiceName:)`,
  `listener.setConnectionCodeSigningRequirement(req)`, delegate exports one object per connection,
  `dispatchMain()`.
- Requirement, derived at runtime from the helper's **own** signature (no build-time generation):
  `SecCodeCopySelf` → `SecCodeCopyStaticCode` → `SecCodeCopySigningInformation(kSecCSSigningInformation)`
  → leaf of `kSecCodeInfoCertificates` → SHA-1 of `SecCertificateCopyData` (CryptoKit `Insecure.SHA1`) →
  `identifier "com.heintruong.cmdpocket" and certificate leaf = H"<hex>"`. App and helper are signed by
  the same identity in the same build, so "same leaf cert + app identifier" = "our app".
  Ad-hoc signing: there is no certificate (and the app's cdhash depends on the embedded helper, so it
  can't be pinned) → the helper rejects every connection; the app hides the lid-closed switch behind
  "Cần ký bằng identity CmdPocket Self-Signed". Never accept unauthenticated root commands.
- Mechanism (no subprocess): `IOPMSetSystemPowerSetting(CFSTR("SleepDisabled"), kCFBoolean…)` — exported
  by IOKit (`IOKit.tbd`) but not in public headers (`kIOPMSleepDisabledKey` is private) → resolve via
  `dlsym`, then verify with `IOPMCopySystemPowerSettings()`. If the symbol is missing or verification
  fails → fallback `/usr/bin/pmset -a disablesleep 1|0` via `Process` (helper only, not a hot path).
- Crash safety: the helper tracks connections that turned it on; a connection's
  `invalidationHandler`/`interruptionHandler` → `set(false)`; when no connections remain → `exit(0)`.
  App crash → kernel closes the port → invalidation → off. Helper crash or reboot → the app's launch
  check (§7 M5) turns it off. Never remembered across launches.

## 10. Build and packaging (`build.sh`)

1. `swift build -c release --arch arm64 --product CmdPocket` and `--product CmdPocketHelper`.
2. Assemble `build/CmdPocket.app`:
   `Contents/Info.plist`, `Contents/MacOS/CmdPocket`, `Contents/MacOS/CmdPocketHelper`,
   `Contents/Library/LaunchDaemons/com.heintruong.cmdpocket.helper.plist`. `strip -x` both binaries.
3. Identity = `CmdPocket Self-Signed` if `security find-identity -v -p codesigning` lists it, else `-`
   (ad-hoc) with a loud warning (TCC grants reset each build; lid-closed unavailable).
4. Sign inside-out, no `--deep`, hardened runtime, no entitlements (not sandboxed, no special rights):
   `codesign -f -s "$ID" -o runtime -i com.heintruong.cmdpocket.helper Contents/MacOS/CmdPocketHelper`
   then `codesign -f -s "$ID" -o runtime build/CmdPocket.app`; `codesign --verify --strict` both.
5. `ditto -c -k --keepParent` → `build/CmdPocket.zip`.
6. Install: `pkill -TERM -x CmdPocket`, wait for exit (≤ 3 s), `ditto` to `/Applications/CmdPocket.app`,
   `open` it.

Info.plist: `CFBundleIdentifier com.heintruong.cmdpocket`, `CFBundleExecutable CmdPocket`,
`CFBundleName CmdPocket`, `CFBundlePackageType APPL`, `CFBundleShortVersionString`/`CFBundleVersion`
(substituted by build.sh), `LSMinimumSystemVersion 14.0`, `LSUIElement true`,
`NSHighResolutionCapable true`, `LSApplicationCategoryType public.app-category.utilities`,
`CFBundleDevelopmentRegion vi`, `CFBundleLocalizations [vi, en]`, `CFBundleAllowMixedLocalizations true`,
`NSScreenCaptureUsageDescription` (VI text; harmless where the OS ignores it), `CFBundleIconFile AppIcon`
(`Contents/Resources/AppIcon.icns`, drawn by `Packaging/make-icon.swift`). No `CFBundleIconName`: that names an
asset-catalog icon and there is no `Assets.car` (CLT has no `actool`).

## 11. Startup path (budget < 200 ms)

`main.swift`: `NSApplication.shared`, delegate, `run()`. `applicationDidFinishLaunching`:
register defaults → AX global timeout → status item (symbol image only) → `ModuleRegistry.apply()`
(module `start()`s are observer registrations) → `EventTap.start()` (spawn thread, create tap) → the tap
thread logs `ready launch_ms=<now − p_starttime>` once its run loop runs (`sysctl` `KERN_PROC_PID`,
`kinfo_proc.kp_proc.p_un.__p_starttime`) → SIGTERM source. Deferred to after ready: lid-closed stale
check. Not touched at launch: SwiftUI views, ScreenCaptureKit, CGWindowList, IOKit SPI, the helper.

## 12. Performance budgets — how met, how measured

All latency events are logged with `CLOCK_UPTIME_RAW` ms and the triggering `CGEvent.timestamp`
(ns since boot, same clock) so `scripts/perf.sh` computes key → effect from the log. Results go to
`docs/PERF.md` after each module.

| Budget | How it is met | How it is measured |
|---|---|---|
| Idle CPU 0.0 %, energy 0 | Event-driven only: taps, NSWorkspace notifications, signal source, XPC. Timers exist only during an action (settle checks, slide, Finder wait, toast) or while a timed assertion runs (one wake at expiry). No countdown UI. | `top -l 2 -s 60 -pid $PID -stats pid,cpu,idlew,power` (2nd sample: cpu 0.0, idlew 0) after 2 min idle, menu closed, all modules on, lid-closed off |
| RSS < 40 MB idle, 5 modules | No SwiftUI until Settings opens; the menu and its views released on close; screenshot image/annotations released on close; only cache: ≤ 30 AltTab thumbnails (~50 KB each); AltTab HUD panel kept empty | `ps -o rss= -p $PID` after 60 s idle at: fresh launch; after menu open/close; after a Retina screenshot; after an AltTab session with thumbnails. Cross-check `footprint $PID` |
| Launch → hotkeys ready < 200 ms | §11: only observers + tap at launch, everything else lazy | `ready launch_ms=` log line (process start time from `sysctl kern.proc.pid`), median of 10 cold launches |
| Snap < 16 ms / window | Cached frontmost pid, 1 AX read + 3 AX writes, no window enumeration, no animation, `AX.queue` never blocked by UI | Log `snap dur=` from event timestamp to `setFrame` return; Finder, Safari, Chrome, Electron, Terminal |
| ⌘Tab → HUD frame < 50 ms | First frame from CGWindowList + icons + CG titles only; panel reused; AX + SCK strictly after | Log `hud.firstFrame` in the `CATransaction` completion after `orderFront`, minus event timestamp, with 20+ windows |
| Key → overlay < 100 ms | `captureImage(in:)` without content enumeration; image set as layer contents (no redraw); simple panel | Log `overlay.shown` (CATransaction completion) minus event timestamp; first capture after launch reported separately |
| ⌘C → PNG on pasteboard < 150 ms (2560×1440 @2x region) | Overlay hidden first; zero-copy crop; context matches source format; annotations drawn once; ImageIO PNG; PNG only | Log `export.pasteboard` (after `setData`) minus ⌘C event timestamp, both 1x (2560×1440 out) and Retina (5120×2880 out) |
| .app < 8 MB | No resources, no icon, stripped release binaries, system frameworks only | `du -sk build/CmdPocket.app` in build.sh output |

## 13. Risks and unknowns — verify in week 1 (spike each before building the module)

1. **SCK latency**: cold first capture (replayd connection) may exceed 100 ms; check that
   `captureImage(in:)` returns backing-scale pixels. Fallback ordering: 14.x filter path everywhere.
2. **⌘Tab at session tap**: confirm a head-inserted session tap sees and can swallow ⌘Tab before the
   Dock's switcher. Fallback: `.cghidEventTap` (same permission).
3. **SMAppService + self-signed cert**: daemon registration/approval and launchd launch with a
   non-Developer-ID signature; whether re-approval is needed after each rebuild. Ad-hoc: feature off by design.
4. **`IOPMSetSystemPowerSetting("SleepDisabled")`** on current macOS (root, lid closed, no external
   display) and whether it persists across reboot (launch check covers it). Fallback pmset.
5. **Cooperative activation**: AX `kAXFrontmostAttribute` + raise focuses the right window, incl.
   minimized, hidden and other-Space apps.
6. **IME in a non-activating key panel**: Vietnamese Telex/VNI in the `NSTextView`; the overlay
   receiving ⌘C/⌘S/Esc without the app becoming active.
7. **Gesture events in a listen-only tap**: delivered at all? need Input Monitoring
   (`CGPreflightListenEventAccess`)? Fallback: `.defaultTap` that returns events unchanged (AX
   permission only). `NSEvent(cgEvent:)` on the tap thread.
8. **SwiftUI residual RSS** after popover close; if > budget, rebuild popover in AppKit. → Done differently:
   the popover became a native `NSMenu` with AppKit rows (2026-11-26), +10 MB first open instead of +16.
9. **Retina PNG encode** 5120×2880 may exceed 150 ms; try `kCGImagePropertyPNGCompressionFilter =
   IMAGEIO_PNG_FILTER_NONE`; report 1x and Retina separately.
10. **Other-Space windows**: CGWindowList heuristics (layer/alpha/size/title) for windows AX won't
    expose; junk entries or missing windows; titles need Screen Recording.
11. **`_AXUIElementGetWindow`** availability (dlsym-guarded) and `AXEnhancedUserInterface` toggling
    side effects (VoiceOver users).
12. **Visible frame changes** (Dock auto-hide/move) read live per action — confirm `NSScreen` values are
    fresh off main without a notification round-trip.
13. Secure Event Input blinds the tap (limitation, README).

## 14. Build order

Kit + tests → EventTap + registry + menu bar (perf script, idle baseline) → M1 → M5 (display) →
M3 → M2 (keyboard, then swipe) → M4 → lid-closed helper → packaging polish. Spikes 1, 2, 3, 6 first.
Update `docs/PERF.md` after each module.
