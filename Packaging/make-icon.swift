// Renders CmdPocket's app icon (a ⌘ keycap tucked into a stitched denim pocket) into an .iconset with CoreGraphics.
// Original artwork, all paths drawn here: no SF Symbols, no font glyphs.
// Usage: swift Packaging/make-icon.swift <out.iconset>    (build.sh then runs `iconutil -c icns`)
import AppKit

let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}
func gradient(_ top: UInt32, _ bottom: UInt32) -> CGGradient {
    CGGradient(colorsSpace: rgb, colors: [color(top), color(bottom)] as CFArray, locations: [0, 1])!
}

/// Big Sur icon body: 824-pt superellipse (n = 5, close to Apple's continuous corners) centred on the 1024 canvas.
func squircle(_ rect: CGRect) -> CGPath {
    let p = CGMutablePath(), n = 5.0, steps = 720
    for i in 0..<steps {
        let t = Double(i) / Double(steps) * 2 * .pi, c = cos(t), s = sin(t)
        let x = rect.midX + rect.width / 2 * CGFloat(copysign(pow(abs(c), 2 / n), c))
        let y = rect.midY + rect.height / 2 * CGFloat(copysign(pow(abs(s), 2 / n), s))
        i == 0 ? p.move(to: CGPoint(x: x, y: y)) : p.addLine(to: CGPoint(x: x, y: y))
    }
    p.closeSubpath()
    return p
}

/// ⌘ (place-of-interest sign) as one closed stroke: a square of half-side `a` whose sides run on past each corner
/// into a 270° loop of radius `r`. y-down coordinates.
func command(center c: CGPoint, a: CGFloat, r: CGFloat) -> CGPath {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: c.x - a, y: c.y + a))
    // Each corner: (corner sign x, sign y). Walk up the left side, loop top-left, along the top, loop top-right, …
    for (sx, sy) in [(-1.0, -1.0), (1.0, -1.0), (1.0, 1.0), (-1.0, 1.0)] as [(CGFloat, CGFloat)] {
        let loop = CGPoint(x: c.x + sx * (a + r), y: c.y + sy * (a + r))
        // Arrive along the side at the loop's tangent point, sweep 270° around it, leave along the next side.
        let enter: CGFloat, exit: CGFloat
        switch (sx, sy) {
        case (-1, -1): enter = 0; exit = .pi / 2            // up the left side → arrive at loop's right, leave at its bottom
        case (1, -1): enter = .pi / 2; exit = .pi           // along the top → arrive at loop's bottom, leave at its left
        case (1, 1): enter = .pi; exit = 3 * .pi / 2        // down the right side → arrive at loop's left, leave at its top
        default: enter = 3 * .pi / 2; exit = 0              // along the bottom → arrive at loop's top, leave at its right
        }
        p.addLine(to: CGPoint(x: loop.x + r * cos(enter), y: loop.y + r * sin(enter)))
        p.addArc(center: loop, radius: r, startAngle: enter, endAngle: exit, clockwise: true)
    }
    p.closeSubpath()
    return p
}

