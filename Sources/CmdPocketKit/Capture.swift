import CoreGraphics

/// Resize handles of the capture selection (8: edges and corners).
public enum Handle: CaseIterable, Sendable {
    case top, bottom, left, right, topLeft, topRight, bottomLeft, bottomRight
}

/// Screenshot overlay math (SPEC §7, UI §6). All rects/points are overlay points relative to the captured
/// screen, origin top-left, y down (use a flipped overlay view) — the same orientation as the captured CGImage.
/// `bounds` = the overlay view's bounds, origin (0,0).
public enum Capture {
    /// Hit distance (pt) around an edge or corner that grabs it.
    public static let handleSlop: CGFloat = 6

    /// Selection spanned by a drag from `a` to `b` in any direction, clamped to `bounds`, whole points.
    public static func rect(from a: CGPoint, to b: CGPoint, in bounds: CGRect) -> CGRect {
        let p = snap(a, bounds), q = snap(b, bounds)
        return CGRect(x: min(p.x, q.x), y: min(p.y, q.y), width: abs(p.x - q.x), height: abs(p.y - q.y))
    }

    /// Handle under `p` (corners win over edges, nearest edge wins on tiny selections), or nil.
    public static func handle(at p: CGPoint, of s: CGRect) -> Handle? {
        let t = handleSlop
        guard s.insetBy(dx: -t, dy: -t).contains(p) else { return nil }
        let dl = abs(p.x - s.minX), dr = abs(p.x - s.maxX), dt = abs(p.y - s.minY), db = abs(p.y - s.maxY)
        let x: Handle? = min(dl, dr) > t ? nil : (dl <= dr ? .left : .right)
        let y: Handle? = min(dt, db) > t ? nil : (dt <= db ? .top : .bottom)
        switch (x, y) {
        case (.left?, .top?): return .topLeft
        case (.right?, .top?): return .topRight
        case (.left?, .bottom?): return .bottomLeft
        case (.right?, .bottom?): return .bottomRight
        case (let x?, nil): return x
        case (nil, let y?): return y
        default: return nil
        }
    }

    /// Selection after dragging `handle` of `start` (the selection at mouse-down) to `p`; crossing the opposite edge flips it.
    public static func resize(_ start: CGRect, handle h: Handle, to p: CGPoint, in bounds: CGRect) -> CGRect {
        let q = snap(p, bounds)
        var a = CGPoint(x: start.minX, y: start.minY), b = CGPoint(x: start.maxX, y: start.maxY)
        if [.left, .topLeft, .bottomLeft].contains(h) { a.x = q.x }
        if [.right, .topRight, .bottomRight].contains(h) { b.x = q.x }
        if [.top, .topLeft, .topRight].contains(h) { a.y = q.y }
        if [.bottom, .bottomLeft, .bottomRight].contains(h) { b.y = q.y }
        return rect(from: a, to: b, in: bounds)
    }

    /// `start` (the selection at mouse/Space-down) moved by the total drag delta, kept inside `bounds`, whole points.
    public static func move(_ start: CGRect, dx: CGFloat, dy: CGFloat, in bounds: CGRect) -> CGRect {
        Geometry.clamp(start.offsetBy(dx: dx.rounded(), dy: dy.rounded()), into: bounds)
    }

    /// Crop rect in the captured image's pixels (pixel-aligned) for selection `s` on a screen with backing `scale`.
    public static func pixelRect(_ s: CGRect, scale: CGFloat) -> CGRect {
        let x0 = (s.minX * scale).rounded(), y0 = (s.minY * scale).rounded()
        return CGRect(x: x0, y: y0, width: (s.maxX * scale).rounded() - x0, height: (s.maxY * scale).rounded() - y0)
    }

    /// Exported image size: selection points for 1x, pixels for Retina.
    public static func outputSize(_ s: CGRect, scale: CGFloat, retina: Bool) -> CGSize {
        pixelRect(s, scale: retina ? scale : 1).size
    }

    /// Size label text "W × H" of the size that will be exported (UI §6).
    public static func sizeLabel(_ s: CGRect, scale: CGFloat, retina: Bool) -> String {
        let z = outputSize(s, scale: scale, retina: retina)
        return "\(Int(z.width)) × \(Int(z.height))"
    }

    /// Maps overlay points to the export bitmap context (origin bottom-left, size `outputSize`) for drawing annotations.
    public static func exportTransform(_ s: CGRect, scale: CGFloat, retina: Bool) -> CGAffineTransform {
        let k = retina ? scale : 1
        return CGAffineTransform(a: k, b: 0, c: 0, d: -k, tx: -s.minX * k, ty: outputSize(s, scale: scale, retina: retina).height + s.minY * k)
    }

    /// Top-left origins of the size label and (when shown) the toolbar, per the UI §6 fallback rules:
    /// toolbar below → above (label moves inside) → inside bottom-right; label above, or inside if < 24 pt room.
    public static func chromeLayout(selection s: CGRect, label: CGSize, toolbar: CGSize?, in b: CGRect) -> (label: CGPoint, toolbar: CGPoint?) {
        var labelInside = s.minY - b.minY < 24
        var bar: CGPoint?
        if let t = toolbar {
            func x(_ right: CGFloat) -> CGFloat { min(max(right - t.width, b.minX + 8), b.maxX - 8 - t.width) }
            if s.maxY + 8 + t.height <= b.maxY {
                bar = CGPoint(x: x(s.maxX), y: s.maxY + 8)
            } else if s.minY - 8 - t.height >= b.minY {
                bar = CGPoint(x: x(s.maxX), y: s.minY - 8 - t.height)
                labelInside = true
            } else {
                bar = CGPoint(x: x(s.maxX - 8), y: s.maxY - 8 - t.height)
            }
        }
        let lx = min(max(labelInside ? s.minX + 6 : s.minX, b.minX), b.maxX - label.width)
        return (CGPoint(x: lx, y: labelInside ? s.minY + 6 : s.minY - 6 - label.height), bar)
    }

    static func snap(_ p: CGPoint, _ b: CGRect) -> CGPoint {
        CGPoint(x: min(max(p.x, b.minX), b.maxX).rounded(), y: min(max(p.y, b.minY), b.maxY).rounded())
    }
}
