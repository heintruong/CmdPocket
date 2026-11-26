import AppKit
import CmdPocketKit

/// SPEC 4.5: the last cascade that produced a portrait column, kept while it is intact so the column/cluster
/// split can be changed with ⌃⌥= / ⌃⌥- or by dragging the column's edge. AX.queue only.
/// Cost: one AXObserver per column app (none on cluster windows), its source on the main run loop; a one-shot
/// timer only while a column window is being resized. Nothing at idle, nothing without a live layout.
final class Live {
    struct Win { let w: AXUIElement; let pid: pid_t; let key: UInt }
    let wins: [Win]                 // cascade order (front → back)
    let portrait: [Bool]            // column membership, fixed for the layout's life
    let v: CGRect                   // visible frame of the layout's display
    let side: ColumnSide            // edge the column hugs
    let backward: Bool
    var laid: [CGRect] = []         // frames we laid out; the actual frames once our slides are over
    var quietUntil: UInt64 = 0      // until then the windows are still moving because of us
    var gen = 0
    var observers: [pid_t: AXObserver] = [:]
    var drag: (index: Int, timer: DispatchSourceTimer)?   // a column window is being resized by the user

    init(wins: [Win], portrait: [Bool], v: CGRect, side: ColumnSide, backward: Bool) {
        (self.wins, self.portrait, self.v, self.side, self.backward) = (wins, portrait, v, side, backward)
    }

    var column: [Int] { wins.indices.filter { portrait[$0] } }
    /// Width of the column: its windows stand side by side, so the sum of their widths (wherever they are mid-slide).
    var columnWidth: CGFloat { column.reduce(0) { $0 + laid[$1].width } }
}

