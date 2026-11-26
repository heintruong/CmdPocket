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

/// Lid mode (SPEC §8): what to do with the display when the lid moves. SleepDisabled keeps the system awake but leaves
/// the built-in panel lit when nothing else is connected, so we sleep the display ourselves; with an external display
/// macOS already turns the built-in panel off (clamshell mode) and we leave it alone. Lid open: wake what we slept.
public enum LidAction: String { case none, sleepDisplay, wakeDisplay }

public enum Clamshell {
    /// kIOPMMessageClamshellStateChange = iokit_family_msg(sub_iokit_powermanagement, 0x100) (IOPM.h; a macro Swift
    /// can't import): sys_iokit err_system(0x38) | err_sub(13) | 0x100.
    public static let stateChangeMessage: UInt32 = 0x38 << 26 | 13 << 14 | 0x100
    /// The message argument's bit 0 (kClamshellStateBit): lid closed.
    public static func closed(argument: UInt) -> Bool { argument & 1 != 0 }

    public static func action(closed: Bool, external: Bool, slept: Bool) -> LidAction {
        closed ? (external ? .none : .sleepDisplay) : (slept ? .wakeDisplay : .none)
    }
}
