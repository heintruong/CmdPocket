import CoreGraphics
import Testing
@testable import CmdPocketKit

private let big = CGSize(width: 1856, height: 980)   // 80 % × 70 % of a 2320×1400 visible frame

@Test func gridPicksLargestTierAndHugsContent() {
    let g = SwitcherGrid(count: 3, max: big)
    #expect(g.card.width == 200 && g.cols == 3 && g.rows == 1 && g.visibleRows == 1)
    #expect(g.size == CGSize(width: 16 * 2 + 3 * 200 + 2 * 12, height: 16 * 2 + g.card.height))
    #expect(g.well == CGRect(x: 6, y: 6, width: 188, height: 118))          // 16:10
    #expect(g.frame(2) == CGRect(x: 16 + 2 * 212, y: 16, width: 200, height: g.card.height))
}

@Test func gridWrapsAtEightColumnsAndShrinksTier() {
    let g = SwitcherGrid(count: 25, max: big)
    #expect(g.cols == 8 && g.rows == 4 && g.card.width == 200)
    #expect(g.frame(8).minY == 16 + g.card.height + 12 && g.frame(8).minX == 16)
    let small = SwitcherGrid(count: 25, max: CGSize(width: 1100, height: 500))   // 200: 5 cols × 5 rows too tall
    #expect(small.card.width < 200 && small.size.height <= 500 && small.size.width <= 1100)
}

@Test func gridScrollsOnlyWhen120Overflows() {
    let g = SwitcherGrid(count: 40, max: CGSize(width: 700, height: 300))
    #expect(g.card.width == 120 && g.visibleRows < g.rows && g.size.height <= 300)
    #expect(g.scroll(keeping: 0, from: 0) == 0)
    let last = 39
    let s = g.scroll(keeping: last, from: 0)
    #expect(s == g.rows - g.visibleRows)
    #expect(g.frame(last, scroll: s).maxY <= g.size.height)
    #expect(g.scroll(keeping: 0, from: s) == 0)                               // wrap back to the top
}

@Test func gridHitTestAndEmptyState() {
    let g = SwitcherGrid(count: 5, max: big)
    #expect(g.index(at: CGPoint(x: 20, y: 20), scroll: 0, count: 5) == 0)
    #expect(g.index(at: CGPoint(x: 16 + 212 + 5, y: 20), scroll: 0, count: 5) == 1)
    #expect(g.index(at: CGPoint(x: 16 + 205, y: 20), scroll: 0, count: 5) == nil)   // in the gap
    #expect(g.index(at: CGPoint(x: 5, y: 5), scroll: 0, count: 5) == nil)
    #expect(SwitcherGrid(count: 0, max: big).size == SwitcherGrid.emptySize)
}

@Test func aspectFitCentres() {
    let r = SwitcherGrid.aspectFit(CGSize(width: 1000, height: 1000), in: CGRect(x: 6, y: 6, width: 188, height: 118))
    #expect(r == CGRect(x: 41, y: 6, width: 118, height: 118))
    #expect(SwitcherGrid.aspectFit(.zero, in: CGRect(x: 0, y: 0, width: 10, height: 10)) == CGRect(x: 0, y: 0, width: 10, height: 10))
}

// Two displays side by side (CG coords): 2320×1305 primary, 1512×982 to its right, top-aligned at y=170.
private let screens = [CGRect(x: 0, y: 0, width: 2320, height: 1305), CGRect(x: 2320, y: 170, width: 1512, height: 982)]

@Test func currentDisplayFollowsMouseThenFrontWindow() {
    let frontOn1 = CGRect(x: 2400, y: 300, width: 800, height: 500)
    #expect(SwitcherDisplay.current(front: frontOn1, mouse: CGPoint(x: 10, y: 10), screens: screens) == 0)       // mouse wins
    #expect(SwitcherDisplay.current(front: .init(x: 100, y: 100, width: 500, height: 400), mouse: CGPoint(x: 3000, y: 600), screens: screens) == 1)
    #expect(SwitcherDisplay.current(front: frontOn1, mouse: CGPoint(x: 1000, y: 2000), screens: screens) == 1)   // mouse off every screen → front window
    #expect(SwitcherDisplay.current(front: nil, mouse: CGPoint(x: 3000, y: 600), screens: screens) == 1)
    #expect(SwitcherDisplay.current(front: nil, mouse: CGPoint(x: 10, y: 10), screens: screens) == 0)
    #expect(SwitcherDisplay.current(front: nil, mouse: CGPoint(x: 5000, y: 600), screens: screens) == 1)   // off every screen → nearest
}

