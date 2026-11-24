import AppKit
import CmdPocketKit
import ScreenCaptureKit

/// AltTab HUD (UI §5): one non-activating panel, created on first use and kept (empty while closed). Cards are
/// plain CALayers laid out once per show; thumbnails only swap layer contents later (no relayout, no shift).
/// Main thread only.
final class HUD {
    var onClick: ((Int) -> Void)?
    var isVisible: Bool { panel?.isVisible ?? false }

    private struct Card { let root: CALayer, well: CALayer, icon: CALayer, thumb: CALayer }

    private var panel: NSPanel?
    private let fx = NSVisualEffectView()
    private let grid = GridView()
    private let selection = CALayer()
    private var items: [WindowItem] = []
    private var cards: [Card] = []
    private var layout = SwitcherGrid(count: 0, max: .zero)
    private var maxSize = CGSize.zero, visible = CGRect.zero
    private var sel = 0, scroll = 0, scale: CGFloat = 2
    private var empty: CATextLayer?

    // Thumbnails: dropped on close via `generation`.
    private var generation = 0
    private var thumbs: [CGWindowID: CGImage] = [:]
    private var scWindows: [CGWindowID: SCWindow]?
    private var requested: Set<CGWindowID> = []
    private var inFlight = 0
    private var shownAt: UInt64 = 0
    private var thumbsLogged = false

    /// Orders the panel in with `items` on `screen` (default: the mouse's) and logs `first_frame_ms` from the
    /// triggering event (`t0`, CLOCK_UPTIME_RAW ns).
    func show(_ items: [WindowItem], selection: Int, t0: UInt64, on screen: NSScreen? = nil) {
        let p = panel ?? makePanel()
        generation += 1
        let mouse = NSEvent.mouseLocation
        let screen = screen ?? NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        scale = screen?.backingScaleFactor ?? 2
        visible = screen?.visibleFrame ?? .zero
        maxSize = CGSize(width: visible.width * 0.8, height: visible.height * 0.7)
        sel = selection
        scroll = 0
        thumbsLogged = false
        rebuild(items)
        p.orderFrontRegardless()
        p.display()
        CATransaction.flush()
        shownAt = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        Log.write("hud first_frame_ms=\(String(format: "%.2f", Double(shownAt &- t0) / 1e6)) n=\(items.count)")
        let g = generation
        DispatchQueue.main.async { [self] in loadThumbnails(g) }   // after the first frame went out
    }

    /// Re-lays out after items were appended (off-screen windows); captured thumbnails are kept.
    func update(_ items: [WindowItem]) {
        guard isVisible else { return }
        rebuild(items)
        pump()
    }

    func select(_ i: Int) {
        guard i < cards.count else { return }
        sel = i
        let s = layout.scroll(keeping: i, from: scroll)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if s != scroll {
            scroll = s
            placeCards()
        }
        selection.frame = layout.frame(i, scroll: scroll)
        CATransaction.commit()
    }

    /// Orders out and releases every image and card; the panel itself is kept, empty.
    func close() {
        generation += 1
        panel?.orderOut(nil)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cards.forEach { $0.root.removeFromSuperlayer() }
        empty?.removeFromSuperlayer()
        CATransaction.commit()
        cards = []
        empty = nil
        items = []
        thumbs = [:]
        scWindows = nil
        requested = []
        inFlight = 0
        grid.setAccessibilityChildren(nil)
    }

