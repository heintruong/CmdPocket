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
        #endif
    }

    func stop() {
        setDisplayAwake(false)
        lidOff(wait: false)
    }

    /// App quit: same, but wait for the helper's reply (bounded) before the process goes away.
    func quit() { lidOff(wait: true) }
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

    // MARK: lid closed (root helper over XPC, ARCHITECTURE §9)

    private let service = SMAppService.daemon(plistName: Helper.plistName)
    private var connection: NSXPCConnection?  // exists only while on or during a call (the helper's crash safety needs it open)
    private var busy = false, failed = false, approvalOpened = false, wanted = false
    private var call = 0                      // generation: a late reply or timeout of an older call is ignored
    /// Crash marker, not a preference: "SleepDisabled is on because of us". Lets the launch check tell our stale
    /// state apart from someone else's `pmset disablesleep 1`.
    private static let staleKey = "keepAwake.lidStale"
    /// Self-signed builds have no Team ID, so the launch constraint launchd records when the daemon is approved is tied
    /// to this exact app build: after an update macOS wants the helper approved again (status requiresApproval), or keeps
    /// it "enabled" but refuses to spawn it (EX_CONFIG, "needs LWCR update"). The second case is repaired by
    /// re-registering (after the unregister completes), which turns it into the first.
    private var retried = false   // one re-register + retry per toggle

    /// Re-read the helper status (menu/Settings open, app activation, after each call). Never polled.
    func refreshLid() {
        let status = Self.signed ? HelperStatus(rawValue: service.status.rawValue) ?? .notFound : .notFound
        let s = LidState(status: status, signed: Self.signed, busy: busy, failed: failed, approvalOpened: approvalOpened)
        if model.lidState != s {
            model.lidState = s
            Log.write("awake.lid state=\(s) sm=\(service.status.rawValue) signed=\(Self.signed)")
        }
    }

    func setLidClosed(_ on: Bool) {
        wanted = on
        failed = false
        retried = false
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

    /// The helper is "enabled" but launchd won't start it (stale constraint after an update): unregister, and only once
    /// that has finished register again — macOS then asks for approval once more; the row shows it.
    private func reregister(then done: @escaping () -> Void) {
        service.unregister { [self] error in
            DispatchQueue.main.async { [self] in
                if let e = error as NSError? { Log.write("awake.lid unregister err=\(e.domain)#\(e.code)") }
                do { try service.register() } catch {
                    let e = error as NSError
                    Log.write("awake.lid register err=\(e.domain)#\(e.code) \(e.localizedDescription)")
                }
                Log.write("awake.lid reregister sm=\(service.status.rawValue)")
                done()
            }
        }
    }

    func openApproval() {
        SMAppService.openSystemSettingsLoginItems()
        approvalOpened = true
        refreshLid()
    }

    func retryLid() { setLidClosed(wanted) }

    /// Previous run left lid mode on (helper killed, reboot) → turn it off. Deferred, off the launch path; costs one
    /// defaults read when there is nothing to clean.
    func cleanUpStaleLid() {
        guard Settings.d.bool(forKey: Self.staleKey) else { return }
        DispatchQueue.global(qos: .utility).async {
            let stale = Self.sleepDisabled()
            DispatchQueue.main.async { [self] in
                Log.write("awake.lid stale=\(stale)")
                if !stale {
                    Settings.d.removeObject(forKey: Self.staleKey)
                } else if Self.signed && service.status == .enabled {
                    send(false)
                } else {  // can't turn it off from here: keep the marker (next launch retries) and show the error row
                    failed = true
                    refreshLid()
                }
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
                }
                if !model.lidClosed { dropConnection() }
                Log.write("awake.lid set=\(on) ok=\(ok)")
                // launchd couldn't start the helper (stale registration from another build, EX_CONFIG): register
                // again and retry once. If macOS then wants approval again, the row says so.
                if !ok && on && !retried {
                    retried = true
                    failed = false
                    busy = true
                    refreshLid()
                    return reregister { [self] in
                        busy = false
                        switch service.status {
                        case .requiresApproval: openApproval()
                        case .enabled: send(on)
                        default:
                            failed = true
                            refreshLid()
                        }
                    }
                }
                if !ok {
                    model.lidError = L("trình trợ giúp không khởi động được (đã thử đăng ký lại). Tắt rồi bật lại CmdPocket trong Cài đặt hệ thống › Mục đăng nhập › Cho phép chạy nền.",
                                       "the helper didn't start (re-registered once). Turn CmdPocket off and on again in System Settings › Login Items › Allow in the Background.")
                }
                refreshLid()
            }
        }
        let proxy = connect().remoteObjectProxyWithErrorHandler { _ in finish(false) } as? HelperProtocol
        proxy?.set(on: on) { finish($0) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { finish(false) }  // first call may launch the helper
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