@Test func windowBelongsToDisplayHoldingItsCentre() {
    #expect(SwitcherDisplay.isOn(CGRect(x: 2000, y: 100, width: 800, height: 400), display: 1, screens: screens))    // centre x 2400
    #expect(!SwitcherDisplay.isOn(CGRect(x: 1800, y: 100, width: 800, height: 400), display: 1, screens: screens))   // centre x 2200
    #expect(SwitcherDisplay.isOn(CGRect(x: 4000, y: 2000, width: 300, height: 300), display: 1, screens: screens))   // last frame off-screen → nearest
    #expect(SwitcherDisplay.isOn(CGRect(x: 100, y: 100, width: 300, height: 300), display: 0, screens: screens))
}

@Test func stableOrderIgnoresFocusChanges() {
    var o = StableOrder()
    let first: [UInt32] = [10, 20, 30]                      // MRU when first seen: 10 focused
    #expect(o.order(first).map { first[$0] } == [10, 20, 30])
    let afterSwitch: [UInt32] = [20, 10, 30]                // 20 got focus: MRU changed
    #expect(o.order(afterSwitch).map { afterSwitch[$0] } == [10, 20, 30])
    let newWindow: [UInt32] = [40, 30, 20]                  // 40 opened (front), 10 closed
    #expect(o.order(newWindow).map { newWindow[$0] } == [20, 30, 40])
    let back: [UInt32] = [10, 40, 20, 30]                   // a minimised one (10) listed again keeps its place
    #expect(o.order(back).map { back[$0] } == [10, 20, 30, 40])
}

@Test func switcherPopupDropsUntitledInsideTitledSameApp() {
    let main = CGRect(x: 32, y: 62, width: 2256, height: 1211)       // Edge window
    let flyout = CGRect(x: 1869, y: 158, width: 375, height: 171)    // its toolbar flyout (real values)
    #expect(SwitcherPopup.keep([(1, true, main), (1, false, flyout)]) == [true, false])
    #expect(SwitcherPopup.keep([(1, true, main), (2, false, flyout)]) == [true, true])    // other app's window
    #expect(SwitcherPopup.keep([(1, false, main), (1, false, flyout)]) == [true, true])   // no titles (no Screen Recording)
    #expect(SwitcherPopup.keep([(1, true, flyout), (1, false, main)]) == [true, true])    // untitled but not inside
}

@Test func switcherStepWrapsOrClamps() {
    #expect(SwitcherStep.next(2, count: 3, forward: true, wrap: true) == 0)
    #expect(SwitcherStep.next(0, count: 3, forward: false, wrap: true) == 2)
    #expect(SwitcherStep.next(2, count: 3, forward: true, wrap: false) == 2)    // stops at the last
    #expect(SwitcherStep.next(0, count: 3, forward: false, wrap: false) == 0)   // stops at the first
    #expect(SwitcherStep.next(1, count: 3, forward: true, wrap: false) == 2)
    #expect(SwitcherStep.next(0, count: 0, forward: true, wrap: false) == 0)
}

@Test func mruPutsPreviousAppBeforeSameAppSibling() {
    // Edge popup (1) just focused from Claude (3); activating Edge raised its main window (2) above Claude.
    let z: [(id: UInt32, pid: Int32)] = [(1, 10), (2, 10), (3, 20)]
    #expect(SwitcherMRU.order(z, seen: [1: 3, 3: 2, 2: 1]) == [0, 2, 1])
    // Never seen: plain z-order.
    #expect(SwitcherMRU.order(z, seen: [:]) == [0, 1, 2])
    // Within one app z-order wins over a stale tick: C (front) > B (unseen) > A (seen earlier).
    let same: [(id: UInt32, pid: Int32)] = [(7, 10), (6, 10), (5, 10), (9, 20)]
    #expect(SwitcherMRU.order(same, seen: [7: 9, 5: 4, 9: 3]) == [0, 1, 2, 3])
}
