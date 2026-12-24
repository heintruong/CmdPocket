import CoreGraphics
import Testing
@testable import CmdPocketKit

func near(_ a: CGRect, _ b: CGRect, _ t: CGFloat = 0.01) -> Bool { Geometry.close(a, b, t) }

// Primary 1440×900, menu bar 25, Dock 70 at the bottom. AppKit visible (0,70,1440,805).
let primaryH: CGFloat = 900
let P = Geometry.flip(CGRect(x: 0, y: 70, width: 1440, height: 805), primaryHeight: primaryH)        // (0,25,1440,805)
// 1920×1080 left of primary, bottoms aligned, menu bar 25: AppKit visible (-1920,0,1920,1055).
let L = Geometry.flip(CGRect(x: -1920, y: 0, width: 1920, height: 1055), primaryHeight: primaryH)    // (-1920,-155,1920,1055)
// 2560×1440 above primary, menu bar 25: AppKit visible (0,900,2560,1415).
let A = Geometry.flip(CGRect(x: 0, y: 900, width: 2560, height: 1415), primaryHeight: primaryH)      // (0,-1415,2560,1415)

@Test func flipConvertsBothWays() {
    #expect(P == CGRect(x: 0, y: 25, width: 1440, height: 805))
    #expect(L == CGRect(x: -1920, y: -155, width: 1920, height: 1055))
    #expect(A == CGRect(x: 0, y: -1415, width: 2560, height: 1415))
    #expect(Geometry.flip(L, primaryHeight: primaryH) == CGRect(x: -1920, y: 0, width: 1920, height: 1055))
}

@Test func snapLayoutsUseVisibleFrame() {
    #expect(Geometry.frame(.left, in: P) == CGRect(x: 0, y: 25, width: 720, height: 805))
    #expect(Geometry.frame(.right, in: P) == CGRect(x: 720, y: 25, width: 720, height: 805))
    #expect(Geometry.frame(.top, in: P) == CGRect(x: 0, y: 25, width: 1440, height: 402.5))
    #expect(Geometry.frame(.bottom, in: P) == CGRect(x: 0, y: 427.5, width: 1440, height: 402.5))
    #expect(Geometry.frame(.maximize, in: P) == P)
    #expect(Geometry.frame(.topRight, in: P) == CGRect(x: 720, y: 25, width: 720, height: 402.5))
    #expect(Geometry.frame(.bottomLeft, in: L) == CGRect(x: -1920, y: 372.5, width: 960, height: 527.5))
    #expect(Geometry.centered(CGRect(x: 5, y: 5, width: 400, height: 300), in: P) == CGRect(x: 520, y: 277.5, width: 400, height: 300))
    #expect(Geometry.centered(CGRect(x: 0, y: 0, width: 2000, height: 300), in: P).width == 1440)
}

@Test func matchLayoutWithinTolerance() {
    for layout in Layout.allCases {
        #expect(Geometry.matchLayout(Geometry.frame(layout, in: A), in: A) == layout)
    }
    #expect(Geometry.matchLayout(CGRect(x: 721, y: 24, width: 718, height: 806), in: P) == .right)
    #expect(Geometry.matchLayout(CGRect(x: 724, y: 25, width: 716, height: 805), in: P) == nil)
    #expect(Geometry.matchLayout(Geometry.centered(CGRect(x: 0, y: 0, width: 400, height: 300), in: P), in: P) == nil)
}

@Test func displayIndexUsesCentreThenNearest() {
    let vs = [P, L, A]
    #expect(Geometry.displayIndex(of: CGRect(x: -500, y: 100, width: 300, height: 300), in: vs) == 1)
    #expect(Geometry.displayIndex(of: CGRect(x: 100, y: -800, width: 300, height: 300), in: vs) == 2)
    // centre in primary's menu bar strip (outside every visible frame) → primary
    #expect(Geometry.displayIndex(of: CGRect(x: 500, y: 5, width: 400, height: 30), in: vs) == 0)
}

