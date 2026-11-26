import AppKit
import CmdPocketKit
import IOKit.pwr_mgt
import Security
import ServiceManagement

/// M5 (ARCHITECTURE §7). Nothing runs while both switches are off: no timer, no connection.
final class KeepAwakeModule: Module {
    let id = ModuleID.keepAwake
    private let model = AppModel.shared
    private var assertion: IOPMAssertionID?

    func start() {
        #if DEBUG
        if Settings.d.bool(forKey: "keepAwake.debugOn") { setDisplayAwake(true) }  // `-keepAwake.debugOn YES`: test without the UI
        if Settings.d.bool(forKey: "keepAwake.debugLidWatch") { watchLid(true) }   // clamshell observer without the helper
        #endif
    }

    func stop() {
        setDisplayAwake(false)
        lidOff(wait: false)
    }

    /// App quit (Quit, update/reinstall via SIGTERM, logout): same, but wait for the helper's reply (bounded) before the
    /// process goes away. Lid mode that was on is remembered for the next launch — only on this clean path: a crash never
    /// gets here, so after a crash the stale marker restores normal sleep and lid mode stays off.
    func quit() {
        if model.lidClosed { Settings.d.set(true, forKey: Self.resumeKey) }
        lidOff(wait: true)
    }
    func handle(_ action: Action, event: CGEvent?) {}

    // MARK: display awake

