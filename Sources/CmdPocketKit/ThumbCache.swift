/// Switcher thumbnails kept between sessions (SPEC §5: the HUD shows them in its first frame). At most `capacity`
/// images; over that the least recently used window goes. "Used" = listed in the switcher (MRU order) or its app was
/// just left, whether or not it has an image yet, so a session longer than `capacity` keeps its first cards.
/// Times are seconds on any monotonic clock.
public struct ThumbCache<Image> {
    public let capacity: Int
    private var images: [UInt32: (image: Image, at: Double)] = [:]
    private var used: [UInt32: Int] = [:]
    private var tick = 0

    public init(capacity: Int) { self.capacity = capacity }

    public var count: Int { images.count }
    public subscript(id: UInt32) -> Image? { images[id]?.image }

    /// Marks `ids` used, the first one most recently.
    public mutating func use(_ ids: [UInt32]) {
        for id in ids.reversed() { tick += 1; used[id] = tick }
    }

    /// `ids` (order kept) with no image or one older than `maxAge`.
    public func stale(_ ids: [UInt32], now: Double, maxAge: Double) -> [UInt32] {
        ids.filter { images[$0].map { now - $0.at > maxAge } ?? true }
    }

    /// Stores a capture; over capacity the least recently used image is dropped (possibly this one).
    public mutating func insert(_ id: UInt32, _ image: Image, at now: Double) {
        if used[id] == nil { tick += 1; used[id] = tick }
        images[id] = (image, now)
        while images.count > capacity, let lru = images.keys.min(by: { used[$0, default: 0] < used[$1, default: 0] }) {
            images[lru] = nil
        }
    }

    public mutating func remove(_ id: UInt32) {
        images[id] = nil
        used[id] = nil
    }

    /// Forgets windows that no longer exist.
    public mutating func keep(only alive: Set<UInt32>) {
        images = images.filter { alive.contains($0.key) }
        used = used.filter { alive.contains($0.key) }
    }
}