@Test func moveKeepsLayoutAcrossDisplays() {
    let vs = [P, L, A]   // order by (minX, minY): L, A, P
    let leftHalf = Geometry.frame(.left, in: P)
    #expect(Geometry.moveToDisplay(leftHalf, visibles: vs, forward: true) == Geometry.frame(.left, in: L))   // P → L (wraps)
    #expect(Geometry.moveToDisplay(leftHalf, visibles: vs, forward: false) == Geometry.frame(.left, in: A))  // P → A
    let maxOnL = Geometry.frame(.maximize, in: L)
    #expect(Geometry.moveToDisplay(maxOnL, visibles: vs, forward: true, scale: true) == A)
    #expect(Geometry.moveToDisplay(leftHalf, visibles: [P], forward: true) == nil)
}

@Test func moveKeepSize() {
    let w = CGRect(x: 100, y: 125, width: 800, height: 600)
    let r = Geometry.moveToDisplay(w, visibles: [P, L], forward: true)!
    #expect(r.size == w.size)
    #expect(L.contains(r))
    // same relative centre
    #expect(abs((r.midX - L.minX) / L.width - (w.midX - P.minX) / P.width) < 0.001)
    #expect(abs((r.midY - L.minY) / L.height - (w.midY - P.minY) / P.height) < 0.001)
    // window larger than the target display is shrunk and clamped inside
    let small = CGRect(x: 1600, y: 25, width: 1024, height: 743)
    let big = CGRect(x: -1900, y: -100, width: 1800, height: 1000)
    let s = Geometry.moveToDisplay(big, visibles: [L, small], forward: true)!
    #expect(s == small)
}

@Test func moveScaleProportional() {
    let w = CGRect(x: 100, y: 125, width: 800, height: 600)
    let r = Geometry.moveToDisplay(w, visibles: [P, L], forward: false, scale: true)!
    let sx = L.width / P.width, sy = L.height / P.height
    #expect(near(r, CGRect(x: L.minX + 100 * sx, y: L.minY + 100 * sy, width: 800 * sx, height: 600 * sy)))
    #expect(L.contains(r))
}

@Test func clampToScreens() {
    let on = CGRect(x: 1300, y: 600, width: 800, height: 600)            // partly on P → unchanged
    #expect(Geometry.clampToScreens(on, [P, L]) == on)
    let off = CGRect(x: 3000, y: 100, width: 800, height: 600)           // right of everything → P
    #expect(Geometry.clampToScreens(off, [P, L]) == CGRect(x: 640, y: 100, width: 800, height: 600))
    let farLeft = CGRect(x: -5000, y: 2000, width: 2500, height: 600)    // → L, width clamped
    #expect(Geometry.clampToScreens(farLeft, [P, L]) == CGRect(x: -1920, y: 300, width: 1920, height: 600))
}

// MARK: Cascade

let V = CGRect(x: 0, y: 0, width: 1000, height: 800)
let land = CGRect(x: 10, y: 10, width: 800, height: 600)

@Test func cascadeOneWindowFillsVisible() {
    #expect(Geometry.cascade([land], in: V) == [V])
    #expect(Geometry.cascade([land], in: V, backward: true) == [V])
    #expect(Geometry.cascade([], in: V).isEmpty)
}

/// Cluster window `w` × `h` at (`x`, `y`).
func slot(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }

@Test func cascadeClusterDiagonal() {
    // n = 2: w = W − d, h = H − 48, d = 48 (default; vertical step always 48); backward mirrors (frontmost bottom-right, up-left).
    #expect(Geometry.cascade([land, land], in: V) == [slot(0, 0, 952, 752), slot(48, 48, 952, 752)])
    #expect(Geometry.cascade([land, land], in: V, backward: true) == [slot(48, 48, 952, 752), slot(0, 0, 952, 752)])
    let f = Geometry.cascade([land, land, land], in: V)
    #expect(f == [slot(0, 0, 904, 704), slot(48, 48, 904, 704), slot(96, 96, 904, 704)])
    #expect(Geometry.cascade([land, land, land], in: V, backward: true) == f.reversed())
    #expect(f.last!.maxX == V.maxX && f.last!.maxY == V.maxY)
    let six = Geometry.cascade(Array(repeating: land, count: 6), in: V)
    #expect(six == (0..<6).map { slot(CGFloat($0) * 48, CGFloat($0) * 48, 760, 560) })
    #expect(Geometry.cascade(Array(repeating: land, count: 6), in: V, backward: true) == six.reversed())
    // The peek setting is the horizontal step; the vertical one (peekY) stays 48 pt whatever the peek.
    #expect(Geometry.cascade([land, land], in: V, peek: 100) == [slot(0, 0, 900, 752), slot(100, 48, 900, 752)])
    #expect(Geometry.cascade([land, land, land], in: V, peek: 32) == [slot(0, 0, 936, 704), slot(32, 48, 936, 704), slot(64, 96, 936, 704)])
    #expect(Geometry.cascade([land, land, land], in: V, peek: 96) == [slot(0, 0, 808, 704), slot(96, 48, 808, 704), slot(192, 96, 808, 704)])
    #expect(Geometry.cascade([land, land], in: P) == [slot(0, 25, 1392, 757), slot(48, 73, 1392, 757)])
}

