import Foundation

public enum ModuleID: String, CaseIterable, Sendable {
    case windows, altTab, finder, screenshot, keepAwake, otp
}

/// Which queue an action's `handle` runs on (ARCHITECTURE §4).
public enum ActionQueue: Sendable { case main, ax }

/// A key + modifier combo. `mods` uses the CGEventFlags bits 17…20 shifted down by 17, so
/// normalising an event is one shift + mask: shift = 1, control = 2, option = 4, command = 8.
/// Settings encoding: `"keyCode:mods"` with these bits.
public struct Hotkey: Hashable, Sendable {
    public var keyCode: UInt16
    public var mods: UInt8

    public static let shift: UInt8 = 1, control: UInt8 = 2, option: UInt8 = 4, command: UInt8 = 8

    public init(_ keyCode: UInt16, _ mods: UInt8) {
        self.keyCode = keyCode
        self.mods = mods & 0xF
    }

    /// From raw `CGEventFlags`: keeps ⇧⌃⌥⌘ only (drops fn, numericPad, caps lock, device bits).
    public init(keyCode: UInt16, flags: UInt64) {
        self.init(keyCode, Hotkey.mods(flags: flags))
    }

    @inline(__always) public static func mods(flags: UInt64) -> UInt8 { UInt8(truncatingIfNeeded: flags >> 17) & 0xF }

    /// Dictionary key used by the event tap.
    @inline(__always) public static func tableKey(_ keyCode: UInt16, _ mods: UInt8) -> UInt32 { UInt32(keyCode) << 8 | UInt32(mods) }
    public var tableKey: UInt32 { Hotkey.tableKey(keyCode, mods) }

    public var encoded: String { "\(keyCode):\(mods)" }

    public init?(encoded s: String) {
        let parts = s.split(separator: ":")
        guard parts.count == 2, let k = UInt16(parts[0]), let m = UInt8(parts[1]), m <= 0xF else { return nil }
        self.init(k, m)
    }

    public var isFunctionKey: Bool { Hotkey.functionKeys.contains(keyCode) }

    /// Recorder rule (UI §4.6): at least one of ⌘⌃⌥, or an F-key alone/with anything.
    public var isValidShortcut: Bool { mods & (Hotkey.command | Hotkey.control | Hotkey.option) != 0 || isFunctionKey }

    /// Apple glyph order ⌃⌥⇧⌘.
    public static func modsDisplay(_ mods: UInt8) -> String {
        (mods & control != 0 ? "⌃" : "") + (mods & option != 0 ? "⌥" : "")
            + (mods & shift != 0 ? "⇧" : "") + (mods & command != 0 ? "⌘" : "")
    }

    public static func keyName(_ keyCode: UInt16) -> String { keyNames[keyCode] ?? "#\(keyCode)" }

    public var display: String { Hotkey.modsDisplay(mods) + Hotkey.keyName(keyCode) }

    static let functionKeys: Set<UInt16> = [0x7A, 0x78, 0x63, 0x76, 0x60, 0x61, 0x62, 0x64, 0x65, 0x6D,
                                            0x67, 0x6F, 0x69, 0x6B, 0x71, 0x6A, 0x40, 0x4F, 0x50, 0x5A]

    // ponytail: US-ANSI key names; use UCKeyTranslate if non-US users complain.
    static let keyNames: [UInt16: String] = [
        0x00: "A", 0x01: "S", 0x02: "D", 0x03: "F", 0x04: "H", 0x05: "G", 0x06: "Z", 0x07: "X", 0x08: "C",
        0x09: "V", 0x0A: "§", 0x0B: "B", 0x0C: "Q", 0x0D: "W", 0x0E: "E", 0x0F: "R", 0x10: "Y", 0x11: "T",
        0x12: "1", 0x13: "2", 0x14: "3", 0x15: "4", 0x16: "6", 0x17: "5", 0x18: "=", 0x19: "9", 0x1A: "7",
        0x1B: "-", 0x1C: "8", 0x1D: "0", 0x1E: "]", 0x1F: "O", 0x20: "U", 0x21: "[", 0x22: "I", 0x23: "P",
        0x24: "↩", 0x25: "L", 0x26: "J", 0x27: "'", 0x28: "K", 0x29: ";", 0x2A: "\\", 0x2B: ",", 0x2C: "/",
        0x2D: "N", 0x2E: "M", 0x2F: ".", 0x30: "Tab", 0x31: "Space", 0x32: "`", 0x33: "⌫", 0x35: "Esc",
        0x41: "Num.", 0x43: "Num*", 0x45: "Num+", 0x47: "Clear", 0x4B: "Num/", 0x4C: "⌤", 0x4E: "Num-",
        0x51: "Num=", 0x52: "Num0", 0x53: "Num1", 0x54: "Num2", 0x55: "Num3", 0x56: "Num4", 0x57: "Num5",
        0x58: "Num6", 0x59: "Num7", 0x5B: "Num8", 0x5C: "Num9",
        0x7A: "F1", 0x78: "F2", 0x63: "F3", 0x76: "F4", 0x60: "F5", 0x61: "F6", 0x62: "F7", 0x64: "F8",
        0x65: "F9", 0x6D: "F10", 0x67: "F11", 0x6F: "F12", 0x69: "F13", 0x6B: "F14", 0x71: "F15",
        0x6A: "F16", 0x40: "F17", 0x4F: "F18", 0x50: "F19", 0x5A: "F20",
        0x72: "Help", 0x73: "↖", 0x74: "⇞", 0x75: "⌦", 0x77: "↘", 0x79: "⇟",
        0x7B: "←", 0x7C: "→", 0x7D: "↓", 0x7E: "↑",
    ]
}

