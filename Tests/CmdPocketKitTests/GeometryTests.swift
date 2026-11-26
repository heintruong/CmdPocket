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

/// Cluster window `w` wide at `x`, full height of `v`.
func slot(_ x: CGFloat, _ w: CGFloat, _ v: CGRect = V) -> CGRect { CGRect(x: x, y: v.minY, width: w, height: v.height) }

@Test func cascadeClusterSideBySide() {
    // n = 2: w = W − P = 936, step = P = 64; backward mirrors (frontmost at the right edge).
    #expect(Geometry.cascade([land, land], in: V) == [slot(0, 936), slot(64, 936)])
    #expect(Geometry.cascade([land, land], in: V, backward: true) == [slot(64, 936), slot(0, 936)])
    // n = 3: w = 872, step 64; last window ends at the right edge.
    let f = Geometry.cascade([land, land, land], in: V)
    #expect(f == [slot(0, 872), slot(64, 872), slot(128, 872)])
    #expect(Geometry.cascade([land, land, land], in: V, backward: true) == f.reversed())
    // n = 6: W − 5·64 = 680 < 800 min width → w = 800, step = 200 / 5 = 40.
    let six = Geometry.cascade(Array(repeating: land, count: 6), in: V)
    #expect(six == (0..<6).map { slot(CGFloat($0) * 40, 800) })
    #expect(Geometry.cascade(Array(repeating: land, count: 6), in: V, backward: true) == six.reversed())
}

@Test func cascadeClusterMinWidthAndFloor() {
    // Min width 950 forces step (1000 − 950) / 2 = 25 < P, still ≥ 24.
    #expect(Geometry.cascade([land, land, land], in: V, minWidth: 950) == [slot(0, 950), slot(25, 950), slot(50, 950)])
    // Min width 990 would leave 5 pt strips → 24 pt floor, width yields: 1000 − 2·24 = 952.
    #expect(Geometry.cascade([land, land, land], in: V, minWidth: 990) == [slot(0, 952), slot(24, 952), slot(48, 952)])
    // 35 % of the display's visible width (not the area's) is the min width when larger: 0.35 · 2560 = 896.
    let wide = Geometry.clusterLayout(n: 3, areaWidth: 1000, visibleWidth: 2560, minWidth: 800, peek: 64)
    #expect(abs(wide.width - 896) < 0.01 && abs(wide.step - 52) < 0.01)
    // Bigger peek setting: w = 1000 − 2·100 = 800 (= min width), step 100.
    #expect(Geometry.cascade([land, land, land], in: V, peek: 100) == [slot(0, 800), slot(100, 800), slot(200, 800)])
    // Many windows: width never below W/3, strips thinner than 24 pt but every window inside the area.
    let many = Geometry.cascade(Array(repeating: land, count: 40), in: V)
    #expect(many.allSatisfy { near($0, slot($0.minX, 1000 / 3)) && V.contains($0) })
    #expect(many[1].minX > 0 && many[1].minX < Geometry.minPeek)
}

@Test func cascadeOffsetVisibleFrame() {
    #expect(Geometry.cascade([land, land], in: P) == [slot(0, 1376, P), slot(64, 1376, P)])
    // External display left of the primary (negative origin): every rect inside its visible frame.
    for n in [2, 3, 6] {
        for backward in [false, true] {
            let f = Geometry.cascade(Array(repeating: land, count: n), in: L, backward: backward)
            #expect(f.allSatisfy { L.contains($0) && $0.height == L.height && $0.width == 1920 - CGFloat(n - 1) * 64 })
            #expect((backward ? f.last! : f[0]).minX == L.minX && (backward ? f[0] : f.last!).maxX == L.maxX)
        }
    }
}

/// Width of `rects[j]` not covered by the windows above it in `z` (front → back); cluster rects share y and height.
func visibleWidth(_ j: Int, _ rects: [CGRect], z: [Int]) -> CGFloat {
    var free = [(rects[j].minX, rects[j].maxX)]
    for i in z.prefix(while: { $0 != j }) {
        free = free.flatMap { a, b in [(a, min(b, rects[i].minX)), (max(a, rects[i].maxX), b)].filter { $0.0 < $0.1 } }
    }
    return free.reduce(0) { $0 + $1.1 - $1.0 }
}