@Test func cascadeClusterFloor() {
    // 6 windows, d = 200: dx would leave 0 pt of width → (1000 − 240) / 5 = 152 (w = 240); dy = 48 fits (h = 560).
    let f = Geometry.cascade(Array(repeating: land, count: 6), in: V, peek: 200)
    #expect(f == (0..<6).map { slot(CGFloat($0) * 152, CGFloat($0) * 48, 240, 560) })
    // A short area: the vertical step shrinks too — 6 windows in 300 pt of height → (300 − 240) / 5 = 12.
    let short = CGRect(x: 0, y: 0, width: 1000, height: 300)
    #expect(Geometry.cascade(Array(repeating: land, count: 6), in: short) == (0..<6).map { slot(CGFloat($0) * 48, CGFloat($0) * 12, 760, 240) })
    #expect(f.allSatisfy { V.contains($0) })
    // An area smaller than the floor: d = 0, every window fills it.
    let tiny = CGRect(x: 0, y: 0, width: 200, height: 200)
    #expect(Geometry.cascade([land, land, land], in: tiny) == [tiny, tiny, tiny])
}

/// Area of `rects[j]` not covered by the windows above it in `z` (front → back): exact, on the grid of all rect edges.
func uncovered(_ j: Int, _ rects: [CGRect], z: [Int]) -> CGFloat {
    let me = rects[j], above = z.prefix(while: { $0 != j }).map { rects[$0] }
    func cuts(_ e: (CGRect) -> [CGFloat], _ lo: CGFloat, _ hi: CGFloat) -> [CGFloat] {
        Set(([me] + above).flatMap(e)).filter { $0 >= lo && $0 <= hi }.sorted()
    }
    let xs = cuts({ [$0.minX, $0.maxX] }, me.minX, me.maxX), ys = cuts({ [$0.minY, $0.maxY] }, me.minY, me.maxY)
    var area: CGFloat = 0
    for (x0, x1) in zip(xs, xs.dropFirst()) {
        for (y0, y1) in zip(ys, ys.dropFirst()) where !above.contains(where: { $0.contains(CGPoint(x: (x0 + x1) / 2, y: (y0 + y1) / 2)) }) {
            area += (x1 - x0) * (y1 - y0)
        }
    }
    return area
}

func permutations(_ a: [Int]) -> [[Int]] {
    a.count <= 1 ? [a] : a.indices.flatMap { i in permutations(Array(a[..<i] + a[(i + 1)...])).map { [a[i]] + $0 } }
}

