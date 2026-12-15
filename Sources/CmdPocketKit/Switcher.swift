import CoreGraphics

/// AltTab HUD grid (UI §5): fixed-size cards, largest width tier that fits, rows scroll only in the 120 pt tier.
/// Coordinates are top-left origin, in points, relative to the panel.
public struct SwitcherGrid: Equatable, Sendable {
    public static let tiers: [CGFloat] = [200, 160, 120]
    public static let padding: CGFloat = 16, gap: CGFloat = 12, inset: CGFloat = 6, titleRow: CGFloat = 20, maxCols = 8
    public static let emptySize = CGSize(width: 240, height: 72)

    public let card: CGSize
    public let cols: Int, rows: Int, visibleRows: Int
    public let size: CGSize

    /// Thumbnail area (16:10) inside a card.
    public var well: CGRect {
        let w = card.width - 2 * Self.inset
        return CGRect(x: Self.inset, y: Self.inset, width: w, height: (w * 10 / 16).rounded())
    }

    /// Title row (16 pt icon + text) under the well.
    public var titleFrame: CGRect { CGRect(x: Self.inset, y: well.maxY + 4, width: well.width, height: Self.titleRow) }

    public static func cardSize(_ width: CGFloat) -> CGSize {
        let w = width - 2 * inset
        return CGSize(width: width, height: inset + (w * 10 / 16).rounded() + 4 + titleRow + 4)
    }

    /// `count` cards in at most `max` (80 % × 70 % of the visible frame).
    public init(count: Int, max: CGSize) {
        let p = Self.padding, g = Self.gap
        func fit(_ w: CGFloat) -> (cols: Int, rows: Int, h: CGFloat) {
            let cols = Swift.max(1, Swift.min(count, Self.maxCols, Int((max.width - 2 * p + g) / (w + g))))
            let rows = (count + cols - 1) / cols
            return (cols, rows, 2 * p + CGFloat(rows) * Self.cardSize(w).height + CGFloat(rows - 1) * g)
        }
        let w = Self.tiers.first { fit($0).h <= max.height } ?? Self.tiers.last!
        let f = fit(w)
        card = Self.cardSize(w)
        cols = f.cols
        rows = f.rows
        visibleRows = Swift.max(1, Swift.min(f.rows, Int((max.height - 2 * p + g) / (card.height + g))))
        size = count == 0 ? Self.emptySize
            : CGSize(width: 2 * p + CGFloat(cols) * card.width + CGFloat(cols - 1) * g,
                     height: 2 * p + CGFloat(visibleRows) * card.height + CGFloat(visibleRows - 1) * g)
    }

    /// Card `i` with the first visible row `scroll`.
    public func frame(_ i: Int, scroll: Int = 0) -> CGRect {
        let r = i / cols - scroll, c = i % cols
        return CGRect(x: Self.padding + CGFloat(c) * (card.width + Self.gap),
                      y: Self.padding + CGFloat(r) * (card.height + Self.gap), width: card.width, height: card.height)
    }

    /// First visible row after moving the selection to `sel` (no scroll unless the row left the view).
    public func scroll(keeping sel: Int, from current: Int) -> Int {
        let r = sel / cols
        if r < current { return r }
        if r >= current + visibleRows { return r - visibleRows + 1 }
        return current
    }

    /// Index under a point, nil between cards or past the last card.
    public func index(at p: CGPoint, scroll: Int, count: Int) -> Int? {
        let c = Int((p.x - Self.padding) / (card.width + Self.gap)), r = Int((p.y - Self.padding) / (card.height + Self.gap))
        guard p.x >= Self.padding, p.y >= Self.padding, c < cols, r < visibleRows else { return nil }
        let i = (r + scroll) * cols + c
        return i < count && frame(i, scroll: scroll).contains(p) ? i : nil
    }

    /// Largest rect of `size`'s aspect centred in `r`.
    public static func aspectFit(_ size: CGSize, in r: CGRect) -> CGRect {
        guard size.width > 0, size.height > 0 else { return r }
        let s = Swift.min(r.width / size.width, r.height / size.height)
        let w = (size.width * s).rounded(), h = (size.height * s).rounded()
        return CGRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h)
    }
}

