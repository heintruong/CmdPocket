import Foundation
import CmdPocketKit

/// Three-finger swipe source (ARCHITECTURE §7 M2). Exists only while `altTab.swipe` is on; it only reads touches,
/// never blocks or changes input. Frames arrive only while fingers touch a trackpad: nothing at idle.
///
/// Touches come from the MultitouchSupport framework's contact-frame callback. A gesture CGEventTap is not enough:
/// its NSEventTypeGesture events carry no touch data outside the app under the pointer (`allTouches()` is empty —
/// measured on macOS 27), so the recognizer never saw three fingers.
/// ponytail: private framework, resolved with dlopen/dlsym; if it is missing or changes, swipe logs `swipe.start
/// failed` and stays off (no crash). Trackpads attached after start are picked up on the next start (toggle).
final class SwipeTap {
    private let onEvent: (SwipeRecognizer.Event) -> Void
    private var devices: [AnyObject] = []                 // main thread; strong refs to the MTDevice objects
    private let queue = DispatchQueue(label: "cmdpocket.swipe", qos: .userInteractive)
    private var recognizer = SwipeRecognizer()            // queue only
    // Diagnostics (queue only): one log line per gesture, not per frame.
    private var g = (frames: 0, maxTouches: 0, minX3: 1.0, maxX3: 0.0, out: [String]())

    /// The C callback has no context pointer: it reaches the one live instance through this.
    private static weak var current: SwipeTap?

    init(onEvent: @escaping (SwipeRecognizer.Event) -> Void) { self.onEvent = onEvent }

    func start() {
        guard devices.isEmpty else { return }
        guard let mt = MT.shared, let list = mt.createList()?.takeRetainedValue() as? [AnyObject], !list.isEmpty
        else { return Log.write("swipe.start failed (no multitouch device)") }
        Self.current = self
        for d in list {
            let dev = Unmanaged.passUnretained(d).toOpaque()
            mt.register(dev, SwipeTap.frame)
            mt.start(dev, 0)
        }
        devices = list
        Log.write("swipe.start devices=\(devices.count)")
    }

    func stop() {
        guard let mt = MT.shared, !devices.isEmpty else { return }
        for d in devices {
            let dev = Unmanaged.passUnretained(d).toOpaque()
            mt.unregister(dev, SwipeTap.frame)
            mt.stop(dev)
        }
        devices = []
        if Self.current === self { Self.current = nil }
        queue.async { [self] in recognizer = SwipeRecognizer() }
        Log.write("swipe.stop")
    }

    /// MultitouchSupport thread, once per frame while fingers touch: copy what we need, then hop to `queue`.
    private static let frame: MT.Callback = { _, touches, count, _, _ in
        guard let me = SwipeTap.current else { return 0 }
        var n = 0, sumX = 0.0
        if let touches, count > 0 {
            let t = touches.assumingMemoryBound(to: MTTouch.self)
            for i in 0..<Int(count) where (3...5).contains(t[i].state) {   // making / touching / breaking contact
                n += 1
                sumX += Double(t[i].normalized.position.x)
            }
        }
        let x = n > 0 ? sumX / Double(n) : 0
        me.queue.async { me.feed(n, x) }
        return 0
    }

    private func feed(_ n: Int, _ x: Double) {
        if n == 0 {
            if g.frames > 0 {   // fingers lifted: one summary line per gesture
                Log.write("swipe.gesture frames=\(g.frames) maxTouches=\(g.maxTouches) dx3=\(g.maxX3 >= g.minX3 ? String(format: "%.3f", g.maxX3 - g.minX3) : "-") step=\(SwipeRecognizer.stepDistance) out=[\(g.out.joined(separator: ","))]")
            }
            g = (0, 0, 1.0, 0.0, [])
        } else {
            g.frames += 1
            g.maxTouches = max(g.maxTouches, n)
            if n == 3 { g.minX3 = min(g.minX3, x); g.maxX3 = max(g.maxX3, x) }
        }
        guard let out = recognizer.feed(touchCount: n, meanX: x) else { return }
        g.out.append("\(out)")
        DispatchQueue.main.async { [onEvent] in onEvent(out) }
    }
}

// MARK: MultitouchSupport (private framework, resolved at runtime)

private struct MTPoint { var x: Float; var y: Float }
private struct MTVector { var position: MTPoint; var velocity: MTPoint }
/// One contact as the framework lays it out (96 bytes). Only `state` and `normalized` are read.
private struct MTTouch {
    var frame: Int32; var timestamp: Double; var identifier: Int32; var state: Int32
    var fingerID: Int32; var handID: Int32; var normalized: MTVector; var size: Float; var zero1: Int32
    var angle: Float; var majorAxis: Float; var minorAxis: Float; var absolute: MTVector
    var zero2: Int32; var zero3: Int32; var density: Float
}

private struct MT {
    typealias Callback = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32
    let createList: @convention(c) () -> Unmanaged<CFArray>?
    let register: @convention(c) (UnsafeMutableRawPointer, Callback) -> Void
    let unregister: @convention(c) (UnsafeMutableRawPointer, Callback) -> Void
    let start: @convention(c) (UnsafeMutableRawPointer, Int32) -> Void
    let stop: @convention(c) (UnsafeMutableRawPointer) -> Void

    static let shared: MT? = {
        guard MemoryLayout<MTTouch>.stride == 96,
              let h = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY)
        else { return nil }
        func sym<T>(_ n: String, _: T.Type) -> T? { dlsym(h, n).map { unsafeBitCast($0, to: T.self) } }
        guard let c = sym("MTDeviceCreateList", (@convention(c) () -> Unmanaged<CFArray>?).self),
              let r = sym("MTRegisterContactFrameCallback", (@convention(c) (UnsafeMutableRawPointer, Callback) -> Void).self),
              let u = sym("MTUnregisterContactFrameCallback", (@convention(c) (UnsafeMutableRawPointer, Callback) -> Void).self),
              let s = sym("MTDeviceStart", (@convention(c) (UnsafeMutableRawPointer, Int32) -> Void).self),
              let p = sym("MTDeviceStop", (@convention(c) (UnsafeMutableRawPointer) -> Void).self)
        else { return nil }
        return MT(createList: c, register: r, unregister: u, start: s, stop: p)
    }()
}
