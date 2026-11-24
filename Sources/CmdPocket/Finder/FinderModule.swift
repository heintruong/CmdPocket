import AppKit
import CmdPocketKit

/// M3 (ARCHITECTURE §7): ⌘X marks Finder's selection as cut (Finder's own ⌘C), ⌘V moves it here (⌥⌘V).
/// No observers: the tap only routes ⌘X/⌘V here while Finder is frontmost. Everything runs on `AX.queue`.
final class FinderModule: Module {
    let id = ModuleID.finder
    private var cut: FinderCut?  // AX.queue only

    func start() {}

    func stop() {
        AX.queue.async { self.cut = nil }
        AppModel.shared.finderCutCount = 0
    }

    func handle(_ action: Action, event: CGEvent?) {
        guard let event else { return }
        let code = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
        // Text editing (rename, search) or AX error → Finder gets the original key, unchanged.
        // ponytail: the re-post lands after keys typed during the AX query (≤100 ms); deciding needs AX, which the tap can't do.
        let finder = AXUIElementCreateApplication(EventTap.shared.frontmostPID)
        let focused = AX.attr(finder, kAXFocusedUIElementAttribute, as: AXUIElement.self)
        guard let focused, !FinderCut.isTextInput(role: AX.attr(focused, kAXRoleAttribute), subrole: AX.attr(focused, kAXSubroleAttribute)),
              // The tap's frontmost flag lags an app switch by a main-queue hop: ask Finder itself. Not frontmost →
              // the key goes, unchanged, to whichever app is.
              AX.attr(finder, kAXFrontmostAttribute, as: Bool.self) == true
        else { return EventTap.postKey(code, flags: event.flags) }

        let pb = NSPasteboard.general
        if action == .finderCut {
            let before = pb.changeCount
            EventTap.postKey(0x08, flags: .maskCommand)  // ⌘C
            // No pasteboard notification on macOS: short checks, only during this action. Blocking keeps a quick
            // ⌘V (queued behind us on AX.queue) after the cut is recorded.
            // ponytail: Finder copies in a few ms; 250 ms ceiling = nothing was selected.
            for _ in 0..<25 where pb.changeCount == before { usleep(10_000) }
            // Finder writes file-reference URLs (/.file/id=…): resolve to paths.
            let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [NSURL] ?? []
            cut = FinderCut(before: before, after: pb.changeCount, paths: urls.compactMap { $0.filePathURL?.path })
            guard let cut else { return Log.write("finder cut n=0 cut_ms=\(EventTap.msSince(event))") }
            Log.write("finder cut n=\(cut.count) cut_ms=\(EventTap.msSince(event))")
            show(pending: cut.count, "scissors", String(format: L("Đã cắt %d mục", "Cut %d items"), cut.count))
        } else if let c = cut, c.isValid(changeCount: pb.changeCount) {
            EventTap.postKey(0x09, flags: [.maskCommand, .maskAlternate])  // ⌥⌘V = Move Item Here
            cut = nil
            Log.write("finder paste n=\(c.count) paste_ms=\(EventTap.msSince(event))")
            show(pending: 0, "folder", String(format: L("Đã chuyển %d mục", "Moved %d items"), c.count))
        } else {
            cut = nil
            EventTap.postKey(code, flags: event.flags)
        }
    }

    private func show(pending: Int, _ symbol: String, _ text: String) {
        DispatchQueue.main.async {
            AppModel.shared.finderCutCount = pending
            Toast.show(symbol: symbol, text)
        }
    }

    /// Popover open: the pending count, dropped if anything else was copied since.
    func refreshPending() {
        AX.queue.async {
            if let c = self.cut, !c.isValid(changeCount: NSPasteboard.general.changeCount) { self.cut = nil }
            let n = self.cut?.count ?? 0
            DispatchQueue.main.async { if AppModel.shared.finderCutCount != n { AppModel.shared.finderCutCount = n } }
        }
    }
}
