import CoreGraphics

/// Snap layouts that a window can be "in" (SPEC 4.1). Centre is not a layout: it keeps the size.
public enum Layout: CaseIterable, Sendable {
    case left, right, top, bottom, maximize, topLeft, topRight, bottomLeft, bottomRight
}

/// Window geometry (SPEC §4). Every rect is in AX coordinates (origin = top-left of the primary
/// screen, y grows down) unless a function says otherwise; `visible` = screen visible frame in AX coords.
/// The edge a cascade column hugs (SPEC 4.2 / 4.5).
public enum ColumnSide: Sendable { case left, right }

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
    /// Column windows (`portrait`) go in a column at the `side` edge, frontmost nearest the edge: with `ratio` nil they
    /// keep their size (top-aligned, packed inwards); with a `ratio` (SPEC 4.5) the column is `ratio` × visible width
    /// (clamped) split equally, full height each. `portrait` overrides the per-window aspect test.
    /// The others form the cluster in the rest (the area): same size, each one `peek` further down-right — see
    /// `clusterLayout`. Forward: frontmost top-left; backward: mirrored (frontmost bottom-right, stepping up-left).
    public static func cascade(_ frames: [CGRect], in v: CGRect, backward: Bool = false,
                               ratio: Double? = nil, portrait: [Bool]? = nil, side: ColumnSide = .right,
                               peek: CGFloat = 32) -> [CGRect] {
        let portrait = portrait ?? frames.map(isPortrait)
        let allPortrait = !portrait.contains(false)
        var out = frames
        let column = allPortrait ? [] : frames.indices.filter { portrait[$0] }
        var edge = side == .right ? v.maxX : v.minX     // inner edge of the column so far
        let equal = ratio.map { v.width * CGFloat(clampColumnRatio($0)) / CGFloat(max(column.count, 1)) }
        for i in column {
            let w = min(equal ?? frames[i].width, v.width), h = equal == nil ? frames[i].height : v.height
            let r = clamp(CGRect(x: side == .right ? edge - w : edge, y: v.minY, width: w, height: h), into: v)
            out[i] = r
            edge = side == .right ? r.minX : r.maxX
        }
        let used = side == .right ? v.maxX - edge : edge - v.minX
        // ponytail: a portrait strip wider than 3/4 of the screen is ignored for the landscape area (windows overlap it).
        var area = v
        if v.width - used >= v.width / 4 {
            area.size.width = v.width - used
            if side == .left { area.origin.x = edge }
        }
        let cascading = frames.indices.filter { allPortrait || !portrait[$0] }
        let n = cascading.count
        guard n > 1 else {
            if let i = cascading.first { out[i] = area }
            return out
        }
        let (size, dx, dy) = clusterLayout(n: n, area: area.size, peek: peek)
        for (k, i) in cascading.enumerated() {
            let ox = CGFloat(k) * dx, oy = CGFloat(k) * dy
            let p = backward ? CGPoint(x: area.maxX - size.width - ox, y: area.maxY - size.height - oy)
                             : CGPoint(x: area.minX + ox, y: area.minY + oy)
            out[i] = CGRect(origin: p, size: size)
        }
        return out
    }

    /// Vertical cascade step, independent of the peek setting (SPEC 4.2).
    public static let clusterStepY: CGFloat = 32

    /// Below this a cluster window is too small to use (SPEC 4.2).
    public static let clusterMinSide: CGFloat = 240

    /// Size and steps of `n` ≥ 2 cluster windows in an area W × H (SPEC 4.2): horizontal step dx = d (the peek setting),
    /// vertical step dy = a fixed 32 pt (taller windows): w = W − (n−1)·dx, h = H − (n−1)·dy. Each window j keeps a dx × dy patch no
    /// other window covers in any z-order: x ∈ [(j−1)dx + w, j·dx + w] is right of every window in front of it,
    /// y ∈ [j·dy, (j+1)·dy) above every window behind it. Degenerate guard: if w or h would drop below 240 pt, that step
    /// shrinks (to 0 at worst) so every window keeps ≥ 240 pt (or the whole area) and stays inside.
    public static func clusterLayout(n: Int, area: CGSize, peek: CGFloat) -> (size: CGSize, dx: CGFloat, dy: CGFloat) {
        let gaps = CGFloat(n - 1)
        let dx = max(0, min(peek, (area.width - clusterMinSide) / gaps))
        let dy = max(0, min(clusterStepY, (area.height - clusterMinSide) / gaps))
        return (CGSize(width: area.width - gaps * dx, height: area.height - gaps * dy), dx, dy)
    }

    // MARK: Portrait column (SPEC 4.5)

    /// Column width as a fraction of the visible width: the column keeps ≥ 15 % (still usable for a phone
    /// emulator on a laptop screen), the landscape cluster ≥ 35 %.
    public static let columnRatioRange: ClosedRange<Double> = 0.15...0.65
    /// One ⌃⌥= / ⌃⌥- press.
    public static let columnRatioStep = 0.1

    /// Which edge a window the user put in a column hugs: full visible height, flush with the left or right edge,
    /// narrower than the screen (a ⌃⌥←/→ half, a resized column…). Display-independent, unlike the aspect test: half of a
    /// wide external screen is landscape. `tol` absorbs apps that round their size (Terminal's character grid).
    public static func edgeColumn(_ r: CGRect, in v: CGRect, tol: CGFloat = 16) -> ColumnSide? {
        guard abs(r.minY - v.minY) <= tol, abs(r.maxY - v.maxY) <= tol, r.width < v.width - tol else { return nil }
        if abs(r.minX - v.minX) <= tol { return .left }
        if abs(r.maxX - v.maxX) <= tol { return .right }
        return nil
    }

    /// Portrait = taller than 1.15 × its width (SPEC 4.2).
    public static func isPortrait(_ r: CGRect) -> Bool { r.height > r.width * 1.15 }

    public static func clampColumnRatio(_ r: Double) -> Double {
        min(max(r, columnRatioRange.lowerBound), columnRatioRange.upperBound)
    }

    /// Ratio for a column `width` points wide in `v`, clamped.
    public static func columnRatio(fromColumnWidth width: CGFloat, in v: CGRect) -> Double {
        clampColumnRatio(Double(width / v.width))
    }

    /// `r` one step wider or narrower, clamped.
    public static func stepColumnRatio(_ r: Double, wider: Bool) -> Double {
        clampColumnRatio(r + (wider ? columnRatioStep : -columnRatioStep))
    }

    /// The ratio the column really gets once its windows answered a resize to `ratio` (SPEC 4.5). An app refuses a width
    /// below its own minimum, as it does for a mouse drag, and none exposes that minimum via AX, so `widths` are the column
    /// windows' widths read back after the set. The equal split widens to the widest of them (1 pt slack: apps round sizes),
    /// so the stored ratio is never narrower than the column is and the cluster laid out with it never overlaps the column.
    /// `ratio` (clamped) when every window took its share; the same as before a ⌃⌥- at the minimum (a no-op).
    // ponytail: capped at the 65 % bound like any ratio; a column window whose minimum is wider than that overlaps the cluster.
    public static func adoptColumnRatio(_ ratio: Double, widths: [CGFloat], in v: CGRect) -> Double {
        let r = clampColumnRatio(ratio), n = CGFloat(max(widths.count, 1))
        let share = v.width * CGFloat(r) / n, widest = widths.max() ?? 0
        return widest > share + 1 ? columnRatio(fromColumnWidth: widest * n, in: v) : r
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

    /// Frame `elapsed` seconds into a re-flow that animates sizes too (SPEC 4.5), same easing; whole points (apps round
    /// sizes anyway); equals `b` once the slide is over.
    public static func slideFrame(from a: CGRect, to b: CGRect, elapsed: Double) -> CGRect {
        let k = CGFloat(easeOutCubic(elapsed / slideDuration))
        func f(_ x: CGFloat, _ y: CGFloat) -> CGFloat { (x + (y - x) * k).rounded() }
        return CGRect(x: f(a.minX, b.minX), y: f(a.minY, b.minY), width: f(a.width, b.width), height: f(a.height, b.height))
    }

    // MARK: Private

    static func close(_ a: CGRect, _ b: CGRect, _ t: CGFloat) -> Bool {
        abs(a.minX - b.minX) <= t && abs(a.minY - b.minY) <= t && abs(a.maxX - b.maxX) <= t && abs(a.maxY - b.maxY) <= t
    }

    static func distance(_ p: CGPoint, _ r: CGRect) -> CGFloat {
        hypot(max(r.minX - p.x, 0, p.x - r.maxX), max(r.minY - p.y, 0, p.y - r.maxY))
    }
}