func draw(_ ctx: CGContext, px: Int) {
    // Per-size artwork: at 16/32 px the key is upright, bigger and bolder, and the stitching is dropped. At 16 px the ⌘ is
    // pixel-snapped (1 px strokes on pixel centres, 1 px loop holes) so it stays a ⌘ instead of a blot.
    let (cap, tilt, glyphY, a, r, stroke, top): (CGRect, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat) =
        px <= 16 ? (CGRect(x: 176, y: 112, width: 672, height: 672), 0, 448, 96, 64, 64, 720)
        : px <= 32 ? (CGRect(x: 242, y: 130, width: 540, height: 540), 0, 360, 56, 50, 40, 630)
        : (CGRect(x: 302, y: 196, width: 420, height: 420), -0.12, 368, 40, 36, 21, 580)
    let k = CGFloat(px) / 1024
    ctx.scaleBy(x: k, y: k)
    // Shadows ignore the CTM: give them in 1024-canvas units, device y-up (negative dy = down).
    func shadow(_ dy: CGFloat, _ blur: CGFloat, _ c: CGColor) { ctx.setShadow(offset: CGSize(width: 0, height: dy * k), blur: blur * k, color: c) }
    ctx.translateBy(x: 0, y: 1024); ctx.scaleBy(x: 1, y: -1)  // y-down from here on

    // Body with soft drop shadow + warm apricot → terracotta gradient.
    let body = squircle(CGRect(x: 100, y: 92, width: 824, height: 824))
    ctx.saveGState()
    shadow(-10, 24, color(0x000000, 0.32))
    ctx.addPath(body); ctx.setFillColor(color(0xF0784A)); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(body); ctx.clip()
    ctx.drawLinearGradient(gradient(0xFFC46B, 0xEE6A43), start: CGPoint(x: 0, y: 92), end: CGPoint(x: 0, y: 916), options: [])

    // ⌘ keycap, slightly tilted, half sunk into the pocket.
    ctx.saveGState()
    ctx.translateBy(x: cap.midX, y: cap.midY); ctx.rotate(by: tilt); ctx.translateBy(x: -cap.midX, y: -cap.midY)
    let corner = cap.width * 0.2
    shadow(-8, 18, color(0x6B2A12, 0.35))
    ctx.addPath(CGPath(roundedRect: cap.offsetBy(dx: 0, dy: 22), cornerWidth: corner, cornerHeight: corner, transform: nil))
    ctx.setFillColor(color(0xD9C8AE)); ctx.fillPath()  // key side
    ctx.setShadow(offset: .zero, blur: 0, color: nil)
    ctx.saveGState()
    ctx.addPath(CGPath(roundedRect: cap, cornerWidth: corner, cornerHeight: corner, transform: nil)); ctx.clip()
    ctx.drawLinearGradient(gradient(0xFFFBF3, 0xF2E6D3), start: CGPoint(x: 0, y: cap.minY), end: CGPoint(x: 0, y: cap.maxY), options: [])
    ctx.restoreGState()
    ctx.addPath(command(center: CGPoint(x: cap.midX, y: glyphY), a: a, r: r))
    ctx.setStrokeColor(color(0x26306A)); ctx.setLineWidth(stroke)
    ctx.setLineJoin(.round); ctx.setLineCap(.round)
    ctx.strokePath()
    ctx.restoreGState()

    // Denim pocket in front: flat hem on top, U-shaped bottom.
    let pocket = CGMutablePath()
    pocket.move(to: CGPoint(x: 236, y: top))
    pocket.addLine(to: CGPoint(x: 788, y: top))
    pocket.addLine(to: CGPoint(x: 772, y: 730))
    pocket.addCurve(to: CGPoint(x: 512, y: 880), control1: CGPoint(x: 764, y: 820), control2: CGPoint(x: 640, y: 880))
    pocket.addCurve(to: CGPoint(x: 252, y: 730), control1: CGPoint(x: 384, y: 880), control2: CGPoint(x: 260, y: 820))
    pocket.closeSubpath()
    ctx.saveGState()
    shadow(10, 28, color(0x3A1406, 0.55))  // up onto the key
    ctx.addPath(pocket); ctx.setFillColor(color(0x2E3A78)); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(pocket); ctx.clip()
    ctx.drawLinearGradient(gradient(0x3A4890, 0x222B5E), start: CGPoint(x: 0, y: top), end: CGPoint(x: 0, y: 880), options: [])
    ctx.setFillColor(color(0xFFFFFF, 0.10)); ctx.fill(CGRect(x: 0, y: top, width: 1024, height: 64))  // hem band
    ctx.setFillColor(color(0x000000, 0.18)); ctx.fill(CGRect(x: 0, y: top + 64, width: 1024, height: 5))  // hem fold
    ctx.restoreGState()

    if px > 32 {
        // Amber topstitching: along the hem, and a U inset along the sides and bottom.
        ctx.setStrokeColor(color(0xFFC24D)); ctx.setLineWidth(9); ctx.setLineCap(.round)
        ctx.setLineDash(phase: 0, lengths: [26, 18])
        ctx.move(to: CGPoint(x: 268, y: top + 32)); ctx.addLine(to: CGPoint(x: 756, y: top + 32)); ctx.strokePath()
        let seam = CGMutablePath()
        seam.move(to: CGPoint(x: 274, y: top + 104))
        seam.addLine(to: CGPoint(x: 284, y: 728))
        seam.addCurve(to: CGPoint(x: 512, y: 846), control1: CGPoint(x: 292, y: 800), control2: CGPoint(x: 400, y: 846))
        seam.addCurve(to: CGPoint(x: 740, y: 728), control1: CGPoint(x: 624, y: 846), control2: CGPoint(x: 732, y: 800))
        seam.addLine(to: CGPoint(x: 750, y: top + 104))
        ctx.addPath(seam); ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])
    }
    ctx.restoreGState()

    // Hairline edge so the body holds on light backgrounds.
    ctx.addPath(body); ctx.setStrokeColor(color(0x000000, 0.08)); ctx.setLineWidth(2); ctx.strokePath()
}

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset")
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for pt in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = pt * scale
        let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: rgb,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        draw(ctx, px: px)
        let png = NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
        try png.write(to: out.appendingPathComponent("icon_\(pt)x\(pt)\(scale == 2 ? "@2x" : "").png"))
    }
}
