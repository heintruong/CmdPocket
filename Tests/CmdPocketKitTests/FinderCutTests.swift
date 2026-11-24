import Testing
@testable import CmdPocketKit

@Test func cutNeedsPasteboardChangeAndFiles() {
    #expect(FinderCut(before: 5, after: 5, fileCount: 3) == nil)   // Finder copied nothing (no selection)
    #expect(FinderCut(before: 5, after: 6, fileCount: 0) == nil)   // something, but not files
    let c = FinderCut(before: 5, after: 6, fileCount: 3)
    #expect(c?.count == 3 && c?.changeCount == 6)
}

@Test func cutInvalidatedByAnyLaterCopy() {
    let c = FinderCut(before: 1, after: 2, fileCount: 1)!
    #expect(c.isValid(changeCount: 2))
    #expect(!c.isValid(changeCount: 3))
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
