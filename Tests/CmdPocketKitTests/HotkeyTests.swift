import Testing
@testable import CmdPocketKit

private let ctrlOpt = Hotkey.control | Hotkey.option

@Test func defaultsMatchSpec() {
    let d = Dictionary(uniqueKeysWithValues: Action.allCases.map { ($0, $0.defaultHotkey.display) })
    #expect(d[.snapLeft] == "⌃⌥←" && d[.snapRight] == "⌃⌥→" && d[.snapTop] == "⌃⌥↑" && d[.snapBottom] == "⌃⌥↓")
    #expect(d[.maximize] == "⌃⌥↩" && d[.center] == "⌃⌥C" && d[.restore] == "⌃⌥⌫")
    #expect(d[.cornerTL] == "⌃⌥U" && d[.cornerTR] == "⌃⌥I" && d[.cornerBL] == "⌃⌥J" && d[.cornerBR] == "⌃⌥K")
    #expect(d[.nextDisplay] == "⌥⌘→" && d[.prevDisplay] == "⌥⌘←")
    #expect(d[.cascadeForward] == "⌃⌥[" && d[.cascadeBackward] == "⌃⌥]")
    #expect(d[.cascadeWider] == "⌃⌥=" && d[.cascadeNarrower] == "⌃⌥-")
    #expect(d[.swapUp] == "⌃⌥⇧↑" && d[.swapDown] == "⌃⌥⇧↓")
    #expect(d[.altTabCmd] == "⌘Tab" && d[.altTabOpt] == "⌥Tab")
    #expect(d[.finderCut] == "⌘X" && d[.finderPaste] == "⌘V" && d[.screenshot] == "⇧⌘1")
    #expect(Action.allCases.filter { $0.module == .windows }.count == 19)
    #expect(HotkeyTable.conflicts(HotkeyTable.bindings(overrides: [:])).isEmpty)
}

@Test func actionMetadata() {
    #expect(Action.snapLeft.queue == .ax && Action.finderCut.queue == .ax)
    #expect(Action.altTabCmd.queue == .main && Action.screenshot.queue == .main)
    #expect(Action.finderPaste.isFixed && Action.altTabOpt.isFixed && !Action.screenshot.isFixed)
}

@Test func normalisationDropsNonModifierBits() {
    // ⌃⌥← as delivered: control 0x40000 | option 0x80000 | numericPad 0x200000 | fn 0x800000 | caps 0x10000 | device bits
    let flags: UInt64 = 0x40000 | 0x80000 | 0x200000 | 0x800000 | 0x10000 | 0x21
    #expect(Hotkey(keyCode: 0x7B, flags: flags) == Hotkey(0x7B, ctrlOpt))
    #expect(Hotkey.mods(flags: 0x100000 | 0x20000) == Hotkey.command | Hotkey.shift)
}

@Test func encodingRoundTrip() {
    let hk = Hotkey(0x7B, ctrlOpt | Hotkey.shift)
    #expect(hk.encoded == "123:7")
    #expect(Hotkey(encoded: hk.encoded) == hk)
    #expect(Hotkey(encoded: "") == nil && Hotkey(encoded: "x:1") == nil && Hotkey(encoded: "1:16") == nil)
}

@Test func validity() {
    #expect(!Hotkey(0x00, Hotkey.shift).isValidShortcut)
    #expect(!Hotkey(0x00, 0).isValidShortcut)
    #expect(Hotkey(0x00, Hotkey.control).isValidShortcut)
    #expect(Hotkey(0x50, 0).isValidShortcut)  // F19 alone
}

@Test func overridesAndUnbound() {
    let b = HotkeyTable.bindings(overrides: ["snapLeft": "0:6", "maximize": "", "finderCut": "1:8", "bogus": "1:1"])
    #expect(b[.snapLeft] == Hotkey(0, ctrlOpt))
    #expect(b[.maximize] == nil)
    #expect(b[.finderCut] == Action.finderCut.defaultHotkey)  // fixed ignores overrides
}

@Test func tableOnlyHasEnabledModules() {
    let b = HotkeyTable.bindings(overrides: [:])
    let t = HotkeyTable.build(enabled: [.screenshot], bindings: b, replaceCmdTab: true)
    #expect(t == [Action.screenshot.defaultHotkey.tableKey: .screenshot])
    #expect(HotkeyTable.build(enabled: [.keepAwake], bindings: b, replaceCmdTab: true).isEmpty)
    #expect(HotkeyTable.build(enabled: Set(ModuleID.allCases), bindings: b, replaceCmdTab: true).count == 19 + 4 + 2 + 1)
}

@Test func altTabTriggersAndShiftVariant() {
    let b = HotkeyTable.bindings(overrides: [:])
    let on = HotkeyTable.build(enabled: [.altTab], bindings: b, replaceCmdTab: true)
    #expect(on[Hotkey(0x30, Hotkey.command).tableKey] == .altTabCmd)
    #expect(on[Hotkey(0x30, Hotkey.command | Hotkey.shift).tableKey] == .altTabCmd)
    #expect(on[Hotkey(0x30, Hotkey.option | Hotkey.shift).tableKey] == .altTabOpt)
    let off = HotkeyTable.build(enabled: [.altTab], bindings: b, replaceCmdTab: false)
    #expect(off[Hotkey(0x30, Hotkey.command).tableKey] == nil && off.count == 2)
}

@Test func ownerAndConflicts() {
    var b = HotkeyTable.bindings(overrides: [:])
    #expect(HotkeyTable.owner(of: Hotkey(0x08, ctrlOpt), in: b, except: .maximize) == .center)
    #expect(HotkeyTable.owner(of: Hotkey(0x08, ctrlOpt), in: b, except: .center) == nil)
    #expect(HotkeyTable.owner(of: Hotkey(0x30, Hotkey.command | Hotkey.shift), in: b) == .altTabCmd)
    b[.maximize] = Hotkey(0x08, ctrlOpt)
    let c = HotkeyTable.conflicts(b)
    #expect(c.count == 1 && c[0].0 == .maximize && c[0].1 == .center)
    // first in allCases order wins in the table
    #expect(HotkeyTable.build(enabled: [.windows], bindings: b, replaceCmdTab: true)[Hotkey(0x08, ctrlOpt).tableKey] == .maximize)
}

@Test func names() {
    #expect(Hotkey(0x50, 0).display == "F19")
    #expect(Hotkey(0x2C, 15).display == "⌃⌥⇧⌘/")
    #expect(Hotkey.keyName(0xFF) == "#255")
}
