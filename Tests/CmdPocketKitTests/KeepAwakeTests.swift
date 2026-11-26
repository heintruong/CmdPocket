import Foundation
import Testing
@testable import CmdPocketKit

@Test func lidStateMapping() {
    func s(_ st: HelperStatus, signed: Bool = true, busy: Bool = false, failed: Bool = false, opened: Bool = false) -> LidState {
        LidState(status: st, signed: signed, busy: busy, failed: failed, approvalOpened: opened)
    }
    #expect(s(.notRegistered) == .notRegistered)
    #expect(s(.enabled) == .enabled)
    #expect(s(.requiresApproval) == .needsApproval)
    #expect(s(.requiresApproval, opened: true) == .pending)
    #expect(s(.requiresApproval, failed: true) == .needsApproval)   // approval wins over a stale error
    #expect(s(.enabled, failed: true) == .error)
    #expect(s(.enabled, busy: true, failed: true) == .busy)
    #expect(s(.notFound) == .notRegistered)                         // never registered yet: switchable, not "unsigned"
    #expect(s(.notFound, failed: true) == .error)
    #expect(s(.enabled, signed: false, busy: true) == .unavailable)  // ad-hoc: never usable
}

@Test func lidToggleEnabledOnlyWhenCallable() {
    #expect(LidState.notRegistered.toggleEnabled && LidState.enabled.toggleEnabled && LidState.error.toggleEnabled)
    for s in [LidState.needsApproval, .pending, .busy, .unavailable] { #expect(!s.toggleEnabled) }
}

@Test func clamshellDecoding() {
    #expect(Clamshell.stateChangeMessage == 0xE003_4100)
    #expect(Clamshell.closed(argument: 0b01) && Clamshell.closed(argument: 0b11))
    #expect(!Clamshell.closed(argument: 0b10) && !Clamshell.closed(argument: 0))
    #expect(Clamshell.action(closed: true, external: false, slept: false) == .sleepDisplay)
    #expect(Clamshell.action(closed: true, external: true, slept: false) == .none)       // macOS clamshell mode
    #expect(Clamshell.action(closed: false, external: false, slept: true) == .wakeDisplay)
    #expect(Clamshell.action(closed: false, external: true, slept: false) == .none)
}
