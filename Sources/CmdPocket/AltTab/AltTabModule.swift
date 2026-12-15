import AppKit
import CmdPocketKit

/// One switcher entry. `ax` is filled for windows found via Accessibility (off-screen/minimised ones);
/// on-screen ones are resolved at commit.
struct WindowItem {
    let id: CGWindowID
    let pid: pid_t
    var title: String
    let app: String
    var icon: CGImage?
    let bounds: CGRect
    var titled = true
    var minimized = false
    var ax: AXUIElement?
}

/// M2 Chuyển cửa sổ (SPEC §5, ARCHITECTURE §7). Session state, MRU and the HUD live on main; AX on `AX.queue`.
final class AltTabModule: Module {
    let id = ModuleID.altTab

    private var observers: [NSObjectProtocol] = []
    private var appMRU: [pid_t] = []             // regular apps, most recently activated first
    private var icons: [pid_t: CGImage] = [:]    // 96 px; rasterising an app icon cold costs 20–70 ms (PERF.md)
    private var hud: HUD?
    private var thumbs: Thumbnails?             // cache outlives the HUD, freed on stop
    private var swipe: SwipeTap?

    private var started = false   // a stop() before start()'s deferred block runs must keep observers off
    private var isOpen = false
    private var token = 0
    private var items: [WindowItem] = []
    private var sel = 0
    private var swiping = false            // this session was opened by a 3-finger swipe
    private var stable = StableOrder()     // swipe order, kept for the app's life
    private var seen: [CGWindowID: Int] = [:]   // window → tick when it was last its app's front window (SwitcherMRU)
    private var tick = 0

