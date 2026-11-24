import CoreGraphics

/// Original-frame memory for "Khôi phục" (SPEC 4.1/4.2), keyed by a window identity (e.g. CGWindowID).
/// Not thread-safe: use from AX.queue only.
public struct RestoreStore<Key: Hashable> {
    private var originals: [Key: CGRect] = [:]

    public init() {}

    /// Remembers `current` as the window's original frame unless one is already stored; call before every snap/cascade.
    public mutating func record(_ key: Key, current: CGRect) {
        if originals[key] == nil { originals[key] = current }
    }

    /// Removes and returns the original frame, clamped into the nearest display if it is off every display.
    public mutating func restore(_ key: Key, visibles: [CGRect]) -> CGRect? {
        originals.removeValue(forKey: key).map { Geometry.clampToScreens($0, visibles) }
    }

    /// Forgets every window (module stopped).
    public mutating func removeAll() { originals.removeAll() }
    // ponytail: entries for closed windows are never pruned (≈40 B each); prune on miss if it ever matters.
}
