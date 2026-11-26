import AppKit
import CmdPocketKit
import ScreenCaptureKit

/// M4 Chụp màn hình (SPEC §7, ARCHITECTURE §7): hotkey → permission → capture the pointer's screen → overlay.
/// Nothing exists between captures: no prefetch, no cached image, no panel. Main thread.
final class ScreenshotModule: Module {
    let id = ModuleID.screenshot

    private var overlay: Overlay?
    private var pending: DispatchWorkItem?   // a capture is in flight (its timeout); nil = none

    func start() {}

    func stop() {
        pending?.cancel()   // a capture still in flight is dropped when it lands
        pending = nil
        overlay?.close()
        overlay = nil
    }

    func handle(_ action: Action, event: CGEvent?) {
        guard overlay == nil, pending == nil else { return }
        guard CGPreflightScreenCaptureAccess() else { return MenuBar.shared.show() }   // the menu's permission row = the guide (UI §7)
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main else { return }
        if let event {
            capture(screen, t0: event.timestamp)
        } else {
            // From the menu row (runs after the menu closed): let it leave the composited frame first (UI §2).
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [self] in capture(screen, t0: clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) }
        }
    }

    /// Tab in the overlay: fresh capture of the next display; selection and annotations are dropped (UI §6).
    func nextDisplay() {
        guard let current = overlay?.screen, pending == nil, NSScreen.screens.count > 1 else { return }
        let all = NSScreen.screens
        let i = all.firstIndex { $0.frame == current.frame } ?? -1
        capture(all[(i + 1) % all.count], t0: clock_gettime_nsec_np(CLOCK_UPTIME_RAW))
    }

    /// `t0` = triggering event time (ns, CLOCK_UPTIME_RAW) for `shot overlay_ms`.
    private func capture(_ screen: NSScreen, t0: UInt64) {
        // ScreenCaptureKit may never call back: without this one-shot, `pending` would block every later capture.
        let timeout = DispatchWorkItem { [weak self] in
            self?.pending = nil
            Log.write("shot capture_timeout")
        }
        pending = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: timeout)
        Self.grab(screen) { [self] img in
            DispatchQueue.main.async { [self] in
                guard pending === timeout else { return }   // module turned off, or timed out
                timeout.cancel()
                pending = nil
                guard let img else {
                    Log.write("shot capture_failed")
                    return Toast.show(symbol: "exclamationmark.triangle.fill", L("Không chụp được màn hình", "Couldn't capture the screen"))
                }
                overlay?.close()
                let o = Overlay(image: Self.stableColorSpace(img), screen: screen, module: self)
                overlay = o
                o.show()
                Log.write("shot overlay_ms=\(String(format: "%.2f", Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) &- t0) / 1e6)) px=\(img.width)x\(img.height) key=\(o.isKey ? 1 : 0)")
            }
        }
    }

    /// Called by the overlay when it closes (copy, save, Esc).
    func overlayClosed(_ o: Overlay) {
        if overlay === o { overlay = nil }
    }

    /// Every SCK image carries a new CGColorSpace instance; ColorSync caches transforms (272 KB tables) per instance,
    /// so footprint grew ~4 MB per capture. Re-tag the image (no pixel copy) with one instance per ICC profile.
    private static var spaces: [Data: CGColorSpace] = [:]
    private static func stableColorSpace(_ img: CGImage) -> CGImage {
        guard let cs = img.colorSpace, let icc = cs.copyICCData() as Data? else { return img }
        let stable = spaces[icc] ?? cs
        spaces[icc] = stable
        return stable === cs ? img : img.copy(colorSpace: stable) ?? img
    }

    /// Full-backing-resolution image of `screen` (verified: 2320×1305 pt @2x → 4640×2610 px), or nil.
    private static func grab(_ screen: NSScreen, _ done: @escaping (CGImage?) -> Void) {
        let f = screen.frame, primaryHeight = NSScreen.screens.first?.frame.height ?? f.maxY
        if #available(macOS 15.2, *) {
            // Display space: top-left origin of the primary display, points. No content enumeration (the slow part).
            SCScreenshotManager.captureImage(in: CGRect(x: f.minX, y: primaryHeight - f.maxY, width: f.width, height: f.height)) { img, _ in done(img) }
            return
        }
        let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        let scale = screen.backingScaleFactor
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { content, _ in
            guard let display = content?.displays.first(where: { $0.displayID == displayID }) else { return done(nil) }
            let cfg = SCStreamConfiguration()
            cfg.width = Int(f.width * scale)
            cfg.height = Int(f.height * scale)
            cfg.showsCursor = false
            cfg.captureResolution = .best
            SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: display, excludingWindows: []), configuration: cfg) { img, _ in done(img) }
        }
    }
}
