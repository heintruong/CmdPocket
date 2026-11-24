import CoreGraphics
import Testing
@testable import CmdPocketKit

private let B = CGRect(x: 0, y: 0, width: 1440, height: 900)
private let S = CGRect(x: 100, y: 100, width: 200, height: 100)

@Test func dragCreatesNormalisedClampedRect() {
    #expect(Capture.rect(from: CGPoint(x: 300, y: 200), to: CGPoint(x: 100, y: 50), in: B) == CGRect(x: 100, y: 50, width: 200, height: 150))
    #expect(Capture.rect(from: CGPoint(x: 100, y: 100), to: CGPoint(x: -20, y: 2000), in: B) == CGRect(x: 0, y: 100, width: 100, height: 800))
    #expect(Capture.rect(from: CGPoint(x: 10.4, y: 10.6), to: CGPoint(x: 20.5, y: 20), in: B) == CGRect(x: 10, y: 11, width: 11, height: 9))
}

@Test func handleHitTesting() {
    #expect(Capture.handle(at: CGPoint(x: 100, y: 100), of: S) == .topLeft)
    #expect(Capture.handle(at: CGPoint(x: 305, y: 205), of: S) == .bottomRight)
    #expect(Capture.handle(at: CGPoint(x: 302, y: 150), of: S) == .right)
    #expect(Capture.handle(at: CGPoint(x: 200, y: 104), of: S) == .top)
    #expect(Capture.handle(at: CGPoint(x: 97, y: 130), of: S) == .left)
    #expect(Capture.handle(at: CGPoint(x: 200, y: 150), of: S) == nil)   // interior
    #expect(Capture.handle(at: CGPoint(x: 50, y: 50), of: S) == nil)     // outside
    #expect(Capture.handle(at: CGPoint(x: 103, y: 103), of: CGRect(x: 100, y: 100, width: 4, height: 4)) == .bottomRight)
}

@Test func resizeByHandle() {
    #expect(Capture.resize(S, handle: .right, to: CGPoint(x: 400, y: 999), in: B) == CGRect(x: 100, y: 100, width: 300, height: 100))
    #expect(Capture.resize(S, handle: .topLeft, to: CGPoint(x: 50, y: 20), in: B) == CGRect(x: 50, y: 20, width: 250, height: 180))
    #expect(Capture.resize(S, handle: .left, to: CGPoint(x: 350, y: 0), in: B) == CGRect(x: 300, y: 100, width: 50, height: 100))  // flips
    #expect(Capture.resize(S, handle: .bottomRight, to: CGPoint(x: 2000, y: 2000), in: B) == CGRect(x: 100, y: 100, width: 1340, height: 800))
    #expect(Capture.resize(S, handle: .bottom, to: CGPoint(x: 0, y: 40), in: B) == CGRect(x: 100, y: 40, width: 200, height: 60))
}

@Test func moveKeepsSelectionOnScreen() {
    #expect(Capture.move(S, dx: 50, dy: -30.4, in: B) == CGRect(x: 150, y: 70, width: 200, height: 100))
    #expect(Capture.move(S, dx: 5000, dy: -5000, in: B) == CGRect(x: 1240, y: 0, width: 200, height: 100))
}

@Test func pixelRectAtScale2() {
    #expect(Capture.pixelRect(CGRect(x: 100, y: 50, width: 201, height: 99), scale: 2) == CGRect(x: 200, y: 100, width: 402, height: 198))
    #expect(Capture.pixelRect(CGRect(x: 10.25, y: 10.75, width: 20.5, height: 20.25), scale: 2) == CGRect(x: 21, y: 22, width: 41, height: 40))
    #expect(Capture.pixelRect(S, scale: 1) == S)
}

@Test func outputSizeAndLabel() {
    let sel = CGRect(x: 0, y: 0, width: 2560, height: 1440)
    #expect(Capture.outputSize(sel, scale: 2, retina: false) == CGSize(width: 2560, height: 1440))
    #expect(Capture.outputSize(sel, scale: 2, retina: true) == CGSize(width: 5120, height: 2880))
    #expect(Capture.sizeLabel(sel, scale: 2, retina: false) == "2560 × 1440")
    #expect(Capture.sizeLabel(sel, scale: 2, retina: true) == "5120 × 2880")
    #expect(Capture.sizeLabel(S, scale: 1, retina: true) == "200 × 100")
}

@Test func exportTransformMapsSelectionOntoOutput() {
    for retina in [false, true] {
        let t = Capture.exportTransform(S, scale: 2, retina: retina)
        let out = Capture.outputSize(S, scale: 2, retina: retina)
        #expect(CGPoint(x: S.minX, y: S.minY).applying(t) == CGPoint(x: 0, y: out.height))   // top-left → top of context
        #expect(CGPoint(x: S.maxX, y: S.maxY).applying(t) == CGPoint(x: out.width, y: 0))
    }
}

@Test func chromePlacementFallbacks() {
    let label = CGSize(width: 80, height: 18), bar = CGSize(width: 400, height: 36)
    // normal: label above-left, toolbar below right-aligned
    var c = Capture.chromeLayout(selection: CGRect(x: 200, y: 200, width: 400, height: 300), label: label, toolbar: bar, in: B)
    #expect(c.label == CGPoint(x: 200, y: 176) && c.toolbar == CGPoint(x: 200, y: 508))
    // no room above → label inside
    c = Capture.chromeLayout(selection: CGRect(x: 200, y: 10, width: 400, height: 300), label: label, toolbar: nil, in: B)
    #expect(c.label == CGPoint(x: 206, y: 16) && c.toolbar == nil)
    // no room below → toolbar above, label inside
    c = Capture.chromeLayout(selection: CGRect(x: 200, y: 300, width: 400, height: 580), label: label, toolbar: bar, in: B)
    #expect(c.toolbar == CGPoint(x: 200, y: 256) && c.label == CGPoint(x: 206, y: 306))
    // full screen → toolbar inside bottom-right
    c = Capture.chromeLayout(selection: B, label: label, toolbar: bar, in: B)
    #expect(c.toolbar == CGPoint(x: 1032, y: 856) && c.label == CGPoint(x: 6, y: 6))
    // x clamps
    c = Capture.chromeLayout(selection: CGRect(x: 10, y: 200, width: 100, height: 100), label: label, toolbar: bar, in: B)
    #expect(c.toolbar?.x == 8)
    c = Capture.chromeLayout(selection: CGRect(x: 1400, y: 200, width: 40, height: 40), label: label, toolbar: nil, in: B)
    #expect(c.label.x == 1360)
}