@Test(arguments: [2, 3, 6]) func clusterKeepsEveryWindowClickable(n: Int) {
    let step = Geometry.clusterLayout(n: n, areaWidth: P.width, visibleWidth: P.width, minWidth: 800, peek: 64).step
    #expect(step == 64)
    for backward in [false, true] {
        let f = Geometry.cascade(Array(repeating: land, count: n), in: P, backward: backward)
        // As laid out (front → back): every window behind shows exactly one step.
        for j in 1..<n { #expect(abs(visibleWidth(j, f, z: Array(0..<n)) - step) < 0.01) }
        for k in 0..<n {
            // k brought to the front: window j shows |j − k| steps beside it; with the rest nearest-first, still ≥ step.
            let z = [k] + (0..<n).filter { $0 != k }.sorted { abs($0 - k) < abs($1 - k) }
            for j in 0..<n where j != k {
                #expect(abs(visibleWidth(j, f, z: [k, j]) - CGFloat(abs(j - k)) * step) < 0.01)
                #expect(visibleWidth(j, f, z: z) >= step - 0.01)
            }
        }
    }
}

@Test func cascadeMixedPortrait() {
    let p1 = CGRect(x: 0, y: 300, width: 360, height: 700)
    let p2 = CGRect(x: 50, y: 50, width: 240, height: 500)
    let f = Geometry.cascade([land, p1, land, p2], in: V)
    #expect(f[1] == CGRect(x: 640, y: 0, width: 360, height: 700))   // frontmost portrait at the right edge, top
    #expect(f[3] == CGRect(x: 400, y: 0, width: 240, height: 500))   // next one to its left, size kept
    // cluster in the 400 pt left of the strip: min width caps at 400 → step 0 → 24 pt floor, w = 376
    #expect(f[0] == slot(0, 376) && f[2] == slot(24, 376))
    let b = Geometry.cascade([land, p1, land, p2], in: V, backward: true)
    #expect(b[0] == f[2] && b[2] == f[0] && b[1] == f[1])
    // one landscape + portrait → landscape fills the remaining area
    #expect(Geometry.cascade([land, p1], in: V)[0] == CGRect(x: 0, y: 0, width: 640, height: 800))
}

@Test func cascadeAllPortraitIsNormal() {
    let p = CGRect(x: 0, y: 0, width: 300, height: 600)
    #expect(Geometry.cascade([p, p], in: V) == [slot(0, 936), slot(64, 936)])
    // slightly tall (h = 1.125 w) is still landscape
    let sq = CGRect(x: 0, y: 0, width: 400, height: 450)
    #expect(Geometry.cascade([land, sq], in: V)[1] == slot(64, 936))
}

// MARK: Portrait column ratio (SPEC 4.5)

@Test func columnRatioOnePortrait() {
    let p = CGRect(x: 0, y: 300, width: 360, height: 700)
    let f = Geometry.cascade([land, p, land, land], in: V, ratio: 0.3)
    #expect(near(f[1], CGRect(x: 700, y: 0, width: 300, height: 800)))     // fills the column, full height
    // cluster in the 700 pt left of a right column: 24 pt floor (min width caps at 700), w = 652
    #expect(f[0] == slot(0, 652) && f[2] == slot(24, 652) && f[3] == slot(48, 652))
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
    #expect(near(f[1], slot(0, 576)) && near(f[3], slot(24, 576)))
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
    #expect(out[0] == slot(area.minX, 896, L) && out[2] == slot(area.minX + 64, 896, L))   // 960 − 64
    #expect(out[2].maxX == area.maxX)
    #expect(out.allSatisfy { L.contains($0) })
}

@Test func cascadeLeftColumnOnDisplayAbove() {
    let col = CGRect(x: A.minX, y: A.minY, width: 800, height: A.height)
    let out = Geometry.cascade([col, land, land], in: A, portrait: [true, false, false], side: .left)
    #expect(out[0] == col)
    #expect(out[1].minX == A.minX + 800 && out[1].minY == A.minY)     // cluster starts right of the column
    #expect(out[2].maxX <= A.maxX + 0.001)
    // With a ratio the left column is ratio × width, frontmost at the edge.
    let r = Geometry.cascade([col, land, land], in: A, ratio: 0.3, portrait: [true, false, false], side: .left)
    #expect(r[0] == CGRect(x: A.minX, y: A.minY, width: A.width * 0.3, height: A.height))
    #expect(r[1].minX == A.minX + A.width * 0.3)
    // Cluster right of a left ratio column, backward: frontmost at the right edge, next one step to its left.
    let b = Geometry.cascade([col, land, land], in: A, backward: true, ratio: 0.3, portrait: [true, false, false], side: .left)
    let (w, step) = Geometry.clusterLayout(n: 2, areaWidth: A.width * 0.7, visibleWidth: A.width, minWidth: 800, peek: 64)
    #expect(step == 64 && b[1] == CGRect(x: A.maxX - w, y: A.minY, width: w, height: A.height) && b[2].minX == b[1].minX - 64)
    #expect(b[2].minX == A.minX + A.width * 0.3)
}