/// Every window keeps ≥ dx × dy uncovered in every z-order (any click sequence), forward and backward.
func expectPatches(_ rects: [CGRect], _ dx: CGFloat, _ dy: CGFloat) {
    for z in permutations(Array(rects.indices)) {
        for j in rects.indices { #expect(uncovered(j, rects, z: z) >= dx * dy - 0.01) }
    }
}

@Test(arguments: 2...5) func clusterPatchInEveryZOrder(n: Int) {
    for backward in [false, true] {
        expectPatches(Geometry.cascade(Array(repeating: land, count: n), in: V, backward: backward), 48, 48)
        expectPatches(Geometry.cascade(Array(repeating: land, count: n), in: L, backward: backward), 48, 48)
        // Beside a right ratio column: the cluster rects only.
        let p = CGRect(x: 0, y: 0, width: 300, height: 600)
        let f = Geometry.cascade([p] + Array(repeating: land, count: n), in: V, backward: backward, ratio: 0.3)
        expectPatches(Array(f.dropFirst()), 48, 48)
    }
    let big = Geometry.clusterLayout(n: n, area: V.size, peek: 200)
    expectPatches(Geometry.cascade(Array(repeating: land, count: n), in: V, peek: 200), big.dx, big.dy)
    for d: CGFloat in [32, 96] {   // the patch is d × 48 for any peek
        for backward in [false, true] {
            expectPatches(Geometry.cascade(Array(repeating: land, count: n), in: V, backward: backward, peek: d), d, 48)
        }
    }
}

@Test func cascadeOnNegativeOriginDisplay() {
    for n in [2, 3, 6] {
        for backward in [false, true] {
            let f = Geometry.cascade(Array(repeating: land, count: n), in: L, backward: backward)
            let g = CGFloat(n - 1) * 48
            #expect(f.allSatisfy { L.contains($0) && $0.size == CGSize(width: 1440, height: min(1055 - g, 900)) })
            #expect(near(f.reduce(f[0]) { $0.union($1) }, L))   // corner to corner
        }
    }
}

@Test func cascadeCapsSizeOnLargeDisplay() {
    let big = CGRect(x: 0, y: 25, width: 2320, height: 1280)
    let f = Geometry.cascade([land, land, land], in: big)
    #expect(f == [slot(0, 25, 1440, 900), slot(440, 215, 1440, 900), slot(880, 405, 1440, 900)])
    #expect(Geometry.cascade([land, land, land], in: big, backward: true) == f.reversed())
    // Settings: another size cap; a vertical peek on a side that isn't capped.
    #expect(Geometry.cascade([land, land], in: big, maxSize: CGSize(width: 1200, height: 800)) == [slot(0, 25, 1200, 800), slot(1120, 505, 1200, 800)])
    #expect(Geometry.cascade([land, land], in: V, peekY: 100) == [slot(0, 0, 952, 700), slot(48, 100, 952, 700)])
    #expect(Geometry.cascade([land], in: big) == [big])   // a lone window covers nothing: still fills
}

@Test func cascadeMixedPortrait() {
    let p1 = CGRect(x: 0, y: 300, width: 360, height: 700)
    let p2 = CGRect(x: 50, y: 50, width: 240, height: 500)
    let f = Geometry.cascade([land, p1, land, p2], in: V)
    #expect(f[1] == CGRect(x: 640, y: 0, width: 360, height: 700))   // frontmost portrait at the right edge, top
    #expect(f[3] == CGRect(x: 400, y: 0, width: 240, height: 500))   // next one to its left, size kept
    #expect(f[0] == slot(0, 0, 352, 752) && f[2] == slot(48, 48, 352, 752))   // cluster in the 400 pt left of the strip
    let b = Geometry.cascade([land, p1, land, p2], in: V, backward: true)
    #expect(b[0] == f[2] && b[2] == f[0] && b[1] == f[1])
    // one landscape + portrait → landscape fills the remaining area
    #expect(Geometry.cascade([land, p1], in: V)[0] == CGRect(x: 0, y: 0, width: 640, height: 800))
}

@Test func cascadeAllPortraitIsNormal() {
    let p = CGRect(x: 0, y: 0, width: 300, height: 600)
    #expect(Geometry.cascade([p, p], in: V) == [slot(0, 0, 952, 752), slot(48, 48, 952, 752)])
    // slightly tall (h = 1.125 w) is still landscape
    let sq = CGRect(x: 0, y: 0, width: 400, height: 450)
    #expect(Geometry.cascade([land, sq], in: V)[1] == slot(48, 48, 952, 752))
}

// MARK: Portrait column ratio (SPEC 4.5)

@Test func columnRatioOnePortrait() {
    let p = CGRect(x: 0, y: 300, width: 360, height: 700)
    let f = Geometry.cascade([land, p, land, land], in: V, ratio: 0.3)
    #expect(near(f[1], CGRect(x: 700, y: 0, width: 300, height: 800)))     // fills the column, full height
    // cluster in the 700 pt left of a right column
    #expect(f[0] == slot(0, 0, 604, 704) && f[2] == slot(48, 48, 604, 704) && f[3] == slot(96, 96, 604, 704))
    // backward keeps the column, mirrors the cluster
    let b = Geometry.cascade([land, p, land, land], in: V, backward: true, ratio: 0.3)
    #expect(near(b[1], f[1]) && near(b[0], f[3]) && near(b[3], f[0]))
}

@Test func columnRatioClamps() {
    let p = CGRect(x: 0, y: 0, width: 300, height: 600)
    #expect(near(Geometry.cascade([land, p], in: V, ratio: 0.05)[1], CGRect(x: 850, y: 0, width: 150, height: 800)))
    let wide = Geometry.cascade([land, p], in: V, ratio: 0.9)
    #expect(near(wide[1], CGRect(x: 350, y: 0, width: 650, height: 800)))
    #expect(near(wide[0], CGRect(x: 0, y: 0, width: 350, height: 800)))   // cluster keeps 35 %
}

@Test func columnRatioTwoPortraitsSplitEqually() {
    let p1 = CGRect(x: 0, y: 0, width: 360, height: 700), p2 = CGRect(x: 0, y: 0, width: 240, height: 500)
    let f = Geometry.cascade([p1, land, p2, land], in: V, ratio: 0.4)
    #expect(near(f[0], CGRect(x: 800, y: 0, width: 200, height: 800)))     // frontmost portrait rightmost
    #expect(near(f[2], CGRect(x: 600, y: 0, width: 200, height: 800)))
    #expect(near(f[1], slot(0, 0, 552, 752)) && near(f[3], slot(48, 48, 552, 752)))
}

@Test func columnRatioIgnoredWithoutColumn() {
    let p = CGRect(x: 0, y: 0, width: 300, height: 600)
    #expect(Geometry.cascade([p, p], in: V, ratio: 0.3) == Geometry.cascade([p, p], in: V))       // all portrait
    #expect(Geometry.cascade([land, land], in: V, ratio: 0.3) == Geometry.cascade([land, land], in: V))
    #expect(Geometry.cascade([land, p], in: V, ratio: nil) == Geometry.cascade([land, p], in: V))  // natural
}

@Test func columnPortraitOverride() {
    // A column window made wide by a large ratio still counts as the column on the next cascade.
    let wasColumn = CGRect(x: 350, y: 0, width: 650, height: 800)
    let f = Geometry.cascade([land, wasColumn], in: V, ratio: 0.5, portrait: [false, true])
    #expect(near(f[1], CGRect(x: 500, y: 0, width: 500, height: 800)) && near(f[0], CGRect(x: 0, y: 0, width: 500, height: 800)))
}

@Test func columnRatioMath() {
    #expect(abs(Geometry.columnRatio(fromColumnWidth: 250, in: V) - 0.25) < 1e-9)
    #expect(Geometry.columnRatio(fromColumnWidth: 50, in: V) == 0.15)
    #expect(Geometry.columnRatio(fromColumnWidth: 900, in: V) == 0.65)
    #expect(abs(Geometry.stepColumnRatio(0.3, wider: true) - 0.4) < 1e-9)
    #expect(abs(Geometry.stepColumnRatio(0.3, wider: false) - 0.2) < 1e-9)
    #expect(Geometry.stepColumnRatio(0.6, wider: true) == 0.65 && Geometry.stepColumnRatio(0.2, wider: false) == 0.15)
}

@Test func columnAdoptsRefusedWidth() {
    // ⌃⌥- asked for 15 % (150 pt) but the app's minimum is 420 pt: the column is 42 %, the cluster beside its real edge.
    let r = Geometry.adoptColumnRatio(0.15, widths: [420], in: V)
    #expect(abs(r - 0.42) < 1e-9)
    let p = CGRect(x: 580, y: 0, width: 420, height: 800)
    let f = Geometry.cascade([land, p, land], in: V, ratio: r)
    #expect(near(f[1], CGRect(x: 580, y: 0, width: 420, height: 800)))
    #expect(max(f[0].maxX, f[2].maxX) <= f[1].minX + 0.01)
    // At the minimum: the next ⌃⌥- adopts the same ratio (no-op), ⌃⌥= steps from the real width.
    let current = Geometry.columnRatio(fromColumnWidth: 420, in: V)
    #expect(Geometry.adoptColumnRatio(Geometry.stepColumnRatio(current, wider: false), widths: [420], in: V) == current)
    #expect(abs(Geometry.stepColumnRatio(current, wider: true) - 0.52) < 1e-9)
}

@Test func columnAdoptsWidestOfSeveral() {
    // Two column windows asked for 150 pt each; one refuses below 240 → both get 240 (equal split), the cluster moves aside.
    let r = Geometry.adoptColumnRatio(0.3, widths: [150, 240], in: V)
    #expect(abs(r - 0.48) < 1e-9)
    let p = CGRect(x: 0, y: 0, width: 300, height: 700)
    let f = Geometry.cascade([p, land, p, land], in: V, ratio: r)
    #expect(near(f[0], CGRect(x: 760, y: 0, width: 240, height: 800)) && near(f[2], CGRect(x: 520, y: 0, width: 240, height: 800)))
    #expect(max(f[1].maxX, f[3].maxX) <= 520.01)
}

@Test func columnAdoptKeepsRequestWhenTaken() {
    #expect(Geometry.adoptColumnRatio(0.3, widths: [300], in: V) == 0.3)
    #expect(Geometry.adoptColumnRatio(0.3, widths: [301], in: V) == 0.3)        // rounding slack
    #expect(Geometry.adoptColumnRatio(0.3, widths: [290], in: V) == 0.3)        // narrower than asked: keep the request
    #expect(Geometry.adoptColumnRatio(0.05, widths: [100], in: V) == 0.15)      // clamped request
    #expect(Geometry.adoptColumnRatio(0.3, widths: [900], in: V) == 0.65)       // capped
}

// MARK: Swap

@Test func swapNeighboursByScreenPosition() {
    let f = CGRect(x: 50, y: 40, width: 900, height: 720)
    let others = [CGRect(x: 100, y: 80, width: 900, height: 720),   // 0 below
                  CGRect(x: 0, y: 0, width: 901, height: 722),      // 1 above (size within 3 pt)
                  CGRect(x: 0, y: 20, width: 500, height: 500),     // 2 other size
                  CGRect(x: 1200, y: 20, width: 900, height: 720),  // 3 other screen
                  CGRect(x: 200, y: 400, width: 900, height: 720)]  // 4 further below
    #expect(Geometry.stackNeighbor(of: f, among: others, on: V, up: true) == 1)
    #expect(Geometry.stackNeighbor(of: f, among: others, on: V, up: false) == 0)
}

@Test func swapTiesByLeftEdge() {
    let f = CGRect(x: 300, y: 0, width: 300, height: 300)
    let others = [CGRect(x: 600, y: 0, width: 300, height: 300), CGRect(x: 0, y: 0, width: 300, height: 300),
                  CGRect(x: 0, y: 300, width: 300, height: 300)]
    #expect(Geometry.stackNeighbor(of: f, among: others, on: V, up: true) == 1)
    #expect(Geometry.stackNeighbor(of: f, among: others, on: V, up: false) == 0)
}

@Test func swapNoNeighbour() {
    let f = CGRect(x: 0, y: 0, width: 900, height: 720)
    #expect(Geometry.stackNeighbor(of: f, among: [CGRect(x: 100, y: 80, width: 903, height: 720)], on: V, up: false) == nil)
    #expect(Geometry.stackNeighbor(of: f, among: [CGRect(x: 100, y: 80, width: 900, height: 720)], on: V, up: true) == nil)
    #expect(Geometry.stackNeighbor(of: f, among: [], on: V, up: true) == nil)
}

// MARK: Slide

@Test func slideEasing() {
    #expect(Geometry.slideFrameCount == 12)
    #expect(Geometry.easeOutCubic(0) == 0 && Geometry.easeOutCubic(1) == 1)
    #expect(Geometry.easeOutCubic(0.5) == 0.875)
    #expect(Geometry.easeOutCubic(-1) == 0 && Geometry.easeOutCubic(2) == 1)
    let a = CGPoint(x: 0, y: 0), b = CGPoint(x: 100, y: -200)
    #expect(Geometry.slidePosition(from: a, to: b, elapsed: 0.1) == CGPoint(x: 87.5, y: -175))
    #expect(Geometry.slidePosition(from: a, to: b, elapsed: 0.5) == b)
    #expect(!Geometry.shouldSlide(from: a, to: CGPoint(x: 5, y: 5)))
    #expect(Geometry.shouldSlide(from: a, to: CGPoint(x: 0, y: 8)))
}

// MARK: Edge column (bug: half of a wide external display is landscape, so it was cascaded with the rest)

@Test func edgeColumnIsDisplayIndependent() {
    let rightHalf = Geometry.frame(.right, in: L), leftHalf = Geometry.frame(.left, in: A)
    #expect(!Geometry.isPortrait(rightHalf))                          // 960×1055: landscape-ish, the old test failed here
    #expect(Geometry.edgeColumn(rightHalf, in: L) == .right)
    #expect(Geometry.edgeColumn(leftHalf, in: A) == .left)
    #expect(Geometry.edgeColumn(Geometry.frame(.left, in: P), in: P) == .left)
    // Terminal-style rounding: a few points short on the inner/bottom edges still counts.
    let rounded = CGRect(x: rightHalf.minX + 7, y: rightHalf.minY, width: rightHalf.width - 7, height: rightHalf.height - 12)
    #expect(Geometry.edgeColumn(rounded, in: L) == .right)
    #expect(Geometry.edgeColumn(L, in: L) == nil)                                        // maximised
    #expect(Geometry.edgeColumn(Geometry.centered(CGRect(x: 0, y: 0, width: 600, height: 400), in: L), in: L) == nil)
    #expect(Geometry.edgeColumn(Geometry.frame(.topRight, in: L), in: L) == nil)         // not full height
}

@Test func cascadeKeepsEdgeColumnOnNegativeOriginDisplay() {
    let col = Geometry.frame(.right, in: L)
    let others = [CGRect(x: -1800, y: -100, width: 900, height: 600), CGRect(x: -1500, y: 0, width: 800, height: 500)]
    let out = Geometry.cascade([others[0], col, others[1]], in: L, portrait: [false, true, false], side: .right)
    #expect(out[1] == col)                                            // natural width: the half stays a half
    let area = CGRect(x: L.minX, y: L.minY, width: L.width / 2, height: L.height)
    #expect(out[0] == slot(area.minX, area.minY, 912, 900) && out[2] == slot(area.minX + 48, area.minY + 155, 912, 900))
    #expect(out[2].maxX == area.maxX && out[2].maxY == area.maxY)
    #expect(out.allSatisfy { L.contains($0) })
}

@Test func cascadeLeftColumnOnDisplayAbove() {
    let col = CGRect(x: A.minX, y: A.minY, width: 800, height: A.height)
    let out = Geometry.cascade([col, land, land], in: A, portrait: [true, false, false], side: .left)
    #expect(out[0] == col)
    // Capped cluster (1440 × 900) spread corner to corner over the 1760 × 1415 area right of the column.
    #expect(out[1] == slot(A.minX + 800, A.minY, 1440, 900) && out[2] == slot(A.minX + 1120, A.minY + 515, 1440, 900))
    // With a ratio the left column is ratio × width, frontmost at the edge.
    let r = Geometry.cascade([col, land, land], in: A, ratio: 0.3, portrait: [true, false, false], side: .left)
    #expect(r[0] == CGRect(x: A.minX, y: A.minY, width: A.width * 0.3, height: A.height))
    #expect(near(r[1], slot(A.minX + 768, A.minY, 1440, 900)))
    // Cluster right of a left ratio column, backward: frontmost bottom-right, the next one step up-left.
    let b = Geometry.cascade([col, land, land], in: A, backward: true, ratio: 0.3, portrait: [true, false, false], side: .left)
    #expect(near(b[1], r[2]) && near(b[2], r[1]) && near(b[1], slot(A.maxX - 1440, A.maxY - 900, 1440, 900)))
    expectPatches(Array(b.dropFirst()), 48, 48)
}
