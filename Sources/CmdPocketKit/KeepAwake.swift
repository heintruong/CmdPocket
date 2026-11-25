import Foundation

/// Mirrors `SMAppService.Status` raw values (Kit can't import ServiceManagement).
public enum HelperStatus: Int { case notRegistered, enabled, requiresApproval, notFound }

/// Lid-closed row state (UI §8).
public enum LidState: Equatable {
    case notRegistered, needsApproval, pending, enabled, busy, error, unavailable

    public init(status: HelperStatus, signed: Bool, busy: Bool, failed: Bool, approvalOpened: Bool) {
        // Only an ad-hoc build is "unavailable". `.notFound` is what SMAppService reports for a daemon that was never
        // registered, so it must stay switchable: the first toggle calls register(), whose error is shown if it fails.
        if !signed { self = .unavailable }
        else if busy { self = .busy }
        else if status == .requiresApproval { self = approvalOpened ? .pending : .needsApproval }
        else if failed { self = .error }
        else { self = status == .enabled ? .enabled : .notRegistered }   // .notRegistered / .notFound
    }

    /// The switch is usable only when a call can actually be made.
    public var toggleEnabled: Bool { self == .notRegistered || self == .enabled || self == .error }
}
