import AppKit
import CmdPocketKit

/// M3 (ARCHITECTURE §7): ⌘X marks Finder's selection as cut (Finder's own ⌘C), ⌘V moves it here (⌥⌘V).
/// The tap only routes ⌘X/⌘V here while Finder is frontmost. Everything runs on `AX.queue`.
/// A paste is confirmed by the sources leaving their folders (Finder may show a collision dialog, the user may
/// pick Dừng): kqueue sources on those folders + one one-shot timeout, only while a paste is unconfirmed.
final class FinderModule: Module {
    let id = ModuleID.finder
    private var cut: FinderCut?        // AX.queue only
    private var watched: FinderCut?    // the cut whose paste is being confirmed
    private var watchers: [DispatchSourceProtocol] = []

    func start() {}

    func stop() {
        AX.queue.async { self.unwatch(); self.cut = nil }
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
            return
        }
        if watched != nil { settle(final: true) }  // a newer paste ends the old confirmation (e.g. Dừng, then elsewhere)
        if let c = cut, c.isValid(changeCount: pb.changeCount) {
            EventTap.postKey(0x09, flags: [.maskCommand, .maskAlternate])  // ⌥⌘V = Move Item Here
            Log.write("finder paste n=\(c.count) paste_ms=\(EventTap.msSince(event))")
            watch(c)
        } else {
            cut = nil
            EventTap.postKey(code, flags: event.flags)
        }
    }

    /// Re-check on every change in a source folder; give up after 5 min (collision dialog left open, slow volume).
    private func watch(_ c: FinderCut) {
        watched = c
        for dir in c.parents {
            let fd = open(dir, O_EVTONLY)
            guard fd >= 0 else { continue }
            let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .delete, .rename], queue: AX.queue)
            s.setEventHandler { [weak self] in self?.settle(final: false) }
            s.setCancelHandler { close(fd) }
            s.resume()
            watchers.append(s)
        }
        let t = DispatchSource.makeTimerSource(queue: AX.queue)
        t.schedule(deadline: .now() + 300)
        t.setEventHandler { [weak self] in self?.settle(final: true) }
        t.resume()
        watchers.append(t)
        settle(final: false)  // a quick same-volume move may finish before the sources are armed
    }

    private func unwatch() {
        watchers.forEach { $0.cancel() }
        watchers = []
        watched = nil
    }

    private func settle(final: Bool) {
        guard let w = watched else { return }
        let result = w.paste(exists: { var st = stat(); return lstat($0, &st) == 0 }, final: final)
        if result == .pending { return }
        unwatch()
        let mine = cut == w  // a newer ⌘X or copy replaced it: report, but leave that alone
        switch result {
        case .moved(let n):
            if mine { cut = nil }
            Log.write("finder moved n=\(n)")
            show(pending: cut?.count ?? 0, "folder", String(format: L("Đã chuyển %d mục", "Moved %d items"), n))
        case .partial(let moved, let left):
            // Keep only what's still at the source: the pasteboard is what ⌥⌘V moves.
            if mine {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.writeObjects(left.map { NSURL(fileURLWithPath: $0) })
                cut = FinderCut(before: w.changeCount, after: pb.changeCount, paths: left)
            }
            Log.write("finder moved n=\(moved)/\(w.count)")
            show(pending: cut?.count ?? 0, "folder",
                 String(format: L("Đã chuyển %d/%d mục", "Moved %d of %d items"), moved, w.count))
        default:
            Log.write("finder paste unconfirmed n=\(w.count) final=\(final)")  // Dừng / error / timeout: cut kept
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
