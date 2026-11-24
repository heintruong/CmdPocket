import Foundation
import Testing
@testable import CmdPocketKit

@Test func keepAwakeEndDate() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    #expect(KeepAwake.end(minutes: 0, from: now) == nil)
    #expect(KeepAwake.end(minutes: -5, from: now) == nil)
    #expect(KeepAwake.end(minutes: 30, from: now) == now.addingTimeInterval(1800))
    #expect(KeepAwake.end(minutes: 120, from: now) == now.addingTimeInterval(7200))
}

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
    #expect(s(.notFound) == .unavailable)
    #expect(s(.enabled, signed: false, busy: true) == .unavailable)  // ad-hoc: never usable
}

@Test func lidToggleEnabledOnlyWhenCallable() {
    #expect(LidState.notRegistered.toggleEnabled && LidState.enabled.toggleEnabled && LidState.error.toggleEnabled)
    for s in [LidState.needsApproval, .pending, .busy, .unavailable] { #expect(!s.toggleEnabled) }
}
