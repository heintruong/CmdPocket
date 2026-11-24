import AppKit
import CmdPocketKit

/// SPEC 4.5: the last cascade that produced a portrait column, kept while it is intact so the column/cluster
/// split can be changed with ⌃⌥= / ⌃⌥-. AX.queue only.
final class Live {
    struct Win { let w: AXUIElement; let pid: pid_t; let key: UInt }
    let wins: [Win]                 // cascade order (front → back)
    let portrait: [Bool]            // column membership, fixed for the layout's life
    let v: CGRect                   // visible frame of the layout's display
    let backward: Bool
    var ratio: Double?
    var laid: [CGRect] = []         // frames we laid out; the actual frames once our slides are over
    var quietUntil: UInt64 = 0      // until then the windows are still moving because of us
    var gen = 0

    init(wins: [Win], portrait: [Bool], v: CGRect, backward: Bool, ratio: Double?) {
        (self.wins, self.portrait, self.v, self.backward, self.ratio) = (wins, portrait, v, backward, ratio)
    }

    var column: [Int] { wins.indices.filter { portrait[$0] } }
}

extension WindowsModule {
    private static var now: UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }

    func goLive(_ l: Live, _ frames: [CGRect]) {
        live = l
        laidOut(l, frames)
        Log.write("cascade.live on column=\(l.column.count) cluster=\(l.wins.count - l.column.count)")
    }

    func endLive(_ reason: String) {
        guard live != nil else { return }
        live = nil
        Log.write("cascade.live off reason=\(reason)")
    }

    /// ⌃⌥= / ⌃⌥-: one step from the column's current width. No live layout (no column, or it changed) → nothing.
    func stepColumn(wider: Bool) {
        guard let l = live else { return Log.write("cascade.ratio skip reason=noLayout") }
        guard intact(l) else { return endLive("changed") }
        let width = l.v.maxX - l.column.map { l.laid[$0].minX }.min()!
        reflow(l, ratio: Geometry.stepColumnRatio(Geometry.columnRatio(fromColumnWidth: width, in: l.v), wider: wider),
               src: wider ? "wider" : "narrower")
    }

    /// Column to `ratio`, cluster re-cascaded beside it (size once, slide positions), `ratio` persisted.
    func reflow(_ l: Live, ratio: Double, src: String) {
        let t0 = Self.now
        l.ratio = ratio
        Settings.d.set(ratio, forKey: "windows.cascadeRatio")
        let targets = Geometry.cascade(l.laid, in: l.v, backward: l.backward, ratio: ratio, portrait: l.portrait)
        var moved = 0
        for (i, x) in l.wins.enumerated() where !targets[i].isClose(to: l.laid[i], tolerance: 1) {
            settling[x.key] = nil
            slide.run(x.w, key: x.key, pid: x.pid, from: l.laid[i], to: targets[i])
            moved += 1
        }
        laidOut(l, targets)
        Log.write("cascade.ratio r=\(String(format: "%.3f", ratio)) src=\(src) column_w=\(Int(l.v.width * CGFloat(Geometry.clampColumnRatio(ratio)))) moved=\(moved) ax_ms=\(ms(Self.now &- t0))")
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

    private func remember(_ l: Live) {
        lastLaid = Dictionary(l.wins.indices.map { (l.wins[$0].key, (l.laid[$0], l.portrait[$0])) }, uniquingKeysWith: { a, _ in a })
    }
}
