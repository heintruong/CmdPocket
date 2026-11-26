import CmdPocketKit
import CryptoKit
import Foundation
import IOKit
import Security

// Root LaunchDaemon (ARCHITECTURE §9). One job: turn system sleep (clamshell included) off/on for our signed app.
// Launched on demand by launchd; exits when the last connection goes away. All state lives on the main queue.

// MARK: SleepDisabled — exported by IOKit but not in the public headers → dlsym.

private let iokit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY)
private typealias CopyFn = @convention(c) () -> Unmanaged<CFDictionary>?
private typealias SetFn = @convention(c) (CFString, CFTypeRef) -> IOReturn
private let copySettings = dlsym(iokit, "IOPMCopySystemPowerSettings").map { unsafeBitCast($0, to: CopyFn.self) }
private let setSetting = dlsym(iokit, "IOPMSetSystemPowerSetting").map { unsafeBitCast($0, to: SetFn.self) }

func sleepDisabled() -> Bool {
    ((copySettings?()?.takeRetainedValue() as? [String: Any])?["SleepDisabled"] as? NSNumber)?.boolValue ?? false
}

func setSleepDisabled(_ on: Bool) -> Bool {
    if let setSetting, setSetting("SleepDisabled" as CFString, on ? kCFBooleanTrue : kCFBooleanFalse) == kIOReturnSuccess,
       sleepDisabled() == on { return true }
    // Fallback (SPI missing or not effective): pmset. Helper only, never a hot path.
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
    p.arguments = ["-a", "disablesleep", on ? "1" : "0"]
    try? p.run()
    p.waitUntilExit()
    let ok = sleepDisabled() == on
    NSLog("CmdPocketHelper: SleepDisabled=\(on) via pmset ok=\(ok)")
    return ok
}

// MARK: caller check — derived from our own signature: same leaf certificate + the app's identifier.

func ownLeafCertSHA1() -> Data? {
    var code: SecCode?, staticCode: SecStaticCode?, info: CFDictionary?
    guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
          SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
          SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
          let leaf = ((info as? [String: Any])?[kSecCodeInfoCertificates as String] as? [SecCertificate])?.first
    else { return nil }  // ad-hoc: no certificate
    return Data(Insecure.SHA1.hash(data: SecCertificateCopyData(leaf) as Data))
}

let requirement = Helper.requirement(leafCertSHA1: ownLeafCertSHA1())

if CommandLine.arguments.contains("--requirement") {  // diagnostics: what would we accept?
    print(requirement ?? "none (ad-hoc signature): every connection is refused")
    exit(0)
}

// MARK: service

var connections = 0
var owners = Set<ObjectIdentifier>()  // sessions whose `set(on: true)` is in effect
var restoreFailed = false             // the last owner left but sleep is still disabled: stay up, retry later

func releaseIfOwned() {
    if !owners.isEmpty || restoreFailed, setSleepDisabled(false) { owners.removeAll() }
}

final class Session: NSObject, HelperProtocol {
    /// Ownership is per session: "off" releases only the caller's claim and sleep comes back only when no session
    /// still wants it. Otherwise an old app instance's late quit-time "off" (update/reinstall) could undo the new
    /// instance's "on".
    func set(on: Bool, reply: @escaping (Bool) -> Void) {
        DispatchQueue.main.async {
            let me = ObjectIdentifier(self)
            let ok: Bool
            if on {
                ok = setSleepDisabled(true)
                if ok { owners.insert(me); restoreFailed = false }
            } else {
                owners.remove(me)
                ok = owners.isEmpty ? setSleepDisabled(false) : true
                if ok && owners.isEmpty { restoreFailed = false }
            }
            NSLog("CmdPocketHelper: set(on: \(on)) ok=\(ok) owners=\(owners.count)")
            reply(ok)
        }
    }

    func state(reply: @escaping (Bool) -> Void) { reply(sleepDisabled()) }
}

final class Listener: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection c: NSXPCConnection) -> Bool {
        guard requirement != nil else {  // never accept unauthenticated root commands
            NSLog("CmdPocketHelper: refusing pid \(c.processIdentifier): helper is ad-hoc signed")
            return false
        }
        let session = Session()
        let id = ObjectIdentifier(session)
        c.exportedInterface = NSXPCInterface(with: HelperProtocol.self)
        c.exportedObject = session
        // App quit or crashed → kernel closes the port → invalidation → turn it back off.
        c.invalidationHandler = {
            DispatchQueue.main.async {
                if owners.remove(id) != nil || restoreFailed, owners.isEmpty {
                    restoreFailed = !setSleepDisabled(false) && !setSleepDisabled(false)  // one retry
                    if restoreFailed { NSLog("CmdPocketHelper: could not restore sleep; staying up to retry") }
                }
                connections -= 1
                // Idle: launchd starts us again on the next connection. Not while sleep is still ours to restore
                // (next connection's end or SIGTERM retries).
                if connections == 0, !restoreFailed { exit(0) }
            }
        }
        DispatchQueue.main.async { connections += 1 }
        c.resume()
        return true
    }
}

// SIGTERM (unload, shutdown, disable in Login Items): restore sleep if we disabled it, then exit.
signal(SIGTERM, SIG_IGN)
let sigterm = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
sigterm.setEventHandler { releaseIfOwned(); exit(0) }
sigterm.resume()

let delegate = Listener()
let listener = NSXPCListener(machServiceName: Helper.machService)
if let requirement { listener.setConnectionCodeSigningRequirement(requirement) }
listener.delegate = delegate
listener.resume()
// Started for callers that were all refused → nothing will ever end us: don't idle as root.
DispatchQueue.main.asyncAfter(deadline: .now() + 30) { if connections == 0, owners.isEmpty, !restoreFailed { exit(0) } }
dispatchMain()