extension WindowsModule {
    private static var now: UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }

    private static let notes = [kAXResizedNotification, kAXMovedNotification, kAXUIElementDestroyedNotification]
    /// Settle delay after the last resize notification.
    private static let debounce = DispatchTimeInterval.milliseconds(180)

    func goLive(_ l: Live, _ frames: [CGRect]) {
        live = l
        laidOut(l, frames)
        let me = Unmanaged.passUnretained(self).toOpaque()    // the module lives as long as the app
        for i in l.column {
            let x = l.wins[i]
            if l.observers[x.pid] == nil {
                var o: AXObserver?
                guard AXObserverCreate(x.pid, { _, element, note, refcon in
                    // Main run loop: hop straight to AX.queue.
                    let m = Unmanaged<WindowsModule>.fromOpaque(refcon!).takeUnretainedValue()
                    let n = note as String
                    AX.queue.async { m.columnEvent(element, n) }
                }, &o) == .success, let o else { continue }
                CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .commonModes)
                l.observers[x.pid] = o
            }
            for n in Self.notes { AXObserverAddNotification(l.observers[x.pid]!, x.w, n as CFString, me) }
        }
        Log.write("cascade.live on column=\(l.column.count) cluster=\(l.wins.count - l.column.count) observers=\(l.observers.count)")
    }

    func endLive(_ reason: String) {
        guard let l = live else { return }
        live = nil
        l.drag?.timer.cancel()
        for i in l.column {
            guard let o = l.observers[l.wins[i].pid] else { continue }
            for n in Self.notes { AXObserverRemoveNotification(o, l.wins[i].w, n as CFString) }
        }
        for o in l.observers.values { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .commonModes) }
        Log.write("cascade.live off reason=\(reason)")
    }

    /// A column window moved/resized/closed. Our own slides are ignored (quiet window, then frame == laid).
    /// While the user resizes: only re-arm the settle timer — never touch the window being dragged.
    func columnEvent(_ element: AXUIElement, _ note: String) {
        guard let l = live, let i = l.column.first(where: { CFEqual(l.wins[$0].w, element) }) else { return }
        if note == kAXUIElementDestroyedNotification { return endLive("columnClosed") }
        guard Self.now >= l.quietUntil, let f = AX.frame(element), !f.isClose(to: l.laid[i], tolerance: 2) else { return }
        if let d = l.drag {
            l.drag!.index = i
            d.timer.schedule(deadline: .now() + Self.debounce, leeway: .milliseconds(10))
            return
        }
        guard intact(l) else { return endLive("clusterMoved") }
        let t = DispatchSource.makeTimerSource(queue: AX.queue)
        t.setEventHandler { [weak self, weak l] in
            guard let self, let l, self.live === l else { return }
            self.dragSettled(l)
        }
        t.schedule(deadline: .now() + Self.debounce, leeway: .milliseconds(10))
        t.resume()
        l.drag = (i, t)
        Log.write("cascade.drag start w=\(Int(f.width))")
    }

    /// The resize went quiet and the button is up: the dragged window's width change goes to the column.
    private func dragSettled(_ l: Live) {
        guard let (i, t) = l.drag else { return }
        if CGEventSource.buttonState(.combinedSessionState, button: .left) {   // still holding: wait, don't fight
            return t.schedule(deadline: .now() + Self.debounce, leeway: .milliseconds(10))
        }
        t.cancel()
        l.drag = nil
        guard let f = AX.frame(l.wins[i].w) else { return endLive("columnClosed") }
        guard l.v.contains(CGPoint(x: f.midX, y: f.midY)) else { return endLive("columnOtherDisplay") }
        // Same width = moved by its title bar or only its height changed: the user is doing something else.
        guard abs(f.width - l.laid[i].width) > 2 else { return endLive("columnMoved") }
        let column = l.columnWidth + f.width - l.laid[i].width
        l.laid[i] = f                                  // re-flow from where the user left it
        reflow(l, ratio: Geometry.columnRatio(fromColumnWidth: column, in: l.v), src: "drag")
    }

    /// ⌃⌥= / ⌃⌥-: one step from the column's real width (read now: an app may have refused a width or resized itself).
    /// No live layout (no column, or it changed) → nothing.
    func stepColumn(wider: Bool) {
        guard let l = live else { return Log.write("cascade.ratio skip reason=noLayout") }
        guard l.drag == nil else { return Log.write("cascade.ratio skip reason=dragging") }
        guard intact(l) else { return endLive("changed") }
        for i in l.column { if let s = AX.size(l.wins[i].w) { l.laid[i].size = s } }
        reflow(l, ratio: Geometry.stepColumnRatio(Geometry.columnRatio(fromColumnWidth: l.columnWidth, in: l.v), wider: wider),
               src: wider ? "wider" : "narrower")
    }

    /// Column to `ratio` as far as its apps allow (`fitColumn`), cluster re-cascaded beside it, the ratio the column
    /// really got persisted. ≤ 3 windows changing size: sizes animate with the positions (the cluster grows/shrinks with
    /// the column instead of jumping); more: size once, slide positions (4.3). Measured in docs/PERF.md: a size step
    /// costs the app a relayout, 3 per tick stay under the 16 ms tick on Chrome, 4 don't.
    func reflow(_ l: Live, ratio asked: Double, src: String) {
        let t0 = Self.now
        let (ratio, targets) = fitColumn(l.wins.map(\.w), &l.laid, portrait: l.portrait, v: l.v, side: l.side,
                                         backward: l.backward, ratio: asked)
        Settings.d.set(ratio, forKey: "windows.cascadeRatio")
        let resizing = l.wins.indices.filter {
            abs(targets[$0].width - l.laid[$0].width) > 1 || abs(targets[$0].height - l.laid[$0].height) > 1
        }.count
        var moved = 0
        for (i, x) in l.wins.enumerated() where !targets[i].isClose(to: l.laid[i], tolerance: 1) {
            settling[x.key] = nil
            slide.run(x.w, key: x.key, pid: x.pid, from: l.laid[i], to: targets[i], resize: resizing <= 3)
            moved += 1
        }
        laidOut(l, targets)
        Log.write("cascade.ratio r=\(String(format: "%.3f", ratio)) asked=\(String(format: "%.3f", asked)) src=\(src) column_w=\(Int(l.columnWidth)) moved=\(moved) resizing=\(resizing) ax_ms=\(ms(Self.now &- t0))")
    }

    /// SPEC 4.5 clamp: lays `frames` out with `ratio`. Column windows that shrink get their size at once and are read back
    /// (an app refuses a width below its minimum, as for a mouse drag; no AX attribute exposes it): the ratio widens to
    /// fit (`Geometry.adoptColumnRatio`), so the cluster goes beside the column's real edge and the stored ratio is never
    /// narrower than the column. Those windows then take their final frame (a narrower column snaps, nothing to slide
    /// under); `frames` record it. A ⌃⌥- at the minimum ends up with nothing changed. Growing windows aren't read
    /// back: a width above an app's maximum is not something a column hits.
    func fitColumn(_ ws: [AXUIElement], _ frames: inout [CGRect], portrait: [Bool], v: CGRect, side: ColumnSide,
                   backward: Bool, ratio asked: Double) -> (ratio: Double, targets: [CGRect]) {
        func lay(_ r: Double) -> [CGRect] {
            Geometry.cascade(frames, in: v, backward: backward, ratio: r, portrait: portrait, side: side, peek: Settings.cascadePeek)
        }
        var t = lay(asked)
        let shrinking = frames.indices.filter { portrait[$0] && t[$0].width < frames[$0].width - 1 }
        for i in shrinking {
            AX.setSize(ws[i], t[i].size)
            if let s = AX.size(ws[i]) { frames[i].size = s }
        }
        let ratio = Geometry.adoptColumnRatio(asked, widths: frames.indices.filter { portrait[$0] }.map {
            shrinking.contains($0) ? frames[$0].width : t[$0].width
        }, in: v)
        if ratio != Geometry.clampColumnRatio(asked) { t = lay(ratio) }
        for i in shrinking where !frames[i].isClose(to: t[i], tolerance: 1) {
            if abs(frames[i].width - t[i].width) > 1 { AX.setSize(ws[i], t[i].size) }
            AX.setPosition(ws[i], t[i].origin)
            frames[i] = t[i]
        }
        return (ratio, t)
    }

    /// Lazy liveness: the cluster windows are still where we laid them (3 pt) and the column is on the same display.
    func intact(_ l: Live) -> Bool {
        if Self.now < l.quietUntil { return true }      // our own slides are still running
        return l.wins.indices.allSatisfy { i in
            guard let f = AX.frame(l.wins[i].w) else { return false }
            return l.portrait[i] ? l.v.contains(CGPoint(x: f.midX, y: f.midY)) : f.isClose(to: l.laid[i], tolerance: 3)
        }
    }

    /// Records `frames` as laid out. Once the slides are over, the actual frames become the reference
    /// (apps round sizes, e.g. Terminal's character grid), read once per window.
    private func laidOut(_ l: Live, _ frames: [CGRect]) {
        l.laid = frames
        l.gen += 1
        let g = l.gen, quiet = Geometry.slideDuration + 0.15
        l.quietUntil = Self.now + UInt64(quiet * 1e9)
        remember(l)
        AX.queue.asyncAfter(deadline: .now() + quiet) { [weak self, weak l] in
            guard let self, let l, self.live === l, l.gen == g else { return }
            for i in l.wins.indices { if let f = AX.frame(l.wins[i].w) { l.laid[i] = f } }
            self.remember(l)
        }
    }

    /// A cascade without a column: every window is remembered as cluster for the next cascade's roles (diagonal cluster
    /// windows are never full height, so this is a safety net, not a fix), then, once our slides are over, at its actual
    /// frame (apps round sizes). One AX read per window, once.
    func rememberCluster(_ ws: [AXUIElement], _ keys: [UInt], _ frames: [CGRect]) {
        lastLaid = Dictionary(zip(keys, frames.map { ($0, false) }), uniquingKeysWith: { a, _ in a })
        AX.queue.asyncAfter(deadline: .now() + Geometry.slideDuration + 0.15) { [weak self] in
            guard let self else { return }
            for (i, k) in keys.enumerated() where self.lastLaid[k]?.frame == frames[i] {   // not replaced by a newer cascade
                if let f = AX.frame(ws[i]) { self.lastLaid[k] = (f, false) }
            }
        }
    }

    private func remember(_ l: Live) {
        lastLaid = Dictionary(l.wins.indices.map { (l.wins[$0].key, (l.laid[$0], l.portrait[$0])) }, uniquingKeysWith: { a, _ in a })
    }
}
