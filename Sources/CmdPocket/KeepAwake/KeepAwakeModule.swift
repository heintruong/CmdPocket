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
    private var expiry: DispatchSourceTimer?   // exists only while a finite display period runs

    func start() {
        #if DEBUG
        if Settings.d.bool(forKey: "keepAwake.debugOn") { setDisplayAwake(true) }  // `-keepAwake.debugOn YES`: test without the UI
        #endif
    }

    func stop() {
        setDisplayAwake(false)
        lidOffNow()
    }
    func handle(_ action: Action, event: CGEvent?) {}

    // MARK: display awake

    /// On (re)starts the period from now with the remembered duration; off releases the assertion.
    func setDisplayAwake(_ on: Bool) {
        expiry?.cancel()
        expiry = nil
        if let a = assertion { IOPMAssertionRelease(a) }
        assertion = nil
        var end: Date?
        if on {
            var a = IOPMAssertionID(0)
            if IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                           "CmdPocket keep display on" as CFString, &a) == kIOReturnSuccess {
                assertion = a
                end = KeepAwake.end(minutes: Settings.d.integer(forKey: "keepAwake.minutes"), from: Date())
                #if DEBUG
                // `-keepAwake.debugSeconds 5` (launch argument) → short period to test expiry.
                let debug = Settings.d.integer(forKey: "keepAwake.debugSeconds")
                if debug > 0 { end = Date().addingTimeInterval(TimeInterval(debug)) }
                #endif
                if let end {
                    // Wall clock: fires on time even if the Mac slept meanwhile. One wake at expiry, no repeat.
                    let t = DispatchSource.makeTimerSource(queue: .main)
                    t.schedule(wallDeadline: .now() + end.timeIntervalSinceNow, leeway: .seconds(1))
                    t.setEventHandler { [weak self] in self?.setDisplayAwake(false) }
                    t.resume()
                    expiry = t
                }
            }
            Log.write("awake.display on=\(assertion != nil) end=\(end.map { Int($0.timeIntervalSinceNow) } ?? -1)")
        }
        model.displayAwakeUntil = end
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

    /// Re-read the helper status (popover/Settings open, app activation, after each call). Never polled.
    func refreshLid() {
        let status = Self.signed ? HelperStatus(rawValue: service.status.rawValue) ?? .notFound : .notFound
        let s = LidState(status: status, signed: Self.signed, busy: busy, failed: failed, approvalOpened: approvalOpened)
        if model.lidState != s {
            model.lidState = s
            Log.write("awake.lid state=\(s)")
        }
    }

    func setLidClosed(_ on: Bool) {
        wanted = on
        failed = false
        guard Self.signed else { return refreshLid() }
        if on && service.status == .notRegistered {  // first use: register; macOS then asks for approval once
            do { try service.register() } catch { Log.write("awake.lid register err=\(error.localizedDescription)") }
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

    /// Previous run left lid mode on (helper killed, reboot) → turn it off. Deferred, off the launch path; costs one
    /// defaults read when there is nothing to clean.
    func cleanUpStaleLid() {
        guard Settings.d.bool(forKey: Self.staleKey) else { return }
        DispatchQueue.global(qos: .utility).async {
            let stale = Self.sleepDisabled()
            DispatchQueue.main.async { [self] in
                Log.write("awake.lid stale=\(stale)")
                if stale && Self.signed && service.status == .enabled { send(false) } else { Settings.d.removeObject(forKey: Self.staleKey) }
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
                refreshLid()
            }
        }
        let proxy = connect().remoteObjectProxyWithErrorHandler { _ in finish(false) } as? HelperProtocol
        proxy?.set(on: on) { finish($0) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { finish(false) }  // first call may launch the helper
    }

    /// Quit / module off: turn lid mode off and wait for the reply, bounded. If the helper doesn't answer in time,
    /// our exit closes the connection and the helper restores sleep on invalidation anyway.
    private func lidOffNow() {
        call += 1
        busy = false
        guard model.lidClosed, let c = connection else { return dropConnection() }
        let done = DispatchSemaphore(value: 0)
        var ok = false
        let proxy = c.remoteObjectProxyWithErrorHandler { _ in done.signal() } as? HelperProtocol
        proxy?.set(on: false) { ok = $0; done.signal() }
        _ = done.wait(timeout: .now() + 1)
        if ok { Settings.d.removeObject(forKey: Self.staleKey) }
        Log.write("awake.lid quitOff ok=\(ok)")
        model.lidClosed = false
        dropConnection()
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