    // MARK: layout

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.level = .popUpMenu
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.animationBehavior = .none
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .transient, .fullScreenAuxiliary, .ignoresCycle]
        fx.material = .hudWindow
        fx.state = .active
        fx.blendingMode = .behindWindow
        fx.wantsLayer = true
        fx.layer?.cornerRadius = 16
        fx.layer?.masksToBounds = true
        grid.layer = CALayer()
        grid.wantsLayer = true   // after setting the layer: layer-hosting, so AppKit never redraws the cards
        grid.layer!.masksToBounds = true
        grid.layer!.isGeometryFlipped = true   // top-left origin, like SwitcherGrid
        grid.autoresizingMask = [.width, .height]
        grid.onClick = { [weak self] p in
            guard let self, let i = self.layout.index(at: p, scroll: self.scroll, count: self.cards.count) else { return }
            self.onClick?(i)
        }
        grid.setAccessibilityRole(.list)
        selection.cornerRadius = 10
        selection.borderWidth = 2.5
        grid.layer!.addSublayer(selection)
        fx.addSubview(grid)
        p.contentView = fx
        panel = p
        return p
    }

    /// Layout for `items`, panel resized + centred, all cards rebuilt (thumbnails reapplied from `thumbs`).
    private func rebuild(_ items: [WindowItem]) {
        self.items = items
        layout = SwitcherGrid(count: items.count, max: maxSize)
        let size = layout.size
        panel?.setFrame(NSRect(x: (visible.midX - size.width / 2).rounded(), y: (visible.midY - size.height / 2).rounded(),
                               width: size.width, height: size.height), display: false)
        grid.frame = NSRect(origin: .zero, size: size)
        let c = Colors(fx.effectiveAppearance)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cards.forEach { $0.root.removeFromSuperlayer() }
        empty?.removeFromSuperlayer()
        empty = nil
        cards = items.map { makeCard($0, c) }
        cards.forEach { grid.layer!.addSublayer($0.root) }
        selection.isHidden = items.isEmpty
        selection.backgroundColor = c.accent.copy(alpha: 0.2)
        selection.borderColor = c.accent
        if items.isEmpty {
            let t = text(L("Không có cửa sổ nào", "No windows"), size: 13, color: c.secondary)
            t.alignmentMode = .center
            t.frame = CGRect(x: 0, y: (size.height - 17) / 2, width: size.width, height: 17)
            grid.layer!.addSublayer(t)
            empty = t
        }
        sel = min(sel, max(0, items.count - 1))
        scroll = layout.scroll(keeping: sel, from: min(scroll, max(0, layout.rows - layout.visibleRows)))
        placeCards()
        selection.frame = layout.frame(sel, scroll: scroll)
        CATransaction.commit()
        panel?.invalidateShadow()
    }

    private func placeCards() {
        for (i, card) in cards.enumerated() {
            let row = i / layout.cols - scroll
            card.root.isHidden = row < 0 || row >= layout.visibleRows
            card.root.frame = layout.frame(i, scroll: scroll)
        }
    }

    private func makeCard(_ it: WindowItem, _ c: Colors) -> Card {
        let root = CALayer()
        root.frame = CGRect(origin: .zero, size: layout.card)
        let wf = layout.well
        let well = CALayer()
        well.frame = wf
        well.cornerRadius = 6
        let iconSide: CGFloat = layout.card.width <= 120 ? 32 : 48
        let icon = CALayer()
        icon.contents = it.icon
        icon.frame = CGRect(x: (wf.width - iconSide) / 2, y: (wf.height - iconSide) / 2, width: iconSide, height: iconSide)
        let thumb = CALayer()
        thumb.frame = SwitcherGrid.aspectFit(it.bounds.size, in: CGRect(origin: .zero, size: wf.size))
        thumb.cornerRadius = 6
        thumb.masksToBounds = true
        thumb.contentsGravity = .resizeAspect
        if let img = thumbs[it.id] {
            thumb.contents = img
            icon.isHidden = true
        } else {
            well.backgroundColor = c.well
            thumb.isHidden = true
        }
        well.addSublayer(icon)
        well.addSublayer(thumb)
        if it.minimized, let badge = c.badge {
            let b = CALayer()
            b.contents = badge
            b.frame = CGRect(x: wf.width - 18, y: 4, width: 14, height: 14)
            well.addSublayer(b)
        }
        let tf = layout.titleFrame
        let small = CALayer()
        small.contents = it.icon
        small.frame = CGRect(x: tf.minX, y: tf.minY + 2, width: 16, height: 16)
        let title = text(it.title, size: 12, color: it.minimized ? c.secondary : c.label)
        title.frame = CGRect(x: tf.minX + 20, y: tf.minY + 2, width: tf.width - 20, height: 16)
        [well, small, title].forEach(root.addSublayer)
        return Card(root: root, well: well, icon: icon, thumb: thumb)
    }

    private func text(_ s: String, size: CGFloat, color: CGColor) -> CATextLayer {
        let t = CATextLayer()
        t.string = s
        t.font = NSFont.systemFont(ofSize: size)
        t.fontSize = size
        t.foregroundColor = color
        t.truncationMode = .end
        t.contentsScale = scale
        return t
    }

    /// System colours resolved for the panel's appearance (CALayers take static CGColors).
    private struct Colors {
        var label, secondary, well, accent: CGColor
        var badge: CGImage?
        init(_ a: NSAppearance) {
            (label, secondary, well, accent, badge) = (CGColor.black, CGColor.black, CGColor.black, CGColor.black, nil)
            a.performAsCurrentDrawingAppearance {
                label = NSColor.labelColor.cgColor
                secondary = NSColor.secondaryLabelColor.cgColor
                well = NSColor.quaternaryLabelColor.cgColor
                accent = NSColor.controlAccentColor.cgColor
                let cfg = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
                    .applying(.init(hierarchicalColor: .secondaryLabelColor))
                var r = NSRect(x: 0, y: 0, width: 28, height: 28)
                badge = NSImage(systemSymbolName: "minus.circle.fill", accessibilityDescription: nil)?
                    .withSymbolConfiguration(cfg)?.cgImage(forProposedRect: &r, context: nil, hints: nil)
            }
        }
    }

    // MARK: thumbnails (ScreenCaptureKit, only with Screen Recording; silently skipped otherwise)

    private func loadThumbnails(_ g: Int) {
        guard g == generation, isVisible else { return }
        setAccessibility()
        guard CGPreflightScreenCaptureAccess(), items.contains(where: { !$0.minimized }) else { return }
        SCShareableContent.getExcludingDesktopWindows(true, onScreenWindowsOnly: false) { content, _ in
            let wins = Dictionary((content?.windows ?? []).map { ($0.windowID, $0) }, uniquingKeysWith: { a, _ in a })
            DispatchQueue.main.async { [self] in
                guard g == generation else { return }
                scWindows = wins
                pump()
            }
        }
    }

    /// Keeps up to 4 captures in flight, visible cards first, each at its card's pixel size.
    private func pump() {
        guard let sc = scWindows else { return }
        let firstVisible = scroll * layout.cols, lastVisible = min(items.count, (scroll + layout.visibleRows) * layout.cols)
        let order = Array(firstVisible..<lastVisible) + Array(0..<firstVisible) + Array(lastVisible..<items.count)
        for i in order where inFlight < 4 {
            let it = items[i]
            guard !it.minimized, thumbs[it.id] == nil, !requested.contains(it.id), let w = sc[it.id] else { continue }
            requested.insert(it.id)
            inFlight += 1
            let px = SwitcherGrid.aspectFit(it.bounds.size, in: CGRect(origin: .zero, size: layout.well.size)).size
            let cfg = SCStreamConfiguration()
            cfg.width = Int(px.width * scale)
            cfg.height = Int(px.height * scale)
            cfg.showsCursor = false
            cfg.ignoreShadowsSingleWindow = true
            let g = generation, id = it.id
            SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: w), configuration: cfg) { img, _ in
                DispatchQueue.main.async { [self] in
                    guard g == generation else { return }
                    inFlight -= 1
                    if let img { setThumb(img, id) }
                    pump()
                    if inFlight == 0 && !thumbsLogged {
                        thumbsLogged = true
                        Log.write("hud thumbs_ms=\(String(format: "%.1f", Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) &- shownAt) / 1e6)) n=\(thumbs.count)")
                    }
                }
            }
        }
    }

    private func setThumb(_ img: CGImage, _ id: CGWindowID) {
        thumbs[id] = img
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        let c = cards[i]
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        c.thumb.contents = img
        c.thumb.isHidden = false
        c.icon.isHidden = true
        c.well.backgroundColor = nil
        CATransaction.commit()
    }

    /// UI §5: list role, one element per card labelled "{app}, {title}" (+ minimised). Built after the first frame.
    private func setAccessibility() {
        guard let p = panel else { return }
        let els = items.enumerated().map { i, it -> NSAccessibilityElement in
            var f = layout.frame(i, scroll: scroll)
            f.origin.y = layout.size.height - f.maxY   // flipped grid → window coordinates
            let label = "\(it.app), \(it.title)" + (it.minimized ? ", " + L("Đã thu nhỏ", "Minimized") : "")
            return NSAccessibilityElement.element(withRole: .button, frame: p.convertToScreen(f), label: label, parent: grid) as! NSAccessibilityElement
        }
        grid.setAccessibilityChildren(els)
    }
}

/// Layer-hosting view with top-left origin; a click reports the point.
private final class GridView: NSView {
    var onClick: ((CGPoint) -> Void)?
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onClick?(convert(event.locationInWindow, from: nil)) }
}
