import AppKit
import CmdPocketKit

/// One annotation, in overlay points (top-left origin, y down). A value: Export draws a copy off main.
struct Mark: @unchecked Sendable {
    enum Kind {
        case pen([CGPoint]), arrow(CGPoint, CGPoint), rect(CGRect), text(NSAttributedString, CGPoint)
        case pixelate(CGRect, CGImage?)   // image: the region downscaled to one pixel per block (set on mouse-up)
    }
    var kind: Kind
    var color: CGColor
    var width: CGFloat

    /// Vector shape for pen/arrow/rect (the arrow head is filled).
    var shape: (path: CGPath, filled: Bool)? {
        let p = CGMutablePath()
        switch kind {
        case .pen(let pts):
            p.addLines(between: pts)
            return (p, false)
        case .rect(let r):
            p.addRect(r)
            return (p, false)
        case .arrow(let a, let b):
            let d = max(hypot(b.x - a.x, b.y - a.y), 0.001), ux = (b.x - a.x) / d, uy = (b.y - a.y) / d
            let head = min(d, max(10, width * 3)), half = head * 0.55
            let base = CGPoint(x: b.x - ux * head, y: b.y - uy * head)
            p.move(to: a)
            p.addLine(to: base)
            p.move(to: b)
            p.addLine(to: CGPoint(x: base.x - uy * half, y: base.y + ux * half))
            p.addLine(to: CGPoint(x: base.x + uy * half, y: base.y - ux * half))
            p.closeSubpath()
            return (p, true)
        default:
            return nil
        }
    }

    /// Draws into `ctx`, whose CTM maps overlay points; for text a flipped NSGraphicsContext on `ctx` must be current.
    func draw(in ctx: CGContext) {
        switch kind {
        case .text(let s, let origin):
            s.draw(at: origin)
        case .pixelate(let r, let img):
            guard let img else { return }
            ctx.saveGState()
            ctx.interpolationQuality = .none   // nearest neighbour: hard block edges, same as the preview layer
            ctx.translateBy(x: 0, y: r.maxY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(img, in: CGRect(x: r.minX, y: 0, width: r.width, height: r.height))
            ctx.restoreGState()
        default:
            guard let (path, filled) = shape else { return }
            ctx.saveGState()
            ctx.addPath(path)
            ctx.setStrokeColor(color)
            ctx.setFillColor(color)
            ctx.setLineWidth(width)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.drawPath(using: filled ? .fillStroke : .stroke)
            ctx.restoreGState()
        }
    }

    /// One pixel per 10 pt block of `r` (pure CG, no Core Image). Preview and export both scale this image
    /// up with nearest-neighbour into `r`, so they match. ponytail: 10 pt blocks at any output size.
    static func pixelate(_ image: CGImage, _ r: CGRect, scale: CGFloat) -> CGImage? {
        guard let crop = image.cropping(to: Capture.pixelRect(r, scale: scale)) else { return nil }
        let w = max(1, Int((r.width / 10).rounded(.up))), h = max(1, Int((r.height / 10).rounded(.up)))
        guard let ctx = bitmap(w, h, image.colorSpace) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    /// The screen image's own pixel format (BGRA premultiplied), so drawing it needs no conversion.
    static func bitmap(_ w: Int, _ h: Int, _ cs: CGColorSpace?) -> CGContext? {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                  space: cs ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    }
}

private enum Tool: CaseIterable {
    case pen, arrow, rect, text, pixelate

    var symbol: String {
        switch self {
        case .pen: return "pencil.tip"
        case .arrow: return "arrow.up.right"
        case .rect: return "rectangle"
        case .text: return "textformat"
        case .pixelate: return "checkerboard.rectangle"
        }
    }
    var name: String {
        switch self {
        case .pen: return L("Bút vẽ", "Pen")
        case .arrow: return L("Mũi tên", "Arrow")
        case .rect: return L("Khung chữ nhật", "Rectangle")
        case .text: return L("Chữ", "Text")
        case .pixelate: return L("Làm mờ", "Pixelate")
        }
    }
    var key: String { ["P", "A", "R", "T", "B"][Tool.allCases.firstIndex(of: self)!] }
    /// ANSI key codes of P A R T B (layout-independent, like the rest of the app's key handling).
    static let keyCodes: [UInt16: Tool] = [0x23: .pen, 0x00: .arrow, 0x0F: .rect, 0x11: .text, 0x0B: .pixelate]
}

/// UI §6 palette (fixed sRGB, baked into images) and widths.
private let palette: [(CGColor, String)] = [
    (CGColor(srgbRed: 1, green: 0x3B / 255, blue: 0x30 / 255, alpha: 1), L("Đỏ", "Red")),
    (CGColor(srgbRed: 1, green: 0xCC / 255, blue: 0, alpha: 1), L("Vàng", "Yellow")),
    (CGColor(srgbRed: 0x34 / 255, green: 0xC7 / 255, blue: 0x59 / 255, alpha: 1), L("Xanh lá", "Green")),
    (CGColor(srgbRed: 0, green: 0x7A / 255, blue: 1, alpha: 1), L("Xanh dương", "Blue")),
    (CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1), L("Đen", "Black")),
    (CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1), L("Trắng", "White")),
]
private let strokeWidths: [CGFloat] = [2, 4, 8]
private let textSizes: [CGFloat] = [14, 20, 28]
private let widthNames = [L("Nét mảnh", "Thin"), L("Nét vừa", "Medium"), L("Nét đậm", "Thick")]