/// Every hotkey-triggered action. Raw values are the keys of the `hotkeys` settings dictionary.
public enum Action: String, CaseIterable, Sendable {
    case snapLeft, snapRight, snapTop, snapBottom, maximize, center
    case cornerTL, cornerTR, cornerBL, cornerBR, restore, nextDisplay, prevDisplay
    case cascadeForward, cascadeBackward, cascadeWider, cascadeNarrower, swapUp, swapDown
    case altTabCmd, altTabOpt
    case finderCut, finderPaste
    case screenshot

    public var module: ModuleID {
        switch self {
        case .altTabCmd, .altTabOpt: return .altTab
        case .finderCut, .finderPaste: return .finder
        case .screenshot: return .screenshot
        default: return .windows
        }
    }

    public var queue: ActionQueue {
        switch module {
        case .altTab, .screenshot: return .main
        default: return .ax
        }
    }

    /// Not rebindable: ⌘X/⌘V mirror Finder's keys; the switcher trigger is chosen in its own tab.
    public var isFixed: Bool { module == .finder || module == .altTab }

    /// AltTab triggers also own `mods+⇧` ("previous").
    public var isAltTabTrigger: Bool { module == .altTab }

    public var defaultHotkey: Hotkey {
        let co = Hotkey.control | Hotkey.option
        switch self {
        case .snapLeft: return Hotkey(0x7B, co)
        case .snapRight: return Hotkey(0x7C, co)
        case .snapTop: return Hotkey(0x7E, co)
        case .snapBottom: return Hotkey(0x7D, co)
        case .maximize: return Hotkey(0x24, co)
        case .center: return Hotkey(0x08, co)
        case .cornerTL: return Hotkey(0x20, co)
        case .cornerTR: return Hotkey(0x22, co)
        case .cornerBL: return Hotkey(0x26, co)
        case .cornerBR: return Hotkey(0x28, co)
        case .restore: return Hotkey(0x33, co)
        case .nextDisplay: return Hotkey(0x7C, Hotkey.option | Hotkey.command)
        case .prevDisplay: return Hotkey(0x7B, Hotkey.option | Hotkey.command)
        case .cascadeForward: return Hotkey(0x21, co)
        case .cascadeBackward: return Hotkey(0x1E, co)
        case .cascadeWider: return Hotkey(0x18, co)
        case .cascadeNarrower: return Hotkey(0x1B, co)
        case .swapUp: return Hotkey(0x7E, co | Hotkey.shift)
        case .swapDown: return Hotkey(0x7D, co | Hotkey.shift)
        case .altTabCmd: return Hotkey(0x30, Hotkey.command)
        case .altTabOpt: return Hotkey(0x30, Hotkey.option)
        case .finderCut: return Hotkey(0x07, Hotkey.command)
        case .finderPaste: return Hotkey(0x09, Hotkey.command)
        case .screenshot: return Hotkey(0x12, Hotkey.command | Hotkey.shift)
        }
    }

    /// Every combo this action occupies when bound to `hk`.
    public func occupied(_ hk: Hotkey) -> [Hotkey] {
        isAltTabTrigger ? [hk, Hotkey(hk.keyCode, hk.mods | Hotkey.shift)] : [hk]
    }
}

public enum HotkeyTable {
    /// Effective binding of every action: defaults + overrides (`""` = unbound; fixed actions ignore overrides).
    public static func bindings(overrides: [String: String]) -> [Action: Hotkey] {
        var b: [Action: Hotkey] = [:]
        for a in Action.allCases {
            if !a.isFixed, let o = overrides[a.rawValue] {
                if let hk = Hotkey(encoded: o) { b[a] = hk }
            } else {
                b[a] = a.defaultHotkey
            }
        }
        return b
    }

    /// Tap lookup table for the enabled modules. On a (should-never-happen) clash the first action in
    /// `Action.allCases` order wins.
    public static func build(enabled: Set<ModuleID>, bindings: [Action: Hotkey], replaceCmdTab: Bool) -> [UInt32: Action] {
        var t: [UInt32: Action] = [:]
        for a in Action.allCases where enabled.contains(a.module) && (a != .altTabCmd || replaceCmdTab) {
            guard let hk = bindings[a] else { continue }
            for k in a.occupied(hk) where t[k.tableKey] == nil { t[k.tableKey] = a }
        }
        return t
    }

    /// Action (other than `except`) already using `hk`, enabled or not.
    public static func owner(of hk: Hotkey, in bindings: [Action: Hotkey], except: Action? = nil) -> Action? {
        Action.allCases.first { a in a != except && bindings[a].map { a.occupied($0).contains(hk) } == true }
    }

    /// Pairs of actions sharing a combo (only reachable by editing defaults by hand).
    public static func conflicts(_ bindings: [Action: Hotkey]) -> [(Action, Action)] {
        var seen: [Hotkey: Action] = [:]
        var out: [(Action, Action)] = []
        for a in Action.allCases {
            guard let hk = bindings[a] else { continue }
            for k in a.occupied(hk) {
                if let first = seen[k] { out.append((first, a)) } else { seen[k] = a }
            }
        }
        return out
    }
}
