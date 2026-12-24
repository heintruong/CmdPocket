import AppKit
import CmdPocketKit

/// M1 Cửa sổ (SPEC §4, ARCHITECTURE §7). `handle` and all window state live on `AX.queue`;
/// only the screen snapshot is taken on main.
final class WindowsModule: Module {
    let id = ModuleID.windows
    private var screenObserver: NSObjectProtocol?

    // AX.queue only.
    private var visibles: [CGRect] = []                 // NSScreen visible frames in AX coords
    private var originals = RestoreStore<UInt>()
    var settling: [UInt: Int] = [:]                     // window → latest snap; entries live ≤ 75 ms
    private var seq = 0
    let slide = Slide()
    var live: Live?                                     // SPEC 4.5 live column layout (Column.swift)
    var lastLaid: [UInt: (frame: CGRect, column: Bool)] = [:]   // last live layout: where each window went, its role

    #if DEBUG
    /// Test hook: target only this pid's windows (never the user's) and use it as the frontmost app.
    private let testPID = ProcessInfo.processInfo.environment["CMDPOCKET_TEST_PID"].flatMap { pid_t($0) }
    #else
    private let testPID: pid_t? = nil
    #endif

    func start() {
        // The process's first AX round trip costs ~16 ms (client-side setup); pay it now, off main, not on the first snap.
        AX.queue.async { _ = AX.attr(AXUIElementCreateSystemWide(), kAXFocusedApplicationAttribute, as: AXUIElement.self) }
        snapshotScreens()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.snapshotScreens() }
    }

    func stop() {
        if let o = screenObserver { NotificationCenter.default.removeObserver(o) }
        screenObserver = nil
        AX.queue.async { [self] in
            endLive("stop")
            slide.cancelAll()
            originals.removeAll()
            settling.removeAll()
        }
    }

    /// Main thread: NSScreen → AX-coordinate visible frames, handed to AX.queue.
    private func snapshotScreens() {
        let screens = NSScreen.screens
        let primaryH = screens.first { $0.frame.origin == .zero }?.frame.height ?? screens.first?.frame.height ?? 0
        let v = screens.map { Geometry.flip($0.visibleFrame, primaryHeight: primaryH) }
        AX.queue.async { [self] in
            if v != visibles { endLive("screens") }
            visibles = v
        }
    }

    func handle(_ action: Action, event: CGEvent?) {
        let t0 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        if action != .cascadeWider && action != .cascadeNarrower { endLive(action.rawValue) }
        switch action {
        case .snapLeft: snap(action, .left, t0, event)
        case .snapRight: snap(action, .right, t0, event)
        case .snapTop: snap(action, .top, t0, event)
        case .snapBottom: snap(action, .bottom, t0, event)
        case .maximize: snap(action, .maximize, t0, event)
        case .cornerTL: snap(action, .topLeft, t0, event)
        case .cornerTR: snap(action, .topRight, t0, event)
        case .cornerBL: snap(action, .bottomLeft, t0, event)
        case .cornerBR: snap(action, .bottomRight, t0, event)
        case .center, .restore, .nextDisplay, .prevDisplay: snap(action, nil, t0, event)
        case .cascadeForward, .cascadeBackward: cascade(backward: action == .cascadeBackward, t0)
        case .cascadeWider, .cascadeNarrower: stepColumn(wider: action == .cascadeWider)
        case .swapUp, .swapDown: swap(up: action == .swapUp, t0)
        default: break
        }
    }

    // MARK: 4.1 snap / centre / restore / display move (no animation)

    private func snap(_ action: Action, _ layout: Layout?, _ t0: UInt64, _ event: CGEvent?) {
        guard !visibles.isEmpty, let pid = targetPID, let w = AX.focusedWindow(pid: pid), let f = AX.frame(w) else { return }
        let k = key(w)
        let target: CGRect
        switch action {
        case .restore:
            guard let r = originals.restore(k, visibles: visibles) else { return }
            target = r
        case .nextDisplay, .prevDisplay:
            let scale = Settings.d.string(forKey: "windows.displayMove") == "scale"
            guard let r = Geometry.moveToDisplay(f, visibles: visibles, forward: action == .nextDisplay, scale: scale) else { return }
            target = r
        default:
            let v = visibles[Geometry.displayIndex(of: f, in: visibles)]
            target = layout.map { Geometry.frame($0, in: v) } ?? Geometry.centered(f, in: v)
        }
        if action != .restore { originals.record(k, current: f) }
        slide.cancel(k)
        AX.setFrame(w, target, pid: pid)
        let t1 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        Log.write("snap \(action.rawValue) ax_ms=\(ms(t1 &- t0)) key_ms=\(event.map { ms(t1 &- $0.timestamp) } ?? "-")")
        settle(w, k, target, pid)
    }

    /// SPEC 4.1: re-check at 30 ms and 75 ms, re-set only if off by > 2 pt and no newer action took the window.
    private func settle(_ w: AXUIElement, _ k: UInt, _ r: CGRect, _ pid: pid_t) {
        seq += 1
        let s = seq
        settling[k] = s
        for ms in [30, 75] {
            AX.queue.asyncAfter(deadline: .now() + .milliseconds(ms)) { [self] in
                guard settling[k] == s else { return }
                if ms == 75 { settling[k] = nil }
                guard let f = AX.frame(w), !f.isClose(to: r, tolerance: 2) else { return }
                Log.write("snap.resettle ms=\(ms)")
                AX.setFrame(w, r, pid: pid)
            }
        }
    }

    // MARK: 4.2 cascade

    private func cascade(backward: Bool, _ t0: UInt64) {
        guard !visibles.isEmpty else { return }
        var axByPid: [pid_t: [CGWindowID: AXUIElement]] = [:]
        let all: [(w: AXUIElement, pid: pid_t, frame: CGRect)] = onScreenWindows().compactMap { e in
            guard let w = axWindow(e, &axByPid), AX.isStandard(w), !AX.isMinimized(w), let f = AX.frame(w) else { return nil }
            return (w, e.pid, f)
        }
        guard let front = all.first else { return }
        let screen = Geometry.displayIndex(of: front.frame, in: visibles)
        let wins = all.filter { Geometry.displayIndex(of: $0.frame, in: visibles) == screen }
        let keys = wins.map { key($0.w) }, v = visibles[screen]
        // A window still where the last cascade put it keeps its role (a wide column window looks landscape, a squeezed
        // cluster window looks portrait, a lone cluster window filling the area beside a column looks like an edge column).
        let remembered = wins.indices.map { i in
            lastLaid[keys[i]].flatMap { $0.frame.isClose(to: wins[i].frame, tolerance: 3) ? $0.column : nil }
        }
        // A window the user put against a side edge at full height (⌃⌥←/→, a resized column) is the column on any
        // display — the aspect test alone fails on a wide external screen, where half the screen is landscape. The
        // column stays on that window's side (the frontmost such window decides); right by default.
        let edges = wins.indices.map { remembered[$0] == false ? nil : Geometry.edgeColumn(wins[$0].frame, in: v) }
        let side = edges.lazy.compactMap { $0 }.first ?? .right
        // Others: edge column on `side`, else by their shape.
        let portrait = wins.indices.map { i in remembered[i] ?? (edges[i] == side || Geometry.isPortrait(wins[i].frame)) }
        // A column the user placed keeps its width; the saved ratio only sizes a column of natural portrait windows.
        let placed = wins.indices.contains { portrait[$0] && edges[$0] == side }
        var ratio = placed ? nil : Settings.d.object(forKey: "windows.cascadeRatio") as? Double
        var frames = wins.map(\.frame), targets: [CGRect]
        for (i, x) in wins.enumerated() {
            originals.record(keys[i], current: x.frame)
            settling[keys[i]] = nil
            slide.cancel(keys[i])
        }
        let hasColumn = portrait.contains(true) && portrait.contains(false)
        if hasColumn, let r = ratio {     // the saved ratio may be narrower than this column's apps allow (SPEC 4.5)
            (ratio, targets) = fitColumn(wins.map(\.w), &frames, portrait: portrait, v: v, side: side, backward: backward, ratio: r)
        } else {
            targets = Geometry.cascade(frames, in: v, backward: backward, ratio: ratio, portrait: portrait, side: side,
                                       peek: Settings.cascadePeek, peekY: Settings.cascadePeekY, maxSize: Settings.cascadeMaxSize)
        }
        for (i, x) in wins.enumerated() { slide.run(x.w, key: keys[i], pid: x.pid, from: frames[i], to: targets[i]) }
        Log.write("cascade n=\(wins.count) column=\(portrait.filter { $0 }.count) side=\(side) placed=\(placed) backward=\(backward) r=\(ratio.map { String(format: "%.2f", $0) } ?? "natural") ax_ms=\(ms(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) &- t0))")
        lastLaid = [:]
        if hasColumn {
            goLive(Live(wins: wins.indices.map { Live.Win(w: wins[$0].w, pid: wins[$0].pid, key: keys[$0]) },
                        portrait: portrait, v: v, side: side, backward: backward), targets)
        } else {
            rememberCluster(wins.map(\.w), keys, targets)
        }
    }

    // MARK: 4.4 swap within the stack

    private func swap(up: Bool, _ t0: UInt64) {
        guard !visibles.isEmpty, let pid = targetPID, let w = AX.focusedWindow(pid: pid), let f = AX.frame(w) else { return }
        let myID = AX.windowID(w)
        let v = visibles[Geometry.displayIndex(of: f, in: visibles)]
        var others = onScreenWindows().filter { $0.id != myID }
        var axByPid: [pid_t: [CGWindowID: AXUIElement]] = [:]
        // Neighbour by CG bounds (cheap); only the winner is resolved via AX. Non-standard → drop and retry.
        while let i = Geometry.stackNeighbor(of: f, among: others.map(\.bounds), on: v, up: up) {
            let e = others[i]
            guard let n = axWindow(e, &axByPid), AX.isStandard(n), let nf = AX.frame(n) else { others.remove(at: i); continue }
            let (kw, kn) = (key(w), key(n))
            settling[kw] = nil
            settling[kn] = nil
            slide.run(w, key: kw, pid: pid, from: f, to: CGRect(origin: nf.origin, size: f.size))
            slide.run(n, key: kn, pid: e.pid, from: nf, to: CGRect(origin: f.origin, size: nf.size))
            Log.write("swap up=\(up) ax_ms=\(ms(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) &- t0))")
            return
        }
    }

    // MARK: helpers

    private var targetPID: pid_t? {
        let pid = testPID ?? EventTap.shared.frontmostPID
        return pid > 0 ? pid : nil
    }

    /// Restore/animation key: CGWindowID, or the element hash (high bit set) if the SPI is unavailable.
    func key(_ w: AXUIElement) -> UInt { AX.windowID(w).map { UInt($0) } ?? (CFHash(w) | 1 << 63) }

    private struct CGWin { let id: CGWindowID; let pid: pid_t; let bounds: CGRect }

    /// On-screen layer-0 windows of other apps, front to back (CG bounds are AX coordinates).
    private func onScreenWindows() -> [CGWin] {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let me = getpid()
        return info.compactMap { d in
            guard d[kCGWindowLayer as String] as? Int == 0,
                  let id = d[kCGWindowNumber as String] as? CGWindowID,
                  let pid = d[kCGWindowOwnerPID as String] as? pid_t, pid != me, testPID == nil || pid == testPID,
                  let b = d[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b as CFDictionary)
            else { return nil }
            return CGWin(id: id, pid: pid, bounds: r)
        }
    }

    /// AX element for a CG window, enumerating each app's AX windows at most once per action.
    private func axWindow(_ e: CGWin, _ cache: inout [pid_t: [CGWindowID: AXUIElement]]) -> AXUIElement? {
        if cache[e.pid] == nil { cache[e.pid] = AX.windowsByID(pid: e.pid) }
        return cache[e.pid]![e.id]
    }

    func ms(_ ns: UInt64) -> String { String(format: "%.2f", Double(ns) / 1e6) }
}
