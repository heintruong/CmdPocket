import AppKit
import CmdPocketKit
import IOKit.pwr_mgt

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

    func stop() { setDisplayAwake(false) }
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

    func setLidClosed(_ on: Bool) { model.lidClosed = on }
}
