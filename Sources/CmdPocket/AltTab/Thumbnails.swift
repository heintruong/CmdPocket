import AppKit
import CmdPocketKit
import ScreenCaptureKit

/// Switcher thumbnails (ScreenCaptureKit, only with Screen Recording; icons otherwise) and the cache that outlives the
/// HUD, so a reopened HUD has its images in the first frame and fresh captures swap in after. Filled only on events
/// (switcher open, app left), never on a timer; one SCShareableContent fetch per burst of requests. Main thread; owned
/// by the running module (freed on stop).
final class Thumbnails {
    /// A capture landed (main): the HUD swaps it in while open.
    var onImage: ((CGWindowID, CGImage) -> Void)?
    /// Capture box in pixels (each window aspect-fit inside): the HUD well of the last layout, 200 pt tier @2x before any.
    var box = CGSize(width: 376, height: 236)

    // ponytail: 30 × ≤ 376×236 px IOSurface images, ~50 KB each in phys_footprint (PERF.md M2); shrink `box` if that grows.
    private var cache = ThumbCache<CGImage>(capacity: 30)
    private var queue: [(id: CGWindowID, size: CGSize)] = []
    private var windows: [CGWindowID: SCWindow]?   // this burst's shareable content; nil between bursts
    private var fetching = false
    private var capturing: Set<CGWindowID> = []
    private var stats = (t0: UInt64(0), sc: 0.0, first: 0.0, n: 0)

    /// A capture younger than this is not redone (switcher reopened, app left right after a session).
    private static let fresh = 1.0
    private static var now: Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1e9 }   // counts sleep

    func image(_ id: CGWindowID) -> CGImage? { cache[id] }

    /// Queues captures of `items` (switcher order = most recent first) whose image is missing or not fresh.
    /// `urgent` (switcher open) goes before queued work.
    func refresh(_ items: [WindowItem], urgent: Bool) {
        guard !items.isEmpty, CGPreflightScreenCaptureAccess() else { return }   // no permission: icons only, nothing kept
        cache.use(items.map(\.id))
        let items = items.filter { !$0.minimized && !capturing.contains($0.id) }
        let stale = Set(cache.stale(items.map(\.id), now: Self.now, maxAge: Self.fresh))
        guard !stale.isEmpty else { return }
        let new = items.filter { stale.contains($0.id) }.map { (id: $0.id, size: $0.bounds.size) }
        queue.removeAll { stale.contains($0.id) }
        queue = urgent ? new + queue : queue + new
        if windows == nil { fetch() } else { pump() }
    }

    private func fetch() {
        guard !fetching else { return }
        fetching = true
        stats = (clock_gettime_nsec_np(CLOCK_UPTIME_RAW), 0, 0, 0)
        SCShareableContent.getExcludingDesktopWindows(true, onScreenWindowsOnly: false) { [weak self] content, _ in
            let wins = content.map { Dictionary($0.windows.map { ($0.windowID, $0) }, uniquingKeysWith: { a, _ in a }) }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                fetching = false
                stats.sc = Self.ms(since: stats.t0)
                guard let wins else { queue = []; return }
                cache.keep(only: Set(wins.keys))   // closed windows
                windows = wins
                pump()
            }
        }
    }

    /// ≤ 4 captures in flight (the capture service runs them one at a time, ~20 ms each: more buys nothing).
    private func pump() {
        guard let wins = windows else { return }
        while capturing.count < 4, !queue.isEmpty {
            let (id, size) = queue.removeFirst()
            // ponytail: a window newer than this burst's content waits for the next request.
            guard let w = wins[id] else { continue }
            capturing.insert(id)
            let px = SwitcherGrid.aspectFit(size, in: CGRect(origin: .zero, size: box)).size
            let cfg = SCStreamConfiguration()
            cfg.width = Int(px.width)
            cfg.height = Int(px.height)
            cfg.showsCursor = false
            cfg.ignoreShadowsSingleWindow = true
            SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: w), configuration: cfg) { [weak self] img, _ in
                DispatchQueue.main.async { [weak self] in self?.landed(id, img) }
            }
        }
        guard capturing.isEmpty, queue.isEmpty else { return }
        windows = nil
        Log.write("thumbs n=\(stats.n) sc_ms=\(String(format: "%.1f", stats.sc)) first_ms=\(String(format: "%.1f", stats.first)) last_ms=\(String(format: "%.1f", Self.ms(since: stats.t0))) cached=\(cache.count)")
    }

    private func landed(_ id: CGWindowID, _ img: CGImage?) {
        capturing.remove(id)
        if let img {
            cache.insert(id, img, at: Self.now)
            if stats.n == 0 { stats.first = Self.ms(since: stats.t0) }
            stats.n += 1
            onImage?(id, img)
        } else {
            cache.remove(id)   // gone or not capturable
        }
        pump()
    }

    private static func ms(since t: UInt64) -> Double { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) &- t) / 1e6 }
}
