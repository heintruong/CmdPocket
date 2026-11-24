import CoreGraphics

/// Snap layouts that a window can be "in" (SPEC 4.1). Centre is not a layout: it keeps the size.
public enum Layout: CaseIterable, Sendable {
    case left, right, top, bottom, maximize, topLeft, topRight, bottomLeft, bottomRight
}

/// Window geometry (SPEC §4). Every rect is in AX coordinates (origin = top-left of the primary
/// screen, y grows down) unless a function says otherwise; `visible` = screen visible frame in AX coords.
public enum Geometry {

    // MARK: Coordinates

    /// AX ↔ AppKit rect conversion (same formula both ways); `primaryHeight` = height of the screen at origin (0,0).
    public static func flip(_ r: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: r.minX, y: primaryHeight - r.minY - r.height, width: r.width, height: r.height)
    }

    // MARK: Snap

    /// Frame of `layout` inside a visible frame.
    public static func frame(_ layout: Layout, in v: CGRect) -> CGRect {
        let w = v.width / 2, h = v.height / 2
        switch layout {
        case .left:        return CGRect(x: v.minX, y: v.minY, width: w, height: v.height)
        case .right:       return CGRect(x: v.minX + w, y: v.minY, width: w, height: v.height)
        case .top:         return CGRect(x: v.minX, y: v.minY, width: v.width, height: h)
        case .bottom:      return CGRect(x: v.minX, y: v.minY + h, width: v.width, height: h)
        case .maximize:    return v
        case .topLeft:     return CGRect(x: v.minX, y: v.minY, width: w, height: h)
        case .topRight:    return CGRect(x: v.minX + w, y: v.minY, width: w, height: h)
        case .bottomLeft:  return CGRect(x: v.minX, y: v.minY + h, width: w, height: h)
        case .bottomRight: return CGRect(x: v.minX + w, y: v.minY + h, width: w, height: h)
        }
    }

    /// `frame` centred in `v`, keeping its size (shrunk to fit if larger).
    public static func centered(_ frame: CGRect, in v: CGRect) -> CGRect {
        let w = min(frame.width, v.width), h = min(frame.height, v.height)
        return CGRect(x: v.midX - w / 2, y: v.midY - h / 2, width: w, height: h)
    }

    /// The snap layout `frame` currently occupies in `v` (every edge within `tolerance`), or nil.
    public static func matchLayout(_ frame: CGRect, in v: CGRect, tolerance: CGFloat = 2) -> Layout? {
        Layout.allCases.first { close(Self.frame($0, in: v), frame, tolerance) }
    }

    // MARK: Displays

    /// Index of the display holding the centre of `frame` (nearest display if none holds it).
    public static func displayIndex(of frame: CGRect, in visibles: [CGRect]) -> Int {
        let c = CGPoint(x: frame.midX, y: frame.midY)
        return visibles.indices.min { distance(c, visibles[$0]) < distance(c, visibles[$1]) } ?? 0
    }

    /// Frame for moving `frame` to the next (or previous) display, cycling by (minX, minY); nil with one display.
    /// Snapped windows keep their layout; others keep size (default) or scale with the visible frames.
    public static func moveToDisplay(_ frame: CGRect, visibles: [CGRect], forward: Bool, scale: Bool = false) -> CGRect? {
        guard visibles.count > 1 else { return nil }
        let order = visibles.indices.sorted { (visibles[$0].minX, visibles[$0].minY) < (visibles[$1].minX, visibles[$1].minY) }
        let pos = order.firstIndex(of: displayIndex(of: frame, in: visibles))!
        let from = visibles[order[pos]], dst = visibles[order[(pos + (forward ? 1 : -1) + order.count) % order.count]]
        if let layout = matchLayout(frame, in: from) { return Self.frame(layout, in: dst) }
        let sx = dst.width / from.width, sy = dst.height / from.height
        if scale {
            return clamp(CGRect(x: dst.minX + (frame.minX - from.minX) * sx, y: dst.minY + (frame.minY - from.minY) * sy,
                                width: frame.width * sx, height: frame.height * sy), into: dst)
        }
        // keepSize: same relative centre, same size (clamped).
        let cx = dst.minX + (frame.midX - from.minX) * sx, cy = dst.minY + (frame.midY - from.minY) * sy
        return clamp(CGRect(x: cx - frame.width / 2, y: cy - frame.height / 2, width: frame.width, height: frame.height), into: dst)
    }

    /// `r` shrunk to fit `v` and shifted fully inside it.
    public static func clamp(_ r: CGRect, into v: CGRect) -> CGRect {
        let w = min(r.width, v.width), h = min(r.height, v.height)
        return CGRect(x: min(max(r.minX, v.minX), v.maxX - w), y: min(max(r.minY, v.minY), v.maxY - h), width: w, height: h)
    }

    /// Restore target: `r` unchanged if it overlaps any display, else clamped into the nearest one.
    public static func clampToScreens(_ r: CGRect, _ visibles: [CGRect]) -> CGRect {
        if visibles.isEmpty || visibles.contains(where: { $0.intersects(r) }) { return r }
        return clamp(r, into: visibles[displayIndex(of: r, in: visibles)])
    }

    // MARK: Cascade (SPEC 4.2)

    /// Cascaded frames for `frames` given front-to-back; result is in the same order.
    /// Forward: frontmost top-left; backward: frontmost bottom-right. Portrait windows keep their size in a
    /// top-aligned strip packed right-to-left from the right edge; landscape ones cascade left of it.
    public static func cascade(_ frames: [CGRect], in v: CGRect, backward: Bool = false) -> [CGRect] {
        let portrait = frames.map { $0.height > $0.width * 1.15 }
        let allPortrait = !portrait.contains(false)
        var out = frames
        var stripLeft = v.maxX
        if !allPortrait {
            for i in frames.indices where portrait[i] {
                let r = clamp(CGRect(x: stripLeft - frames[i].width, y: v.minY, width: frames[i].width, height: frames[i].height), into: v)
                out[i] = r
                stripLeft = r.minX
            }
        }
        // ponytail: a portrait strip wider than 3/4 of the screen is ignored for the landscape area (windows overlap it).
        var area = v
        if stripLeft - v.minX >= v.width / 4 { area.size.width = stripLeft - v.minX }
        let cascading = frames.indices.filter { allPortrait || !portrait[$0] }
        let n = cascading.count
        guard n > 1 else {
            if let i = cascading.first { out[i] = area }
            return out
        }
        let w = area.width * 0.9, h = area.height * 0.9
        let dx = area.width * 0.1 / CGFloat(n - 1), dy = area.height * 0.1 / CGFloat(n - 1)
        for (k, i) in cascading.enumerated() {
            let step = CGFloat(backward ? n - 1 - k : k)
            out[i] = CGRect(x: area.minX + step * dx, y: area.minY + step * dy, width: w, height: h)
        }
        return out
    }

    // MARK: Swap (SPEC 4.4)

    /// Index in `others` of the window just above (`up`) or below `focused` in its stack, or nil.
    /// Stack = windows whose centre is on `screen` and whose size is within 3 pt of `focused`;
    /// order = top edge, then left edge (screen position, not z-order).
    public static func stackNeighbor(of focused: CGRect, among others: [CGRect], on screen: CGRect, up: Bool) -> Int? {
        func key(_ r: CGRect) -> (CGFloat, CGFloat) { (r.minY.rounded(), r.minX.rounded()) }
        let stack = others.indices.filter { i in
            let r = others[i]
            return screen.contains(CGPoint(x: r.midX, y: r.midY))
                && abs(r.width - focused.width) < 3 && abs(r.height - focused.height) < 3
        }
        let me = key(focused)
        if up { return stack.filter { key(others[$0]) < me }.max { key(others[$0]) < key(others[$1]) } }
        return stack.filter { key(others[$0]) > me }.min { key(others[$0]) < key(others[$1]) }
    }

    // MARK: Slide (SPEC 4.3)

    /// Slide animation length in seconds.
    public static let slideDuration = 0.2
    /// Number of 60 fps frames in one slide.
    public static let slideFrameCount = Int((slideDuration * 60).rounded())

    /// Whether a move from `a` to `b` is long enough (≥ 8 pt) to animate.
    public static func shouldSlide(from a: CGPoint, to b: CGPoint) -> Bool {
        hypot(b.x - a.x, b.y - a.y) >= 8
    }

    /// Cubic ease-out of `t` (clamped to 0…1).
    public static func easeOutCubic(_ t: Double) -> Double {
        let u = 1 - min(max(t, 0), 1)
        return 1 - u * u * u
    }

    /// Position `elapsed` seconds into a slide from `a` to `b` (equals `b` once the slide is over).
    public static func slidePosition(from a: CGPoint, to b: CGPoint, elapsed: Double) -> CGPoint {
        let k = CGFloat(easeOutCubic(elapsed / slideDuration))
        return CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k)
    }

    // MARK: Private

    static func close(_ a: CGRect, _ b: CGRect, _ t: CGFloat) -> Bool {
        abs(a.minX - b.minX) <= t && abs(a.minY - b.minY) <= t && abs(a.maxX - b.maxX) <= t && abs(a.maxY - b.maxY) <= t
    }

    static func distance(_ p: CGPoint, _ r: CGRect) -> CGFloat {
        hypot(max(r.minX - p.x, 0, p.x - r.maxX), max(r.minY - p.y, 0, p.y - r.maxY))
    }
}