    /// On = until turned off (owner decision 2026-11-24: no durations); off releases the assertion.
    func setDisplayAwake(_ on: Bool) {
        if let a = assertion { IOPMAssertionRelease(a) }
        assertion = nil
        if on {
            var a = IOPMAssertionID(0)
            if IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                           "CmdPocket keep display on" as CFString, &a) == kIOReturnSuccess {
                assertion = a
            }
            Log.write("awake.display on=\(assertion != nil)")
        }
        if model.displayAwake != (assertion != nil) { model.displayAwake = assertion != nil }
    }

    // MARK: lid watcher — exists only while lid mode is on (event-driven, no polling)

    // SleepDisabled keeps the Mac awake on lid close but leaves the built-in panel lit when no external display is
    // connected (with one, macOS clamshell mode already turns the built-in panel off). So on close we sleep the display
    // ourselves and on open we wake it. Display sleep is not persistent state: the system's own lid-open handling, or any
    // input, wakes it, so there is nothing to undo on lid-mode off, quit or crash. "Keep display on" doesn't stop it:
    // A display-sleep request is explicit (the assertion only blocks the idle timer) and still holds after opening.
    private var lidPort: IONotificationPortRef?
    private var lidNotifier: io_object_t = 0
    private var lidWasClosed = false, sleptDisplay = false

    /// Called on every change of `model.lidClosed`.
    func watchLid(_ on: Bool) {
        guard on != (lidPort != nil) else { return }
        if on {
            let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
            defer { IOObjectRelease(root) }
            guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
            IONotificationPortSetDispatchQueue(port, .main)
            let r = IOServiceAddInterestNotification(port, root, kIOGeneralInterest, { refcon, _, type, arg in
                guard type == Clamshell.stateChangeMessage, let refcon else { return }
                Unmanaged<KeepAwakeModule>.fromOpaque(refcon).takeUnretainedValue()
                    .lidMoved(closed: Clamshell.closed(argument: UInt(bitPattern: arg)))
            }, Unmanaged.passUnretained(self).toOpaque(), &lidNotifier)
            guard r == KERN_SUCCESS else { IONotificationPortDestroy(port); return Log.write("awake.lid watch err=\(r)") }
            lidPort = port
        } else {
            IOObjectRelease(lidNotifier)
            IONotificationPortDestroy(lidPort)
            lidNotifier = 0; lidPort = nil
        }
        lidWasClosed = false; sleptDisplay = false
        Log.write("awake.lid watch=\(on)")
    }

    private func lidMoved(closed: Bool) {
        guard closed != lidWasClosed else { return }  // the message also fires when only AppleClamshellCausesSleep flips
        lidWasClosed = closed
        let external = Self.externalDisplay()
        let action = Clamshell.action(closed: closed, external: external, slept: sleptDisplay)
        switch action {
        case .sleepDisplay: sleptDisplay = Self.sleepDisplay()
        case .wakeDisplay:
            sleptDisplay = false
            var id = IOPMAssertionID(0)
            _ = IOPMAssertionDeclareUserActivity("CmdPocket lid open" as CFString, kIOPMUserActiveLocal, &id)
        case .none: break
        }
        Log.write("awake.lid clamshell \(closed ? "closed" : "open") external=\(external) action=\(action)")
        guard closed else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {  // one-shot diagnostic: did the built-in panel go dark?
            let builtin = Self.displays().first { CGDisplayIsBuiltin($0) != 0 }
            Log.write("awake.lid after-close builtin=\(builtin.map { CGDisplayIsActive($0) != 0 ? "on" : "off" } ?? "gone") asleep=\(CGDisplayIsAsleep(CGMainDisplayID()) != 0)")
        }
    }

    private static func displays() -> [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), n: UInt32 = 0
        CGGetOnlineDisplayList(16, &ids, &n)
        return Array(ids.prefix(Int(n)))
    }

    private static func externalDisplay() -> Bool { displays().contains { CGDisplayIsBuiltin($0) == 0 } }

    /// Display sleep on lid close = `pmset displaysleepnow` (no root). Measured on macOS 27 with a real lid: IORequestIdle on
    /// IODisplayWrangler reports success but does nothing, and SkyLight's SLSDisplayManagerRequestDisplaysIdle() returns
    /// 1002 (illegal argument) without arguments; pmset works ("Display is turned off" in pmset -g log). Once per lid
    /// close, never a hot path.
    private static func sleepDisplay() -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        p.arguments = ["displaysleepnow"]
        let ok = (try? p.run()) != nil
        Log.write("awake.lid sleepDisplay pmset=\(ok)")
        return ok
    }

    // MARK: lid closed (root helper over XPC, ARCHITECTURE §9)

    private let service = SMAppService.daemon(plistName: Helper.plistName)
    private var connection: NSXPCConnection?  // exists only while on or during a call (the helper's crash safety needs it open)
    private var busy = false, failed = false, approvalOpened = false, wanted = false
    private var verified = false   // one SleepDisabled read-back per switch-on (no loop)
    private var lastStatus: SMAppService.Status?   // a change (e.g. re-allowed in Login Items) clears a stale error
    private var call = 0                      // generation: a late reply or timeout of an older call is ignored
    /// Crash marker, not a preference: "SleepDisabled is on because of us". Lets the launch check tell our stale
    /// state apart from someone else's `pmset disablesleep 1`.
    private static let staleKey = "keepAwake.lidStale"
    /// "Lid mode was on when the app quit cleanly": turn it back on at the next launch (read once, then removed).
    private static let resumeKey = "keepAwake.lidResume"
    /// Self-signed builds have no Team ID, so the launch constraint launchd records when the daemon is approved is tied
    /// to this exact app build: after an update macOS wants the helper approved again (status requiresApproval), or keeps
    /// it "enabled" but refuses to spawn it (EX_CONFIG, "needs LWCR update"). Re-registering does not refresh it; the
    /// user has to switch CmdPocket off and on under Login Items › Allow in the Background (the error row says so).

    /// Re-read the helper status (menu/Settings open, app activation, after each call). Never polled.
    func refreshLid() {
        let sm = service.status
        if sm != lastStatus {   // the user changed something in Login Items: the old error no longer applies
            if lastStatus != nil, !busy { failed = false; model.lidError = nil }
            lastStatus = sm
        }
        let status = Self.signed ? HelperStatus(rawValue: sm.rawValue) ?? .notFound : .notFound
        let s = LidState(status: status, signed: Self.signed, busy: busy, failed: failed, approvalOpened: approvalOpened)
        if model.lidState != s {
            model.lidState = s
            Log.write("awake.lid state=\(s) sm=\(service.status.rawValue) signed=\(Self.signed)")
        }
    }

    func setLidClosed(_ on: Bool) {
        wanted = on
        failed = false
        if on { verified = false }
        guard Self.signed else { return refreshLid() }
        model.lidError = nil
        // First use: register (status is .notRegistered, or .notFound for a daemon never registered); macOS then asks
        // for approval once in Login Items.
        if on && (service.status == .notRegistered || service.status == .notFound) {
            do { try service.register() } catch {
                let e = error as NSError
                Log.write("awake.lid register err=\(e.domain)#\(e.code) \(e.localizedDescription) sm=\(service.status.rawValue)")
                if service.status != .requiresApproval {   // "needs approval" is reported as an error too: not a failure
                    failed = true
                    model.lidError = e.localizedDescription
                    return refreshLid()
                }
            }
        }
        if on && service.status == .requiresApproval { return openApproval() }
        guard service.status == .enabled else {
            if !on { model.lidClosed = false }  // helper gone (unregistered → it got SIGTERM and restored sleep)
            return refreshLid()
        }
        send(on)
    }

    func openApproval() {
        SMAppService.openSystemSettingsLoginItems()
        approvalOpened = true
        refreshLid()
    }

    func retryLid() { setLidClosed(wanted) }

    /// Launch: a crash left lid mode on (helper killed, reboot) → turn it off; a clean quit with lid mode on → turn it back
    /// on (if the helper can't start or needs approval, the menu row says so). Deferred, off the launch path; costs two
    /// defaults reads when there is nothing to do.
    func cleanUpStaleLid() {
        let resume = Settings.d.bool(forKey: Self.resumeKey) && ModuleRegistry.shared.running.contains(.keepAwake)
        Settings.d.removeObject(forKey: Self.resumeKey)
        if resume { Log.write("awake.lid resume") }
        guard Settings.d.bool(forKey: Self.staleKey) else {
            if resume { setLidClosed(true) }
            return
        }
        DispatchQueue.global(qos: .utility).async {
            let stale = Self.sleepDisabled()
            DispatchQueue.main.async { [self] in
                Log.write("awake.lid stale=\(stale)")
                if resume && Self.signed && service.status == .enabled {
                    return setLidClosed(true)   // was on deliberately: keep it on (the helper re-asserts it)
                }
                if !stale {
                    Settings.d.removeObject(forKey: Self.staleKey)
                } else if Self.signed && service.status == .enabled {
                    send(false)
                } else {  // can't turn it off from here: keep the marker (next launch retries) and show the error row
                    failed = true
                    refreshLid()
                }
                if resume { setLidClosed(true) }
            }
        }
    }

    private func send(_ on: Bool) {
        call += 1
        let n = call
        busy = true
        refreshLid()
        let finish: (Bool) -> Void = { ok in
            DispatchQueue.main.async { [self] in
                guard n == call else { return }
                call += 1
                busy = false
                failed = !ok
                if ok {
                    model.lidClosed = on
                    if on { Settings.d.set(true, forKey: Self.staleKey) } else { Settings.d.removeObject(forKey: Self.staleKey) }
                    if on && !verified { verifyOn() }
                }
                if !model.lidClosed { dropConnection() }
                Log.write("awake.lid set=\(on) ok=\(ok)")
                // launchd won't start the helper (approval/launch constraint left from another build — self-signed, no
                // Team ID). Re-registering doesn't refresh it (measured: re-register → enabled, spawn still fails), so
                // tell the user how: switch CmdPocket off and on under Login Items › Allow in the Background.
                if !ok {
                    model.lidError = L("macOS không khởi động trình trợ giúp (thường sau khi cập nhật CmdPocket). Tắt rồi bật lại CmdPocket trong Cài đặt hệ thống › Cài đặt chung › Mục đăng nhập › Cho phép chạy nền, rồi bật lại công tắc.",
                                       "macOS won't start the helper (usually after a CmdPocket update). Turn CmdPocket off and on in System Settings › General › Login Items › Allow in the Background, then flip the switch again.")
                }
                refreshLid()
            }
        }
        let proxy = connect().remoteObjectProxyWithErrorHandler { _ in finish(false) } as? HelperProtocol
        proxy?.set(on: on) { finish($0) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { finish(false) }  // first call may launch the helper
    }

    /// 3 s after a successful "on", read SleepDisabled back (no root) once; if something reset it (e.g. an old instance's
    /// late "off" during an update, or the helper restarted), send "on" once more. One check per switch-on, no loop.
    private func verifyOn() {
        verified = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [self] in
            guard model.lidClosed, !busy else { return }
            DispatchQueue.global(qos: .utility).async { [self] in
                let disabled = Self.sleepDisabled()
                DispatchQueue.main.async { [self] in
                    Log.write("awake.lid verify sleepDisabled=\(disabled)")
                    if !disabled && model.lidClosed && !busy { send(true) }
                }
            }
        }
    }

    /// Quit / module off: turn lid mode off, then close the connection. Quit waits for the reply (bounded); if the
    /// helper doesn't answer, the closed connection makes it restore sleep on invalidation anyway.
    private func lidOff(wait: Bool) {
        call += 1
        busy = false
        guard model.lidClosed, let c = connection else { return dropConnection() }
        connection = nil   // ours alone now; its invalidation handler no longer touches the model
        model.lidClosed = false
        let done = DispatchSemaphore(value: 0)
        let reply: (Bool) -> Void = { ok in   // XPC queue; UserDefaults is thread-safe
            if ok { Settings.d.removeObject(forKey: Self.staleKey) }  // else the marker stays: next launch re-checks
            Log.write("awake.lid off ok=\(ok) wait=\(wait)")
            c.invalidate()
            done.signal()
        }
        let proxy = c.remoteObjectProxyWithErrorHandler { _ in reply(false) } as? HelperProtocol
        proxy?.set(on: false, reply: reply)
        if wait { _ = done.wait(timeout: .now() + 1) } else { DispatchQueue.main.asyncAfter(deadline: .now() + 5) { c.invalidate() } }
    }

    private func connect() -> NSXPCConnection {
        if let c = connection { return c }
        let c = NSXPCConnection(machServiceName: Helper.machService, options: .privileged)
        c.remoteObjectInterface = NSXPCInterface(with: HelperProtocol.self)
        c.invalidationHandler = { [weak self, weak c] in
            DispatchQueue.main.async {
                guard let self, let c, self.connection === c else { return }
                self.connection = nil   // refused or helper unregistered: it can't be holding sleep for us
                self.model.lidClosed = false
            }
        }
        // Helper crashed/restarted while on: re-send so the new process owns the setting (and its crash safety).
        c.interruptionHandler = { [weak self] in
            DispatchQueue.main.async { if let self, self.model.lidClosed, !self.busy { self.send(true) } }
        }
        c.resume()
        connection = c
        return c
    }

    private func dropConnection() {
        connection?.invalidate()
        connection = nil
    }

    // MARK: system queries (no root)

    /// Signed with a real certificate (not ad-hoc)? The helper only trusts certificate-signed callers.
    static let signed: Bool = {
        var code: SecCode?, staticCode: SecStaticCode?, info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess
        else { return false }
        return ((info as? [String: Any])?[kSecCodeInfoCertificates as String] as? [Any])?.isEmpty == false
    }()

    /// System-wide SleepDisabled (IOKit SPI, readable without root).
    static func sleepDisabled() -> Bool {
        typealias CopyFn = @convention(c) () -> Unmanaged<CFDictionary>?
        guard let sym = dlsym(dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY), "IOPMCopySystemPowerSettings") else { return false }
        let settings = unsafeBitCast(sym, to: CopyFn.self)()?.takeRetainedValue() as? [String: Any]
        return (settings?["SleepDisabled"] as? NSNumber)?.boolValue ?? false
    }
}
