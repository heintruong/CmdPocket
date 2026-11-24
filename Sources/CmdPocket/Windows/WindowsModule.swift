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
    private var settling: [UInt: Int] = [:]             // window → latest snap; entries live ≤ 75 ms
    private var seq = 0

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
            originals.removeAll()
            settling.removeAll()
        }
    }

    /// Main thread: NSScreen → AX-coordinate visible frames, handed to AX.queue.
    private func snapshotScreens() {
        let screens = NSScreen.screens
        let primaryH = screens.first { $0.frame.origin == .zero }?.frame.height ?? screens.first?.frame.height ?? 0
        let v = screens.map { Geometry.flip($0.visibleFrame, primaryHeight: primaryH) }
        AX.queue.async { [self] in visibles = v }
    }

    func handle(_ action: Action, event: CGEvent?) {
        let t0 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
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

    // MARK: helpers

    private var targetPID: pid_t? {
        let pid = testPID ?? EventTap.shared.frontmostPID
        return pid > 0 ? pid : nil
    }

    /// Restore/animation key: CGWindowID, or the element hash (high bit set) if the SPI is unavailable.
    private func key(_ w: AXUIElement) -> UInt { AX.windowID(w).map { UInt($0) } ?? (CFHash(w) | 1 << 63) }

    private func ms(_ ns: UInt64) -> String { String(format: "%.2f", Double(ns) / 1e6) }
}