/// Screenshot overlay (UI §6, ARCHITECTURE §7 M4): a key, non-activating panel over one screen showing the
/// frozen capture. This view is the panel's content view and owns everything; `close()` releases it all.
/// Flipped (top-left origin) like the Kit `Capture` math and the CGImage. Main thread only.
final class Overlay: NSView, NSTextViewDelegate {
    let screen: NSScreen
    private weak var module: ScreenshotModule?
    private var panel: NSPanel?
    private var image: CGImage?
    private let scale: CGFloat
    private let retina = Settings.d.bool(forKey: "screenshot.retina")

    // Layers (inside a layer-hosting canvas below the toolbar / text subviews).
    private let canvas = Canvas()
    private let base = CALayer(), marksLayer = CALayer(), dim = CAShapeLayer(), border = CALayer()
    private let handles: [Handle: CALayer] = Dictionary(uniqueKeysWithValues: Handle.allCases.map { ($0, CALayer()) })
    private let label = Capsule()
    private var hint: Capsule?

    // State
    private enum Drag {
        case none, create(CGPoint), resize(Handle, CGRect), move(CGPoint, CGRect), mark
        var isNone: Bool { if case .none = self { return true } else { return false } }
    }
    private var sel: CGRect?
    private var selBeforeDrag: CGRect?
    private var drag = Drag.none
    private var mouse = CGPoint.zero
    private var space: (anchor: CGPoint, start: CGRect, create: CGPoint?)?
    private var tool: Tool?
    private var colorIndex = 0, widthIndex = 1
    private var marks: [Mark] = []
    private var markLayers: [CALayer] = []
    private var textBox: NSTextView?
    private var toolbar: NSView?
    private var toolButtons: [Tool: Button] = [:]
    private var colorButtons: [Button] = [], widthButtons: [Button] = []

    var isKey: Bool { panel?.isKeyWindow ?? false }

    init(image: CGImage, screen: NSScreen, module: ScreenshotModule) {
        self.image = image
        self.screen = screen
        self.module = module
        scale = CGFloat(image.width) / screen.frame.width
        super.init(frame: NSRect(origin: .zero, size: screen.frame.size))
    }

    required init?(coder: NSCoder) { fatalError() }

