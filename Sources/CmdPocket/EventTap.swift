import AppKit
import CmdPocketKit
import os

/// Immutable lookup data published by the registry; swapped atomically under the lock.
final class TapSnapshot {
    let table: [UInt32: Action]
    let modules: [ModuleID: Module]
    init(table: [UInt32: Action] = [:], modules: [ModuleID: Module] = [:]) {
        self.table = table
        self.modules = modules
    }
}

/// Keys the tap routes to the AltTab module while a ⌘/⌥ hold session is active.
enum SessionKey { case next, prev, commit, cancel }

/// The one keyboard event tap (ARCHITECTURE §5). Runs on its own thread with its own run loop and
/// exists only while the table is non-empty (or the shortcut recorder needs it).
final class EventTap {
    static let shared = EventTap()
    /// "CMDP" — marks events we post so the tap lets them through.
    static let mark: Int64 = 0x434D4450

    struct State {
        var snapshot = TapSnapshot()
        var recording = false
        var frontmostPID: pid_t = 0
        var finderFrontmost = false
        var finderSuspended = false  // screenshot overlay is key: ⌘X/⌘V belong to it, not Finder
        var session: UInt8?          // AltTab hold mask; set by the tap, cleared by the tap or a HUD click
    }
    private let state = OSAllocatedUnfairLock(uncheckedState: State())

    // Main thread only.
    private var port: CFMachPort?
    private var runLoop: CFRunLoop?
    private var activationObserver: NSObjectProtocol?
    /// Receives the next key combo while recording (main thread).
    var onRecord: ((Hotkey) -> Void)?
    var isRunning: Bool { port != nil }

    // Tap thread only.
    private var threadPort: CFMachPort?
    private static var firstStart = true
    private var swallowedLo: UInt64 = 0, swallowedHi: UInt64 = 0  // keyCodes whose keyDown we ate

    // MARK: main-thread API

    var frontmostPID: pid_t { state.withLockUnchecked { $0.frontmostPID } }

    func publish(_ s: TapSnapshot) {
        state.withLockUnchecked { $0.snapshot = s }
        update()
    }

    func setRecording(_ on: Bool) {
        state.withLockUnchecked { $0.recording = on }
        update()
    }

    /// While the screenshot overlay (non-activating, so Finder can stay frontmost) is up.
    func suspendFinder(_ on: Bool) { state.withLockUnchecked { $0.finderSuspended = on } }

    /// The HUD closed on its own (click, swipe): later Tab/arrows while ⌘ is still held are ordinary keys again.
    func endSession() { state.withLockUnchecked { $0.session = nil } }

    private func update() {
        let want = state.withLockUnchecked { !$0.snapshot.table.isEmpty || $0.recording }
        if want, port == nil { start() } else if !want, port != nil { stop() }
    }

