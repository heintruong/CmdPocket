import Foundation

public enum KeepAwake {
    /// End of a display-awake period; `minutes` ≤ 0 = until turned off (nil).
    public static func end(minutes: Int, from now: Date) -> Date? {
        minutes > 0 ? now.addingTimeInterval(TimeInterval(minutes) * 60) : nil
    }
}

/// Mirrors `SMAppService.Status` raw values (Kit can't import ServiceManagement).
public enum HelperStatus: Int { case notRegistered, enabled, requiresApproval, notFound }

/// Lid-closed row state (UI §8).
public enum LidState: Equatable {
    case notRegistered, needsApproval, pending, enabled, busy, error, unavailable

    public init(status: HelperStatus, signed: Bool, busy: Bool, failed: Bool, approvalOpened: Bool) {
        if !signed || status == .notFound { self = .unavailable }
        else if busy { self = .busy }
        else if status == .requiresApproval { self = approvalOpened ? .pending : .needsApproval }
        else if failed { self = .error }
        else { self = status == .enabled ? .enabled : .notRegistered }
    }

    /// The switch is usable only when a call can actually be made.
    public var toggleEnabled: Bool { self == .notRegistered || self == .enabled || self == .error }
}
