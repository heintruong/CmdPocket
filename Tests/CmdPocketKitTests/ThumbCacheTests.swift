import Testing
@testable import CmdPocketKit

@Test func thumbCacheDropsLeastRecentlyUsed() {
    var c = ThumbCache<String>(capacity: 2)
    c.insert(1, "a", at: 0)
    c.insert(2, "b", at: 0)
    c.insert(3, "c", at: 0)               // 1 is the oldest insert
    #expect(c.count == 2 && c[1] == nil && c[2] == "b" && c[3] == "c")
    c.use([2])                            // 3 is now the least recently used
    c.insert(4, "d", at: 0)
    #expect(c[3] == nil && c[2] == "b" && c[4] == "d")
}

@Test func thumbCacheKeepsTheFirstCardsOfALongSession() {
    var c = ThumbCache<Int>(capacity: 3)
    c.use([10, 11, 12, 13, 14])           // switcher order: 10 first (most recent)
    for id: UInt32 in [10, 11, 12, 13, 14] { c.insert(id, Int(id), at: 0) }   // captured in that order
    #expect(c.count == 3 && c[10] == 10 && c[11] == 11 && c[12] == 12 && c[13] == nil && c[14] == nil)
}

@Test func thumbCacheStaleness() {
    var c = ThumbCache<Int>(capacity: 4)
    c.insert(1, 1, at: 10)
    c.insert(2, 2, at: 12)
    #expect(c.stale([3, 2, 1], now: 12.5, maxAge: 1) == [3, 1])   // missing, or captured > 1 s ago; order kept
    c.insert(1, 1, at: 12.5)                                       // a refresh resets the age
    #expect(c.stale([1, 2], now: 13, maxAge: 1).isEmpty)
}

@Test func thumbCacheForgetsGoneWindows() {
    var c = ThumbCache<Int>(capacity: 4)
    for id: UInt32 in 1...3 { c.insert(id, Int(id), at: 0) }
    c.keep(only: [2, 9])
    #expect(c.count == 1 && c[2] == 2)
    c.remove(2)                           // capture failed
    #expect(c.count == 0 && c[2] == nil)
}
