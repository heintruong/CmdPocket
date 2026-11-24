import Testing
@testable import CmdPocketKit

@Test func cutNeedsPasteboardChangeAndFiles() {
    #expect(FinderCut(before: 5, after: 5, paths: ["/a"]) == nil)   // Finder copied nothing (no selection)
    #expect(FinderCut(before: 5, after: 6, paths: []) == nil)       // something, but not files
    let c = FinderCut(before: 5, after: 6, paths: ["/a", "/b", "/c"])
    #expect(c?.count == 3 && c?.changeCount == 6)
}

@Test func cutInvalidatedByAnyLaterCopy() {
    let c = FinderCut(before: 1, after: 2, paths: ["/a"])!
    #expect(c.isValid(changeCount: 2))
    #expect(!c.isValid(changeCount: 3))
}

@Test func parentsAreDistinctSourceDirectories() {
    let c = FinderCut(before: 0, after: 1, paths: ["/s/a", "/s/b", "/t/dir", "/x"])!
    #expect(c.parents == ["/s", "/t", "/"])
}

@Test func pasteConfirmedOnlyWhenItemsLeaveTheSource() {
    let c = FinderCut(before: 0, after: 1, paths: ["/s/a", "/s/b", "/s/c"])!
    let all: Set<String> = ["/s/a", "/s/b", "/s/c"]
    // Nothing moved yet (moving, or a collision dialog is open): keep waiting; settled = nothing moved.
    #expect(c.paste(exists: all.contains, final: false) == .pending)
    #expect(c.paste(exists: all.contains, final: true) == .unmoved)
    // Part-way through: wait; settled (timeout / newer paste) = partial, keep only what's still there.
    let one: Set<String> = ["/s/c"]
    #expect(c.paste(exists: one.contains, final: false) == .pending)
    #expect(c.paste(exists: one.contains, final: true) == .partial(moved: 2, left: ["/s/c"]))
    // All gone: moved, whether or not we were still waiting.
    #expect(c.paste(exists: { _ in false }, final: false) == .moved(3))
    #expect(c.paste(exists: { _ in false }, final: true) == .moved(3))
}

@Test func textInputRoles() {
    #expect(FinderCut.isTextInput(role: "AXTextField", subrole: nil))           // rename editor
    #expect(FinderCut.isTextInput(role: "AXTextField", subrole: "AXSearchField"))
    #expect(FinderCut.isTextInput(role: "AXTextArea", subrole: nil))
    #expect(FinderCut.isTextInput(role: "AXComboBox", subrole: nil))
    #expect(!FinderCut.isTextInput(role: "AXOutline", subrole: nil))            // list view with selection
    #expect(!FinderCut.isTextInput(role: "AXList", subrole: nil))
    #expect(!FinderCut.isTextInput(role: nil, subrole: nil))
}