    private func start() {
        guard AXIsProcessTrusted() else { return Log.write("tap.start skipped=noAX") }
        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue) | (1 << CGEventType.flagsChanged.rawValue)
        guard let p = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: CGEventMask(mask),
                                        callback: { _, type, event, _ in EventTap.shared.callback(type, event) },
                                        userInfo: nil)
        else { return Log.write("tap.start failed") }
        port = p
        runLoop = TapThread.start(p, name: "cmdpocket.tap") { [self] in
            threadPort = p
            if EventTap.firstStart {
                EventTap.firstStart = false
                Log.write("ready launch_ms=\(Log.msSinceStart())")
            } else {
                Log.write("tap.start")
            }
        }
        // After the tap is live: NSWorkspace's first use (LaunchServices) stays off the launch → ready path.
        setFrontmost(NSWorkspace.shared.frontmostApplication)
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] n in
            guard let self else { return }
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            setFrontmost(app)
            // Recording swallows every key system-wide: switching to another app cancels it like Esc.
            if app?.processIdentifier != getpid(), state.withLockUnchecked({ $0.recording }) { onRecord?(Hotkey(0x35, 0)) }
        }
    }

    private func stop() {
        guard let p = port, let rl = runLoop else { return }
        port = nil
        runLoop = nil
        if let o = activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(o) }
        activationObserver = nil
        TapThread.stop(p, rl) { [self] in
            threadPort = nil
            state.withLockUnchecked { $0.session = nil }
            swallowedLo = 0
            swallowedHi = 0
        }
        Log.write("tap.stop")
    }

    private func setFrontmost(_ app: NSRunningApplication?) {
        guard let app else { return }
        let pid = app.processIdentifier, finder = app.bundleIdentifier == "com.apple.finder"
        state.withLockUnchecked {
            if pid != getpid() { $0.frontmostPID = pid }  // our popover/settings never count as "the target app"
            $0.finderFrontmost = finder
        }
    }

    /// Posts a marked key down+up that our tap lets through (Finder re-posts, ⌘C/⌥⌘V).
    static func postKey(_ keyCode: CGKeyCode, flags: CGEventFlags) {
        let src = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: down) else { continue }
            e.flags = flags
            e.setIntegerValueField(.eventSourceUserData, value: mark)
            e.post(tap: .cgSessionEventTap)
        }
    }

    // MARK: tap thread

    private func swallow(_ k: UInt16) {
        if k < 64 { swallowedLo |= 1 << UInt64(k) } else { swallowedHi |= 1 << UInt64(k & 63) }
    }

    private func unswallow(_ k: UInt16) -> Bool {
        let bit: UInt64 = 1 << UInt64(k & 63)
        if k < 64 {
            defer { swallowedLo &= ~bit }
            return swallowedLo & bit != 0
        }
        defer { swallowedHi &= ~bit }
        return swallowedHi & bit != 0
    }

    private func sendSession(_ k: SessionKey) {
        let m = state.withLockUnchecked { $0.snapshot.modules[.altTab] } as? AltTabModule
        DispatchQueue.main.async { m?.session(k) }
    }

    private func endSessionIfReleased(_ flags: UInt64) {
        let ended = state.withLockUnchecked { s in
            guard let hold = s.session, Hotkey.mods(flags: flags) & hold != hold else { return false }
            s.session = nil
            return true
        }
        if ended { sendSession(.commit) }
    }

    private static func sessionKey(_ code: UInt16, _ mods: UInt8) -> SessionKey? {
        switch code {
        case 0x30: return mods & Hotkey.shift != 0 ? .prev : .next  // Tab / ⇧Tab
        case 0x7B: return .prev
        case 0x7C: return .next
        case 0x35: return .cancel
        case 0x24, 0x4C: return .commit
        default: return nil
        }
    }

    /// Load-bearing: O(1), never blocks, never does IPC.
    private func callback(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let p = threadPort { CGEvent.tapEnable(tap: p, enable: true) }
            endSessionIfReleased(CGEventSource.flagsState(.combinedSessionState).rawValue)
            return pass
        case .flagsChanged:
            endSessionIfReleased(event.flags.rawValue)
            return pass
        case .keyUp:
            if event.getIntegerValueField(.eventSourceUserData) == EventTap.mark { return pass }
            return unswallow(UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode)) & 127) ? nil : pass
        case .keyDown:
            break
        default:
            return pass
        }
        if event.getIntegerValueField(.eventSourceUserData) == EventTap.mark { return pass }
        let code = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode)) & 127
        let mods = Hotkey.mods(flags: event.flags.rawValue)
        endSessionIfReleased(event.flags.rawValue)  // the hold key's release flagsChanged can be missed
        let s = state.withLockUnchecked { $0 }

        if s.recording {
            swallow(code)
            DispatchQueue.main.async { EventTap.shared.onRecord?(Hotkey(code, mods)) }
            return nil
        }
        if s.session != nil, let k = EventTap.sessionKey(code, mods) {
            swallow(code)
            if k == .cancel || k == .commit { endSession() }
            sendSession(k)
            return nil
        }
        guard let action = s.snapshot.table[Hotkey.tableKey(code, mods)], let module = s.snapshot.modules[action.module]
        else { return pass }
        if action.module == .finder && (!s.finderFrontmost || s.finderSuspended) { return pass }
        if action.isAltTabTrigger { state.withLockUnchecked { $0.session = mods & ~Hotkey.shift } }
        swallow(code)
        let copy = event.copy()
        (action.queue == .main ? DispatchQueue.main : AX.queue).async {
            Log.write("action \(action.rawValue) lag_ms=\(EventTap.msSince(copy))")
            module.handle(action, event: copy)
        }
        return nil
    }

    /// ms from the event's timestamp (ns since boot, CLOCK_UPTIME_RAW-based) to now.
    static func msSince(_ e: CGEvent?) -> Double {
        guard let e else { return 0 }
        return Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) &- e.timestamp) / 1e6
    }
}

/// A tap's own thread + run loop (keyboard tap, swipe tap). A parked run loop costs nothing at idle.
enum TapThread {
    /// Starts the thread, enables `port` on it, runs `onThread` there, and returns its run loop once the tap is live.
    static func start(_ port: CFMachPort, name: String, onThread: @escaping () -> Void) -> CFRunLoop {
        let ready = DispatchSemaphore(value: 0)
        var rl: CFRunLoop?
        let t = Thread {
            rl = CFRunLoopGetCurrent()
            CFRunLoopAddSource(rl, CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            onThread()
            ready.signal()
            CFRunLoopRun()
        }
        t.name = name
        t.qualityOfService = .userInteractive
        t.start()
        ready.wait()
        return rl!
    }

    /// Invalidates the tap on its own thread (after `onThread`), then ends the thread. Waits for that block, so a
    /// tap started right after can't have its state cleared by the old thread (the callback never waits on main).
    static func stop(_ port: CFMachPort, _ rl: CFRunLoop, onThread: @escaping () -> Void = {}) {
        let done = DispatchSemaphore(value: 0)
        CFRunLoopPerformBlock(rl, CFRunLoopMode.commonModes.rawValue) {
            CFMachPortInvalidate(port)
            onThread()
            CFRunLoopStop(CFRunLoopGetCurrent())
            done.signal()
        }
        CFRunLoopWakeUp(rl)
        done.wait()
    }
}