/// "Only windows on the current display" (SPEC §5 option). Rects are CG/AX coordinates (top-left origin),
/// `screens` = full display frames in the same coordinates.
public enum SwitcherDisplay {
    /// The display under the mouse; if the mouse is on no screen, the one holding the frontmost window's centre,
    /// else the display nearest the mouse.
    public static func current(front: CGRect?, mouse: CGPoint, screens: [CGRect]) -> Int {
        if let i = screens.firstIndex(where: { $0.contains(mouse) }) { return i }
        return Geometry.displayIndex(of: front ?? CGRect(origin: mouse, size: .zero), in: screens)
    }

    /// Whether a window belongs to `display`: its centre is there (nearest display if its centre is off every screen).
    /// Minimised / off-screen windows are judged by their last known frame the same way.
    public static func isOn(_ frame: CGRect, display: Int, screens: [CGRect]) -> Bool {
        Geometry.displayIndex(of: frame, in: screens) == display
    }
}

/// Swipe order (SPEC §5): each window keeps the place it was first seen at, whichever window gets focus, so a
/// swipe always walks the same row. New windows go to the end; windows no longer listed simply don't show.
public struct StableOrder {
    private var rank: [UInt32: Int] = [:]
    private var next = 0
    public init() {}

    /// Indices into `ids` in stable order. Ids never seen before are ranked after all known ones, in the given order.
    public mutating func order(_ ids: [UInt32]) -> [Int] {
        for id in ids where rank[id] == nil { rank[id] = next; next += 1 }
        // ponytail: forget closed windows only past 512 entries (keeps the ones listed now); window ids aren't reused soon.
        if rank.count > 512 { let keep = Set(ids); rank = rank.filter { keep.contains($0.key) } }
        return ids.indices.sorted { rank[ids[$0]]! < rank[ids[$1]]! }
    }
}

/// Browsers keep toolbar flyouts / hover cards as on-screen layer-0 windows with no title, which AX doesn't list.
/// One counts as a popup when it lies inside a titled window of the same app. Without Screen Recording every
/// title is empty, so nothing is dropped.
// ponytail: plain containment; a popup that pokes past its parent's edge still shows. Check AX if that turns up.
public enum SwitcherPopup {
    /// For each window, whether to keep it.
    public static func keep(_ w: [(pid: Int32, titled: Bool, frame: CGRect)]) -> [Bool] {
        w.map { c in c.titled || !w.contains { $0.titled && $0.pid == c.pid && $0.frame.contains(c.frame) } }
    }
}

public enum SwitcherStep {
    /// Next selection: ⌘Tab wraps around (MRU quick toggle); a swipe stops at the first / last item.
    public static func next(_ sel: Int, count: Int, forward: Bool, wrap: Bool) -> Int {
        guard count > 0 else { return 0 }
        let n = sel + (forward ? 1 : -1)
        return wrap ? (n + count) % count : min(max(n, 0), count - 1)
    }
}

/// ⌘Tab order (SPEC §5): most recently focused window first. Front-to-back z-order alone is wrong: activating an
/// app raises all of its windows, so its other window lands above the window you came from. `seen[id]` = tick of
/// when the window was last its app's front window (bigger = later). Within one app z-order already is recency
/// order, so a window counts as at least as recent as any window of its app below it.
public enum SwitcherMRU {
    /// Indices into `w` (front-to-back z-order), most recent first; ties keep z-order.
    public static func order(_ w: [(id: UInt32, pid: Int32)], seen: [UInt32: Int]) -> [Int] {
        var eff = [Int](repeating: 0, count: w.count), below: [Int32: Int] = [:]
        for i in w.indices.reversed() {
            eff[i] = max(seen[w[i].id] ?? 0, below[w[i].pid] ?? 0)
            below[w[i].pid] = eff[i]
        }
        return w.indices.sorted { eff[$0] != eff[$1] ? eff[$0] > eff[$1] : $0 < $1 }
    }
}
