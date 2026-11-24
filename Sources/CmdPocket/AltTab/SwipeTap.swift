import AppKit
import CmdPocketKit

/// Listen-only trackpad gesture tap (ARCHITECTURE §7 M2). Exists only while `altTab.swipe` is on; it never
/// blocks or changes an event. Callbacks fire only while fingers touch the trackpad.
final class SwipeTap {
    private let onEvent: (SwipeRecognizer.Event) -> Void
    private var port: CFMachPort?, runLoop: CFRunLoop?   // main thread
    private var recognizer = SwipeRecognizer()            // tap thread only
    private var threadPort: CFMachPort?                   // tap thread only

    init(onEvent: @escaping (SwipeRecognizer.Event) -> Void) { self.onEvent = onEvent }

    func start() {
        guard port == nil else { return }
        guard let p = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                                        eventsOfInterest: CGEventMask(1) << 29,   // NSEventTypeGesture
                                        callback: { _, type, event, info in
                                            Unmanaged<SwipeTap>.fromOpaque(info!).takeUnretainedValue().callback(type, event)
                                            return Unmanaged.passUnretained(event)
                                        },
                                        userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return Log.write("swipe.start failed") }
        port = p
        runLoop = TapThread.start(p, name: "cmdpocket.swipe") { [self] in
            threadPort = p
            Log.write("swipe.start")
        }
    }

    func stop() {
        guard let p = port, let rl = runLoop else { return }
        port = nil
        runLoop = nil
        TapThread.stop(p, rl) { [self] in
            threadPort = nil
            recognizer = SwipeRecognizer()
        }
        Log.write("swipe.stop")
    }

    /// Tap thread: touches → recognizer → main.
    private func callback(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let p = threadPort { CGEvent.tapEnable(tap: p, enable: true) }
            return
        }
        guard type.rawValue == 29, let e = NSEvent(cgEvent: event) else { return }
        let touches = e.touches(matching: .touching, in: nil)
        let x = touches.reduce(0.0) { $0 + Double($1.normalizedPosition.x) } / Double(max(1, touches.count))
        guard let out = recognizer.feed(touchCount: touches.count, meanX: x) else { return }
        DispatchQueue.main.async { [onEvent] in onEvent(out) }
    }
}
