/// Three-finger horizontal swipe → AltTab HUD (SPEC §5). Feed it every gesture frame; it emits
/// `.begin` (open HUD in that direction), `.step` (select next/previous) and `.end` (commit).
public struct SwipeRecognizer {
    public enum Event: Equatable, Sendable { case begin(forward: Bool), step(forward: Bool), end }

    /// Horizontal travel (normalized trackpad width, 0…1) per step.
    // ponytail: guessed constant; calibrate on real trackpads (a full 3-finger sweep is ~0.4–0.6).
    public static let stepDistance = 0.10

    private var anchorX: Double?   // mean x where the current step started; nil = not tracking
    private var active = false     // HUD open

    public init() {}

    /// Feeds one frame: number of touches and their mean normalized x (0 = left edge, right = forward).
    public mutating func feed(touchCount: Int, meanX: Double) -> Event? {
        guard touchCount == 3 else {
            anchorX = nil
            defer { active = false }
            return active ? .end : nil
        }
        guard let anchor = anchorX else { anchorX = meanX; return nil }
        let dx = meanX - anchor
        guard abs(dx) >= Self.stepDistance else { return nil }
        anchorX = meanX
        defer { active = true }
        return active ? .step(forward: dx > 0) : .begin(forward: dx > 0)
    }
}
