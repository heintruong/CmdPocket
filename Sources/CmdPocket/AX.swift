import AppKit
import ApplicationServices

/// Accessibility helper (ARCHITECTURE §6). Every call to another app runs on `AX.queue`.
/// Frames are raw AX/CG coordinates (origin top-left of the primary display); conversions live in Kit.
enum AX {
    static let queue = DispatchQueue(label: "cmdpocket.ax", qos: .userInitiated)

    /// The system-wide element sets the process-global messaging timeout (header: AXUIElement.h).
    static func setGlobalTimeout() { AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.1) }

    // MARK: attributes

    static func attr<T>(_ e: AXUIElement, _ name: String, as _: T.Type = T.self) -> T? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success else { return nil }
        return v as? T
    }

    @discardableResult
    static func set(_ e: AXUIElement, _ name: String, _ value: CFTypeRef) -> AXError {
        let err = AXUIElementSetAttributeValue(e, name as CFString, value)
        if err != .success { Log.write("ax.set \(name) err=\(err.rawValue)") }
        return err
    }

    static func focusedWindow(pid: pid_t) -> AXUIElement? {
        attr(AXUIElementCreateApplication(pid), kAXFocusedWindowAttribute, as: AXUIElement.self)
    }

    static func windows(pid: pid_t) -> [AXUIElement] {
        attr(AXUIElementCreateApplication(pid), kAXWindowsAttribute, as: [AXUIElement].self) ?? []
    }

    static func isStandard(_ w: AXUIElement) -> Bool { attr(w, kAXSubroleAttribute, as: String.self) == kAXStandardWindowSubrole }
    static func isMinimized(_ w: AXUIElement) -> Bool { attr(w, kAXMinimizedAttribute, as: Bool.self) ?? false }
    static func title(_ w: AXUIElement) -> String? { attr(w, kAXTitleAttribute, as: String.self) }

    // MARK: frames

    static func position(_ w: AXUIElement) -> CGPoint? {
        guard let v = attr(w, kAXPositionAttribute, as: AXValue.self) else { return nil }
        var p = CGPoint.zero
        return AXValueGetValue(v, .cgPoint, &p) ? p : nil
    }

    static func size(_ w: AXUIElement) -> CGSize? {
        guard let v = attr(w, kAXSizeAttribute, as: AXValue.self) else { return nil }
        var s = CGSize.zero
        return AXValueGetValue(v, .cgSize, &s) ? s : nil
    }

    static func frame(_ w: AXUIElement) -> CGRect? {
        guard let p = position(w), let s = size(w) else { return nil }
        return CGRect(origin: p, size: s)
    }

    @discardableResult
    static func setPosition(_ w: AXUIElement, _ p: CGPoint) -> AXError {
        var p = p
        return set(w, kAXPositionAttribute, AXValueCreate(.cgPoint, &p)!)
    }

    @discardableResult
    static func setSize(_ w: AXUIElement, _ s: CGSize) -> AXError {
        var s = s
        return set(w, kAXSizeAttribute, AXValueCreate(.cgSize, &s)!)
    }

    /// size → position → size (the first size lets the window fit the target screen, the last one
    /// fixes a size the app clamped while still on the old screen). Turns off `AXEnhancedUserInterface`
    /// for the call, which otherwise makes some apps animate frame changes slowly.
    @discardableResult
    static func setFrame(_ w: AXUIElement, _ r: CGRect, pid: pid_t) -> AXError {
        let app = AXUIElementCreateApplication(pid)
        let enhanced = attr(app, "AXEnhancedUserInterface", as: Bool.self) == true
        if enhanced { set(app, "AXEnhancedUserInterface", kCFBooleanFalse) }
        defer { if enhanced { set(app, "AXEnhancedUserInterface", kCFBooleanTrue) } }
        setSize(w, r.size)
        let err = setPosition(w, r.origin)
        setSize(w, r.size)
        return err
    }

    // MARK: window id + raise

    private typealias GetWindowFn = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    /// Private SPI resolved with dlsym so a missing symbol can't crash launch.
    private static let getWindow: GetWindowFn? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow")
        .map { unsafeBitCast($0, to: GetWindowFn.self) }

    static func windowID(_ w: AXUIElement) -> CGWindowID? {
        var id: CGWindowID = 0
        guard let f = getWindow, f(w, &id) == .success, id != 0 else { return nil }
        return id
    }

    /// An app's AX windows keyed by CGWindowID (the CGWindowList ↔ AX bridge).
    static func windowsByID(pid: pid_t) -> [CGWindowID: AXUIElement] {
        Dictionary(windows(pid: pid).compactMap { w in windowID(w).map { ($0, w) } }, uniquingKeysWith: { a, _ in a })
    }

    /// Unminimise → app frontmost → window main + raise.
    static func raise(_ w: AXUIElement, pid: pid_t) {
        if isMinimized(w) { set(w, kAXMinimizedAttribute, kCFBooleanFalse) }
        activate(pid: pid)
        set(w, kAXMainAttribute, kCFBooleanTrue)
        let err = AXUIElementPerformAction(w, kAXRaiseAction as CFString)
        if err != .success { Log.write("ax.raise err=\(err.rawValue)") }
    }

    /// Unhide + app frontmost via AX. If the app refuses (an Electron app answered kAXErrorAPIDisabled to a
    /// trusted client) or times out, `NSRunningApplication.activate()`, which doesn't go through the app's AX:
    /// it brings the app's key window, so the chosen window only if it is that one.
    static func activate(pid: pid_t) {
        let app = NSRunningApplication(processIdentifier: pid)
        if app?.isHidden == true { app?.unhide() }
        guard set(AXUIElementCreateApplication(pid), kAXFrontmostAttribute, kCFBooleanTrue) != .success else { return }
        Log.write("ax.activate fallback pid=\(pid) ok=\(app?.activate() ?? false)")
    }
}

extension CGRect {
    func isClose(to r: CGRect, tolerance t: CGFloat) -> Bool {
        abs(minX - r.minX) <= t && abs(minY - r.minY) <= t && abs(width - r.width) <= t && abs(height - r.height) <= t
    }
}
