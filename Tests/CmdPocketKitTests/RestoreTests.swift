import CoreGraphics
import Testing
@testable import CmdPocketKit

@Test func restoreKeepsFirstOriginalAndClears() {
    var s = RestoreStore<UInt32>()
    let original = CGRect(x: 100, y: 100, width: 800, height: 600)
    s.record(7, current: original)
    s.record(7, current: CGRect(x: 0, y: 0, width: 720, height: 900))   // second snap: original kept
    #expect(s.restore(7, visibles: [V]) == original)
    #expect(s.restore(7, visibles: [V]) == nil)                          // cleared on restore
    s.record(7, current: CGRect(x: 0, y: 0, width: 720, height: 900))   // next snap starts fresh
    #expect(s.restore(7, visibles: [V]) == CGRect(x: 0, y: 0, width: 720, height: 900))
}

@Test func restoreClampsOffscreenOriginal() {
    var s = RestoreStore<String>()
    s.record("w", current: CGRect(x: -3000, y: 100, width: 800, height: 600))   // its display was unplugged
    #expect(s.restore("w", visibles: [V]) == CGRect(x: 0, y: 100, width: 800, height: 600))
}

@Test func restoreKeysAreIndependent() {
    var s = RestoreStore<Int>()
    s.record(1, current: V)
    s.record(2, current: land)
    #expect(s.restore(2, visibles: [V]) == land)
    s.removeAll()
    #expect(s.restore(1, visibles: [V]) == nil)
}