    func start() {
        started = true
        // After apply() returns, i.e. after the tap is live: NSWorkspace stays off the launch → ready path.
        DispatchQueue.main.async { [self] in
            guard started, observers.isEmpty else { return }
            let ws = NSWorkspace.shared, nc = ws.notificationCenter
            let apps = ws.runningApplications.filter { $0.activationPolicy == .regular }
            let front = ws.frontmostApplication?.processIdentifier
            appMRU = apps.map(\.processIdentifier).filter { $0 == front } + apps.map(\.processIdentifier).filter { $0 != front }
            func app(_ n: Notification) -> NSRunningApplication? { n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication }
            thumbs = Thumbnails()
            thumbs!.onImage = { [weak self] id, img in self?.hud?.setThumb(img, id) }
            observers = [
                nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
                    guard let self, let a = app(n), a.activationPolicy == .regular else { return }
                    if let left = appMRU.first, left != a.processIdentifier { leaving(left) }
                    appMRU.removeAll { $0 == a.processIdentifier }
                    appMRU.insert(a.processIdentifier, at: 0)
                    warmIcons([a])
                },
                nc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] n in
                    guard let self, let a = app(n), a.activationPolicy == .regular, !appMRU.contains(a.processIdentifier) else { return }
                    appMRU.append(a.processIdentifier)
                    warmIcons([a])
                },
                nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] n in
                    guard let self, let pid = app(n)?.processIdentifier else { return }
                    appMRU.removeAll { $0 == pid }
                    icons[pid] = nil
                },
            ]
            // The process's first CGWindowList call costs ~55 ms (PERF.md): pay it now, not on the first ⌘Tab.
            DispatchQueue.global(qos: .utility).async { _ = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) }
            warmIcons(apps)
        }
    }

    func stop() {
        started = false
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers = []
        end()
        appMRU = []
        icons = [:]
        hud = nil
        thumbs = nil
        setSwipe(false)
    }

    func handle(_ action: Action, event: CGEvent?) {
        open(forward: !(event?.flags.contains(.maskShift) ?? false), t0: event?.timestamp ?? clock_gettime_nsec_np(CLOCK_UPTIME_RAW))
    }

    /// Hold-session keys from the tap (main thread).
    func session(_ key: SessionKey) {
        switch key {
        case .next: step(true)
        case .prev: step(false)
        case .commit: commit()
        case .cancel: end()
        }
    }

    /// Main thread; the registry turns the gesture tap on/off with `altTab.swipe`.
    func setSwipe(_ on: Bool) {
        if on {
            if swipe == nil { swipe = SwipeTap { [weak self] in self?.swiped($0) } }
            swipe!.start()   // no-op if running; retries after an Accessibility grant
        } else {
            swipe?.stop()
            swipe = nil
        }
    }

    private func swiped(_ e: SwipeRecognizer.Event) {
        Log.write("swipe.event \(e) open=\(isOpen)")
        switch e {
        case .begin(let forward): open(forward: forward, t0: clock_gettime_nsec_np(CLOCK_UPTIME_RAW), swipe: true)
        case .step(let forward): step(forward)
        case .end:
            EventTap.shared.endSession()
            commit()
        }
    }

    // MARK: session

    private func open(forward: Bool, t0: UInt64, swipe: Bool = false) {
        if isOpen { return step(forward) }
        isOpen = true
        swiping = swipe
        token &+= 1
        // Our own windows (Settings, 2FA) count too: we're an accessory app, so not in appMRU. The HUD, toast and
        // capture overlay sit above layer 0 and never qualify.
        let regular = Set(appMRU).union([getpid()])
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        items = info.compactMap { d in
            guard var it = Self.item(d, regular: regular) else { return nil }
            it.icon = icon(it.pid)
            return it
        }
        let keep = SwitcherPopup.keep(items.map { ($0.pid, $0.titled, $0.bounds) })
        items = zip(items, keep).filter(\.1).map(\.0)
        if let f = items.first { markFront(f.id) }   // the focused window, even after a switch inside one app
        items = SwitcherMRU.order(items.map { ($0.id, $0.pid) }, seen: seen).map { items[$0] }
        // "Only windows on the current display": filter by CG bounds (no AX), HUD on that display.
        var display: (index: Int, screens: [CGRect], screen: NSScreen)?
        if Settings.d.bool(forKey: "altTab.currentDisplayOnly") {
            let screens = NSScreen.screens, h = screens.first?.frame.height ?? 0
            let rects = screens.map { Geometry.flip($0.frame, primaryHeight: h) }
            let mouse = Geometry.flip(CGRect(origin: NSEvent.mouseLocation, size: .zero), primaryHeight: h).origin
            let i = SwitcherDisplay.current(front: items.first { $0.pid == appMRU.first }?.bounds, mouse: mouse, screens: rects)
            if screens.indices.contains(i) {
                display = (i, rects, screens[i])
                items = items.filter { SwitcherDisplay.isOn($0.bounds, display: i, screens: rects) }
            }
        }
        if swipe {
            // Stable order (focus changes don't reshuffle it); start from the focused window, one step its way.
            let focused = items.first?.id
            items = stable.order(items.map(\.id)).map { items[$0] }
            if let f = items.firstIndex(where: { $0.id == focused }) {
                sel = SwitcherStep.next(f, count: items.count, forward: forward, wrap: false)
            } else {
                sel = forward ? 0 : max(items.count - 1, 0)
            }
        } else {
            sel = items.count < 2 ? 0 : forward ? 1 : items.count - 1
        }
        let tk = token
        // One hop later, so a commit already queued behind this open (quick ⌘Tab-and-release) runs first: no HUD flash.
        DispatchQueue.main.async { [self] in
            guard isOpen, token == tk else { return }
            if hud == nil {
                hud = HUD()
                hud!.cached = { [weak self] in self?.thumbs?.image($0) }
                hud!.onClick = { [weak self] i in
                    EventTap.shared.endSession()
                    self?.sel = i
                    self?.commit()
                }
            }
            hud!.show(items, selection: sel, t0: t0, on: display?.screen)
            thumbs?.box = hud!.wellPixels
            thumbs?.refresh(items, urgent: true)
            appendOffscreen(tk, display: display.map { ($0.index, $0.screens) })
        }
    }

    private func step(_ forward: Bool) {
        guard isOpen, !items.isEmpty else { return }
        sel = SwitcherStep.next(sel, count: items.count, forward: forward, wrap: !swiping)
        hud?.select(sel)
    }

    private func commit() {
        guard isOpen else { return }
        let item = items.indices.contains(sel) ? items[sel] : nil
        let shown = hud?.isVisible ?? false
        end()
        guard let item else { return }
        if item.pid == getpid() {   // our own window: AppKit directly, no AX round trip into ourselves
            guard let w = NSApp.window(withWindowNumber: Int(item.id)) else { return }
            if w.isMiniaturized { w.deminiaturize(nil) }
            NSApp.activate(ignoringOtherApps: true)
            w.makeKeyAndOrderFront(nil)
            return
        }
        let t0 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        AX.queue.async {
            let w = item.ax ?? AX.windowsByID(pid: item.pid)[item.id]
            if let w {
                AX.raise(w, pid: item.pid)
            } else {   // not exposed via AX (another Space, or the app refuses AX): activate the app only
                AX.activate(pid: item.pid)
            }
            let ms = Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) &- t0) / 1e6
            Log.write("alttab focus_ms=\(String(format: "%.2f", ms)) hud=\(shown ? 1 : 0) ax=\(w != nil ? 1 : 0) pid=\(item.pid)")
        }
    }

    private func end() {
        isOpen = false
        items = []
        hud?.close()
    }

    // MARK: window list

    #if DEBUG
    /// Test hook (as in WindowsModule): list only this pid's windows, never the user's.
    private static let testPID = ProcessInfo.processInfo.environment["CMDPOCKET_TEST_PID"].flatMap { pid_t($0) }
    #else
    private static let testPID: pid_t? = nil
    #endif

    /// A CGWindowList entry that can be switched to: layer 0, visible, ≥ 50×50 pt, owned by a regular app.
    private static func item(_ d: [String: Any], regular: Set<pid_t>) -> WindowItem? {
        guard d[kCGWindowLayer as String] as? Int == 0, (d[kCGWindowAlpha as String] as? Double ?? 0) > 0,
              let pid = d[kCGWindowOwnerPID as String] as? pid_t, regular.contains(pid), testPID == nil || pid == testPID,
              let id = d[kCGWindowNumber as String] as? CGWindowID,
              let b = d[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b as CFDictionary),
              r.width >= 50, r.height >= 50
        else { return nil }
        let app = d[kCGWindowOwnerName as String] as? String ?? ""
        let name = d[kCGWindowName as String] as? String ?? ""   // needs Screen Recording
        return WindowItem(id: id, pid: pid, title: name.isEmpty ? app : name, app: app, bounds: r, titled: !name.isEmpty)
    }

    /// Minimised (and any other AX-visible off-screen) windows, ordered by app MRU, appended after the first frame.
    /// Off-screen CG windows AX doesn't know are dropped: on this Mac they are hidden helper windows (some titled),
    /// so a title is not enough to tell them from a window on another Space.
    // ponytail: windows on other Spaces show only if their app exposes them via AX; SkyLight SPI would be needed otherwise.
    /// With `display`, windows whose last known frame is on another display are dropped (minimised ones included).
    private func appendOffscreen(_ tk: Int, display: (index: Int, screens: [CGRect])?) {
        let known = Set(items.map(\.id)), mru = appMRU, me = getpid()
        AX.queue.async { [self] in
            let t0 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            let info = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
            var byPid: [pid_t: [CGWindowID: AXUIElement]] = [:]
            var extra: [WindowItem] = []
            for d in info where d[kCGWindowIsOnscreen as String] as? Bool != true {
                guard var it = Self.item(d, regular: Set(mru).union([me])), !known.contains(it.id),
                      display.map({ SwitcherDisplay.isOn(it.bounds, display: $0.index, screens: $0.screens) }) ?? true else { continue }
                if byPid[it.pid] == nil { byPid[it.pid] = AX.windowsByID(pid: it.pid) }
                guard let w = byPid[it.pid]![it.id] else { continue }
                it.minimized = AX.isMinimized(w)
                guard it.minimized || AX.isStandard(w) else { continue }   // minimised windows report subrole AXDialog
                it.ax = w
                if let t = AX.title(w), !t.isEmpty { it.title = t }
                extra.append(it)
            }
            let rank = Dictionary(mru.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
            extra = extra.enumerated().sorted { (rank[$0.1.pid] ?? .max, $0.0) < (rank[$1.1.pid] ?? .max, $1.0) }.map(\.1)
            Log.write("alttab offscreen n=\(extra.count) ax_ms=\(String(format: "%.2f", Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) &- t0) / 1e6))")
            guard !extra.isEmpty else { return }
            DispatchQueue.main.async { [self] in
                guard isOpen, token == tk else { return }
                items += extra.map { var it = $0; it.icon = icon(it.pid); return it }
                if swiping {   // minimised / off-screen ones go to their stable place; the selection stays on its window
                    let selected = items.indices.contains(sel) ? items[sel].id : nil
                    items = stable.order(items.map(\.id)).map { items[$0] }
                    sel = items.firstIndex { $0.id == selected } ?? sel
                }
                hud?.update(items)
                if swiping { hud?.select(sel) }
                thumbs?.refresh(extra, urgent: true)
            }
        }
    }

    /// The app just left: its front window is the one the user was in (MRU), and its front windows (≤ 3) are
    /// captured as last drawn, so the next switcher opens with them current.
    private func leaving(_ pid: pid_t) {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let mine = info.compactMap { Self.item($0, regular: [pid]) }
        let keep = SwitcherPopup.keep(mine.map { ($0.pid, $0.titled, $0.bounds) })
        if let f = zip(mine, keep).first(where: \.1)?.0 { markFront(f.id) }
        thumbs?.refresh(Array(mine.prefix(3)), urgent: false)
    }

    // ponytail: `seen` keeps closed windows' ids for the app's life (a few bytes each); prune if that ever matters.
    private func markFront(_ id: CGWindowID) {
        tick += 1
        seen[id] = tick
    }

    // MARK: icons

    private func icon(_ pid: pid_t) -> CGImage? {
        if let i = icons[pid] { return i }
        let i = NSRunningApplication(processIdentifier: pid).flatMap(Self.render)
        icons[pid] = i
        return i
    }

    /// Rasterises missing icons off main (cold IconServices decode), stores them on main.
    private func warmIcons(_ apps: [NSRunningApplication]) {
        let missing = apps.filter { icons[$0.processIdentifier] == nil }
        guard !missing.isEmpty else { return }
        DispatchQueue.global(qos: .utility).async {
            let done = missing.compactMap { a in Self.render(a).map { (a.processIdentifier, $0) } }
            DispatchQueue.main.async { [self] in
                for (pid, img) in done where icons[pid] == nil && appMRU.contains(pid) { icons[pid] = img }
            }
        }
    }

    /// 96 px (48 pt @2x) is enough for both the 48 pt placeholder and the 16 pt title icon.
    private static func render(_ app: NSRunningApplication) -> CGImage? {
        guard let icon = app.icon,
              let ctx = CGContext(data: nil, width: 96, height: 96, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        icon.draw(in: NSRect(x: 0, y: 0, width: 96, height: 96))
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }
}