    #if DEBUG
    deinit { Log.write("shot overlay_deinit") }
    #endif

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func show() {
        let p = Panel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .screenSaver
        p.isOpaque = true
        p.backgroundColor = .black
        p.hasShadow = false
        p.animationBehavior = .none
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.acceptsMouseMovedEvents = true
        p.appearance = NSAppearance(named: .darkAqua)
        p.setFrame(screen.frame, display: false)

        wantsLayer = true
        canvas.frame = bounds
        canvas.layer = CALayer()
        canvas.wantsLayer = true   // after setting the layer: layer-hosting, AppKit never redraws it
        let root = canvas.layer!
        root.isGeometryFlipped = true
        base.frame = bounds
        base.contents = image   // uploaded once; never redrawn
        marksLayer.frame = bounds
        dim.frame = bounds
        dim.fillRule = .evenOdd
        dim.fillColor = CGColor(gray: 0, alpha: 0.45)
        dim.path = CGPath(rect: bounds, transform: nil)
        border.borderWidth = 1
        border.borderColor = CGColor(gray: 1, alpha: 0.9)
        border.isHidden = true
        [base, marksLayer, dim, border].forEach(root.addSublayer)
        for h in handles.values {
            h.bounds = CGRect(x: 0, y: 0, width: 7, height: 7)
            h.backgroundColor = .white
            h.borderWidth = 1
            h.borderColor = CGColor(gray: 0, alpha: 0.4)
            h.isHidden = true
            root.addSublayer(h)
        }
        label.isHidden = true
        root.addSublayer(label)
        showHintIfNeeded(root)
        addSubview(canvas)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect], owner: self))

        p.contentView = self
        panel = p
        EventTap.shared.suspendFinder(true)   // Finder may stay frontmost under us: our ⌘X/⌘V must not go to it
        p.makeKeyAndOrderFront(nil)   // key without activating the app (non-activating panel)
        p.makeFirstResponder(self)
        p.display()
        CATransaction.flush()
        mouse = convert(p.mouseLocationOutsideOfEventStream, from: nil)
        // A cursor set right away is overridden while the panel comes up (measured: still the arrow); one shot 50 ms later sticks.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.updateCursor() }
    }

    /// Orders out and drops every image, layer and view. The panel goes with the last reference.
    func close() {
        guard let p = panel else { return }
        panel = nil
        EventTap.shared.suspendFinder(false)
        p.orderOut(nil)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        base.contents = nil
        markLayers.forEach { $0.contents = nil; $0.removeFromSuperlayer() }
        canvas.layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
        CATransaction.commit()
        textBox?.removeFromSuperview()
        textBox = nil
        toolbar?.removeFromSuperview()
        toolbar = nil
        toolButtons = [:]
        colorButtons = []
        widthButtons = []
        marks = []
        markLayers = []
        image = nil
        p.contentView = nil
        module?.overlayClosed(self)
        NSCursor.arrow.set()
    }

    // MARK: finish (⌘C / Copy / double-click, ⌘S / Save)

    private func finish(save: Bool, t0: TimeInterval) {
        commitText()
        guard let s = sel, s.width >= 1, s.height >= 1, let img = image else { return }
        let job = Export.Job(image: img, selection: s, scale: scale, retina: retina, marks: marks, save: save,
                             t0: UInt64(t0 * 1e9))
        close()   // the overlay disappears at once; render + encode run off main
        Export.run(job)
    }

    // MARK: selection + chrome

    private func update(_ s: CGRect?) {
        sel = s
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let path = CGMutablePath()
        path.addRect(bounds)
        if let s { path.addRect(s) }
        dim.path = path
        border.isHidden = s == nil
        label.isHidden = s == nil
        if let s {
            border.frame = s
            let pts: [Handle: CGPoint] = [
                .topLeft: CGPoint(x: s.minX, y: s.minY), .top: CGPoint(x: s.midX, y: s.minY), .topRight: CGPoint(x: s.maxX, y: s.minY),
                .left: CGPoint(x: s.minX, y: s.midY), .right: CGPoint(x: s.maxX, y: s.midY),
                .bottomLeft: CGPoint(x: s.minX, y: s.maxY), .bottom: CGPoint(x: s.midX, y: s.maxY), .bottomRight: CGPoint(x: s.maxX, y: s.maxY),
            ]
            for (h, layer) in handles {
                layer.position = pts[h]!
                layer.isHidden = tool != nil
            }
            label.set(Capture.sizeLabel(s, scale: scale, retina: retina), scale: scale)
        } else {
            handles.values.forEach { $0.isHidden = true }
        }
        layoutChrome()
        CATransaction.commit()
    }

    private func layoutChrome() {
        guard let s = sel else { return }
        let bar = toolbar.flatMap { $0.isHidden ? nil : $0.frame.size }
        let l = Capture.chromeLayout(selection: s, label: label.bounds.size, toolbar: bar, in: bounds)
        label.frame.origin = l.label
        if let o = l.toolbar { toolbar?.setFrameOrigin(o) }
    }

    private func showToolbar() {
        guard sel != nil else { return }
        let bar = toolbar ?? makeToolbar()
        bar.isHidden = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layoutChrome()
        CATransaction.commit()
    }

    private func hideToolbar() { toolbar?.isHidden = true }

    private func showHintIfNeeded(_ root: CALayer) {
        let n = Settings.d.integer(forKey: "screenshot.hints")
        guard n < 3 else { return }
        Settings.d.set(n + 1, forKey: "screenshot.hints")
        var text = L("Kéo để chọn vùng · Giữ Space để dời · ⌘C chép · ⌘S lưu · Esc huỷ",
                     "Drag to select · Hold Space to move · ⌘C copy · ⌘S save · Esc cancel")
        if NSScreen.screens.count > 1 { text += " " + L("· Tab: màn hình kế", "· Tab: next display") }
        let h = Capsule()
        h.set(text, scale: scale)
        h.frame.origin = CGPoint(x: ((bounds.width - h.bounds.width) / 2).rounded(), y: 24)
        root.addSublayer(h)
        hint = h
    }

    // MARK: mouse

    override func cursorUpdate(with e: NSEvent) { updateCursor() }

    override func mouseMoved(with e: NSEvent) {
        mouse = point(e)
        if space != nil { return spaceMove() }
        updateCursor()
    }

    override func mouseDown(with e: NSEvent) {
        let p = point(e)
        mouse = p
        hint?.removeFromSuperlayer()
        hint = nil
        if textBox != nil { return commitText() }   // click outside the text commits it
        if e.clickCount == 2, let s = sel, s.contains(p) { return finish(save: false, t0: e.timestamp) }
        selBeforeDrag = sel
        if let s = sel, let t = tool, s.contains(p) {
            return t == .text ? beginText(at: p) : beginMark(t, at: p)
        }
        if let s = sel, tool == nil, let h = Capture.handle(at: p, of: s) {
            drag = .resize(h, s)
        } else if let s = sel, tool == nil, s.contains(p) {
            drag = .move(p, s)
        } else if marks.isEmpty {
            drag = .create(p)
            update(Capture.rect(from: p, to: p, in: bounds))
        } else {
            return
        }
        hideToolbar()
    }

    override func mouseDragged(with e: NSEvent) {
        let p = point(e)
        mouse = p
        if space != nil { return spaceMove() }
        switch drag {
        case .create(let a): update(Capture.rect(from: a, to: p, in: bounds))
        case .resize(let h, let s0): update(Capture.resize(s0, handle: h, to: p, in: bounds))
        case .move(let a, let s0): update(Capture.move(s0, dx: p.x - a.x, dy: p.y - a.y, in: bounds))
        case .mark: extendMark(to: p)
        case .none: break
        }
    }

    override func mouseUp(with e: NSEvent) {
        mouseDragged(with: e)   // the up location counts (intermediate drags may be coalesced away)
        switch drag {
        case .mark: endMark()
        case .create:
            if let s = sel, s.width < 2 || s.height < 2 { update(selBeforeDrag) }   // a click is not a selection
            showToolbar()
        case .resize, .move: showToolbar()
        case .none: break
        }
        drag = .none
        updateCursor()
    }

    private func point(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }

    private func updateCursor() {
        guard space == nil else { return NSCursor.openHand.set() }
        guard let s = sel else { return NSCursor.crosshair.set() }
        if tool == nil, let h = Capture.handle(at: mouse, of: s) { return Self.cursor(h).set() }
        (s.contains(mouse) && tool == nil ? NSCursor.arrow : NSCursor.crosshair).set()
    }

    private static func cursor(_ h: Handle) -> NSCursor {
        switch h {
        case .left, .right: return .resizeLeftRight
        case .top, .bottom: return .resizeUpDown
        default:
            guard #available(macOS 15, *) else { return .crosshair }
            let pos: NSCursor.FrameResizePosition = h == .topLeft ? .topLeft : h == .topRight ? .topRight : h == .bottomLeft ? .bottomLeft : .bottomRight
            return .frameResize(position: pos, directions: .all)
        }
    }

    // MARK: keys

    override func keyDown(with e: NSEvent) {
        guard e.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return }
        switch e.keyCode {
        case 0x35: close()                                    // Esc
        case 0x30: module?.nextDisplay()                      // Tab
        case 0x31:                                            // Space held: move the selection
            guard !e.isARepeat, let s = sel, space == nil else { return }
            if case .create(let a) = drag { space = (mouse, s, a) } else { space = (mouse, s, nil) }
            hideToolbar()
            NSCursor.openHand.set()
        case 0x12, 0x13, 0x14: setWidth(Int(e.keyCode) - 0x12)   // 1 2 3
        default:
            if let t = Tool.keyCodes[e.keyCode] { toggle(t) }
        }
    }

    override func keyUp(with e: NSEvent) {
        guard e.keyCode == 0x31, space != nil else { return }
        space = nil
        if drag.isNone { showToolbar() }
        updateCursor()
    }

    private func spaceMove() {
        guard let sp = space else { return }
        let s = Capture.move(sp.start, dx: mouse.x - sp.anchor.x, dy: mouse.y - sp.anchor.y, in: bounds)
        if let a = sp.create { drag = .create(CGPoint(x: a.x + s.minX - sp.start.minX, y: a.y + s.minY - sp.start.minY)) }
        update(s)
    }

    /// ⌘C / ⌘S / ⌘Z reach us here even while the text view is first responder (no main menu in an agent app).
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        guard e.modifierFlags.intersection([.command, .control, .option, .shift]) == .command else { return false }
        switch e.keyCode {
        case 0x08: finish(save: false, t0: e.timestamp)   // C
        case 0x01: finish(save: true, t0: e.timestamp)    // S
        case 0x06:                                        // Z
            if let tv = textBox { tv.undoManager?.undo() } else { undo() }
        default: return false
        }
        return true
    }

    // MARK: tools + annotations

    private func toggle(_ t: Tool) {
        commitText()
        tool = tool == t ? nil : t
        toolButtons.forEach { $0.value.selected = $0.key == tool }
        handles.values.forEach { $0.isHidden = sel == nil || tool != nil }
        updateCursor()
    }

    private func setColor(_ i: Int) {
        colorIndex = i
        for (j, b) in colorButtons.enumerated() { b.image = Self.swatch(palette[j].0, selected: j == i) }
        textBox?.textColor = NSColor(cgColor: palette[i].0)
    }

    private func setWidth(_ i: Int) {
        widthIndex = i
        widthButtons.enumerated().forEach { $0.element.selected = $0.offset == i }
        textBox?.font = Self.textFont(textSizes[i])
    }

    private var color: CGColor { palette[colorIndex].0 }

    private func clampToSelection(_ p: CGPoint) -> CGPoint {
        guard let s = sel else { return p }
        return CGPoint(x: min(max(p.x, s.minX), s.maxX), y: min(max(p.y, s.minY), s.maxY))
    }

    private func beginMark(_ t: Tool, at p: CGPoint) {
        let kind: Mark.Kind
        switch t {
        case .pen: kind = .pen([p])
        case .arrow: kind = .arrow(p, p)
        case .rect: kind = .rect(CGRect(origin: p, size: .zero))
        default: kind = .pixelate(CGRect(origin: p, size: .zero), nil)
        }
        let layer = CAShapeLayer()
        layer.frame = bounds
        layer.lineCap = .round
        layer.lineJoin = .round
        if t == .pixelate {
            layer.strokeColor = .white
            layer.fillColor = nil
            layer.lineWidth = 1
            layer.lineDashPattern = [4, 3]
            layer.magnificationFilter = .nearest
        } else {
            layer.strokeColor = color
            layer.lineWidth = strokeWidths[widthIndex]
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        marksLayer.addSublayer(layer)
        CATransaction.commit()
        marks.append(Mark(kind: kind, color: color, width: strokeWidths[widthIndex]))
        markLayers.append(layer)
        drag = .mark
        anchor = p
    }

    private var anchor = CGPoint.zero

    private func extendMark(to raw: CGPoint) {
        guard var m = marks.last, let layer = markLayers.last as? CAShapeLayer else { return }
        let p = clampToSelection(raw)
        switch m.kind {
        case .pen(let pts): m.kind = .pen(pts + [p])   // ponytail: O(n) path rebuild per move; fine for hand strokes
        case .arrow(let a, _): m.kind = .arrow(a, p)
        case .rect: m.kind = .rect(Capture.rect(from: anchor, to: p, in: bounds))
        case .pixelate: m.kind = .pixelate(Capture.rect(from: anchor, to: p, in: bounds), nil)
        case .text: return
        }
        marks[marks.count - 1] = m
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if case .pixelate(let r, _) = m.kind {
            layer.path = CGPath(rect: r, transform: nil)
        } else if let (path, filled) = m.shape {
            layer.path = path
            layer.fillColor = filled ? m.color : nil
        }
        CATransaction.commit()
    }

    private func endMark() {
        guard let m = marks.last, let layer = markLayers.last else { return }
        var keep = true
        switch m.kind {
        case .pen(let pts): keep = pts.count > 1
        case .arrow(let a, let b): keep = hypot(b.x - a.x, b.y - a.y) >= 4
        case .rect(let r): keep = r.width >= 2 && r.height >= 2
        case .pixelate(let r, _):
            keep = r.width >= 2 && r.height >= 2
            if keep, let img = image, let small = Mark.pixelate(img, r, scale: scale) {
                marks[marks.count - 1].kind = .pixelate(r, small)
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                let s = layer as! CAShapeLayer
                s.path = nil
                s.frame = r
                s.contents = small
                CATransaction.commit()
            }
        case .text: break
        }
        if !keep { removeLastMark() }
    }

    private func undo() {
        guard !marks.isEmpty else { return }
        removeLastMark()
    }

    private func removeLastMark() {
        marks.removeLast()
        let layer = markLayers.removeLast()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contents = nil
        layer.removeFromSuperlayer()
        CATransaction.commit()
    }

    // MARK: text (a real NSTextView so the system IME — Telex/VNI marked text — works)

    private static func textFont(_ size: CGFloat) -> NSFont { .systemFont(ofSize: size, weight: .semibold) }

    private func beginText(at p: CGPoint) {
        let font = Self.textFont(textSizes[widthIndex])
        let tv = NSTextView(frame: NSRect(x: p.x, y: p.y - (font.ascender - font.descender) / 2, width: 4, height: 0))
        tv.isRichText = false
        tv.allowsUndo = true
        tv.drawsBackground = false
        tv.font = font
        tv.textColor = NSColor(cgColor: color)
        tv.insertionPointColor = NSColor(cgColor: color)
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isHorizontallyResizable = true
        tv.isVerticallyResizable = true
        tv.minSize = NSSize(width: 4, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.delegate = self
        tv.sizeToFit()
        addSubview(tv)
        textBox = tv
        window?.makeFirstResponder(tv)
        #if DEBUG
        if ProcessInfo.processInfo.environment["CMDPOCKET_TEST_IME"] != nil { DispatchQueue.main.async { Self.imeTest(tv) } }
        #endif
    }

    #if DEBUG
    /// Test hook: drives the NSTextInputClient path the way the Vietnamese Telex IME does for "viêt" + "s" → "viết"
    /// (marked text replaced in place, then committed), and logs what the text view ended up with.
    private static func imeTest(_ tv: NSTextView) {
        let ctx = tv.inputContext
        let active = NSTextInputContext.current === ctx
        tv.insertText("vi", replacementRange: NSRange(location: NSNotFound, length: 0))
        for m in ["e", "ê", "êt", "ết"] {
            tv.setMarkedText(m, selectedRange: NSRange(location: (m as NSString).length, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        let marked = tv.hasMarkedText()
        tv.insertText("ết", replacementRange: tv.markedRange())
        Log.write("shot ime ctx=\(ctx != nil ? 1 : 0) current=\(active ? 1 : 0) marked=\(marked ? 1 : 0) after=\(tv.hasMarkedText() ? 1 : 0) text=\(tv.string)")
    }
    #endif

    func textView(_ tv: NSTextView, doCommandBy sel: Selector) -> Bool {
        if sel == #selector(NSResponder.cancelOperation(_:)) {         // Esc: drop only this text
            textBox = nil
            tv.removeFromSuperview()
            window?.makeFirstResponder(self)
            return true
        }
        if sel == #selector(NSResponder.insertNewline(_:)), !(NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false) {
            commitText()                                                 // Enter commits, ⇧Enter = new line
            return true
        }
        return false
    }

    func textDidChange(_ n: Notification) { textBox?.sizeToFit() }

    /// Turns the text view into a text mark (rendered once, with the same drawing code as the export).
    private func commitText() {
        guard let tv = textBox else { return }
        textBox = nil
        tv.unmarkText()
        let string = tv.string
        let origin = tv.frame.origin
        let attrs: [NSAttributedString.Key: Any] = [.font: tv.font ?? Self.textFont(textSizes[widthIndex]),
                                                     .foregroundColor: tv.textColor ?? NSColor(cgColor: color)!]
        tv.removeFromSuperview()
        window?.makeFirstResponder(self)
        guard !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let s = NSAttributedString(string: string, attributes: attrs)
        let m = Mark(kind: .text(s, origin), color: color, width: 0)
        let size = s.boundingRect(with: NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude),
                                  options: [.usesLineFragmentOrigin, .usesFontLeading]).size
        let w = Int((size.width * scale).rounded(.up)) + 2, h = Int((size.height * scale).rounded(.up)) + 2
        let layer = CALayer()
        if let ctx = Mark.bitmap(w, h, image?.colorSpace) {
            ctx.translateBy(x: 0, y: CGFloat(h))
            ctx.scaleBy(x: scale, y: -scale)
            ctx.translateBy(x: -origin.x, y: -origin.y)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
            m.draw(in: ctx)
            NSGraphicsContext.restoreGraphicsState()
            layer.contents = ctx.makeImage()
        }
        layer.frame = CGRect(x: origin.x, y: origin.y, width: CGFloat(w) / scale, height: CGFloat(h) / scale)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        marksLayer.addSublayer(layer)
        CATransaction.commit()
        marks.append(m)
        markLayers.append(layer)
    }

    // MARK: toolbar (UI §6)

    private func makeToolbar() -> NSView {
        let fx = NSVisualEffectView()
        fx.material = .hudWindow
        fx.state = .active
        fx.wantsLayer = true
        fx.layer?.cornerRadius = 10
        fx.layer?.masksToBounds = true
        var views: [NSView] = []
        for t in Tool.allCases {
            let b = Button(symbol: t.symbol, size: 15, tip: "\(t.name) (\(t.key))") { [weak self] in self?.toggle(t) }
            toolButtons[t] = b
            views.append(b)
        }
        views.append(Self.divider())
        for (i, c) in palette.enumerated() {
            let b = Button(image: Self.swatch(c.0, selected: i == colorIndex), tip: c.1) { [weak self] in self?.setColor(i) }
            colorButtons.append(b)
            views.append(b)
        }
        views.append(Self.divider())
        for (i, size) in [5, 8, 11].enumerated() {
            let b = Button(symbol: "circle.fill", size: CGFloat(size), tip: "\(widthNames[i]) (\(i + 1))") { [weak self] in self?.setWidth(i) }
            b.selected = i == widthIndex
            widthButtons.append(b)
            views.append(b)
        }
        views.append(Self.divider())
        views.append(Button(symbol: "arrow.uturn.backward", size: 15, tip: L("Hoàn tác", "Undo") + " (⌘Z)") { [weak self] in
            if let tv = self?.textBox { tv.undoManager?.undo() } else { self?.undo() }
        })
        views.append(Self.divider())
        views.append(Button(symbol: "square.and.arrow.down", size: 15, tip: L("Lưu", "Save") + " (⌘S)") { [weak self] in
            self?.finish(save: true, t0: NSApp.currentEvent?.timestamp ?? ProcessInfo.processInfo.systemUptime)
        })
        let copy = Button(symbol: "doc.on.doc", size: 15, tip: "Copy (⌘C)") { [weak self] in
            self?.finish(save: false, t0: NSApp.currentEvent?.timestamp ?? ProcessInfo.processInfo.systemUptime)
        }
        copy.contentTintColor = .controlAccentColor
        views.append(copy)
        views.append(Button(symbol: "xmark", size: 15, tip: L("Huỷ", "Cancel") + " (Esc)") { [weak self] in self?.close() })

        let stack = NSStackView(views: views)
        stack.spacing = 2
        stack.edgeInsets = NSEdgeInsets(top: 4, left: 6, bottom: 4, right: 6)
        stack.frame.size = NSSize(width: stack.fittingSize.width, height: 36)
        fx.frame.size = stack.frame.size
        fx.addSubview(stack)
        fx.isHidden = true
        addSubview(fx)
        toolbar = fx
        return fx
    }

    private static func divider() -> NSView {
        let v = NSBox()
        v.boxType = .custom
        v.fillColor = .separatorColor
        v.borderWidth = 0
        v.widthAnchor.constraint(equalToConstant: 1).isActive = true
        v.heightAnchor.constraint(equalToConstant: 20).isActive = true
        return v
    }

    private static func swatch(_ c: CGColor, selected: Bool) -> NSImage {
        NSImage(size: NSSize(width: 20, height: 20), flipped: false) { r in
            if selected {
                NSColor.white.setStroke()
                let ring = NSBezierPath(ovalIn: r.insetBy(dx: 1, dy: 1))
                ring.lineWidth = 2
                ring.stroke()
            }
            NSColor(cgColor: c)!.setFill()
            NSBezierPath(ovalIn: r.insetBy(dx: 3, dy: 3)).fill()
            return true
        }
    }
}

private final class Panel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Layer-hosting canvas; mouse events fall through to the overlay view.
private final class Canvas: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// "W × H" size label / first-use hint: white text in a black 70% capsule, padding 3×6 (UI §6).
private final class Capsule: CALayer {
    private let text = CATextLayer()

    override init() {
        super.init()
        backgroundColor = CGColor(gray: 0, alpha: 0.7)
        text.foregroundColor = .white
        text.font = Capsule.font
        text.fontSize = Capsule.font.pointSize
        addSublayer(text)
    }

    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    static let font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)

    func set(_ s: String, scale: CGFloat) {
        guard text.string as? String != s else { return }
        let size = (s as NSString).size(withAttributes: [.font: Capsule.font])
        let w = size.width.rounded(.up), h = size.height.rounded(.up)
        text.string = s
        text.contentsScale = scale
        text.frame = CGRect(x: 6, y: 3, width: w, height: h)
        bounds = CGRect(x: 0, y: 0, width: w + 12, height: h + 6)
        cornerRadius = (h + 6) / 2
    }
}

/// Borderless toolbar button running a closure; selected = accent fill radius 6 (UI §6).
private final class Button: NSButton {
    private let run: () -> Void
    var selected = false {
        didSet {
            layer?.backgroundColor = selected ? NSColor.controlAccentColor.cgColor : nil
            contentTintColor = selected ? .white : .labelColor
        }
    }

    convenience init(symbol: String, size: CGFloat, tip: String, run: @escaping () -> Void) {
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .regular))
        self.init(image: img ?? NSImage(), tip: tip, run: run)
    }

    init(image: NSImage, tip: String, run: @escaping () -> Void) {
        self.run = run
        super.init(frame: NSRect(x: 0, y: 0, width: 28, height: 28))
        self.image = image
        imagePosition = .imageOnly
        isBordered = false
        contentTintColor = .labelColor  // default borderless tint is grey: the large width dot read as a grey swatch
        wantsLayer = true
        layer?.cornerRadius = 6
        toolTip = tip
        setAccessibilityLabel(tip)
        target = self
        action = #selector(fire)
        widthAnchor.constraint(equalToConstant: 28).isActive = true
        heightAnchor.constraint(equalToConstant: 28).isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    @objc private func fire() { run() }
}
