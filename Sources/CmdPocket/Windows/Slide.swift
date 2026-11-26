import AppKit
import CmdPocketKit

/// SPEC 4.3 slide: final size once, then position only, ~0.2 s ease-out cubic at ~60 fps.
/// AX.queue only. The timer exists only while something is sliding.
final class Slide {
    private struct Anim { let w: AXUIElement; let pid: pid_t; let from: CGPoint; let to: CGRect; let start: UInt64 }
    private var active: [UInt: Anim] = [:]
    private var timer: DispatchSourceTimer?

    /// Moves `w` to `to`, animated unless the move is < 8 pt or Reduce Motion is on.
    /// A running slide on the same window is replaced.
    // ponytail: AXEnhancedUserInterface is only toggled for jumps (AX.setFrame), not per tick; toggle around the
    // whole slide if an enhanced-UI app is seen easing each step.
    func run(_ w: AXUIElement, key: UInt, pid: pid_t, from: CGRect, to: CGRect) {
        cancel(key)
        guard Geometry.shouldSlide(from: from.origin, to: to.origin),
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        else { AX.setFrame(w, to, pid: pid); return }
        if from.size != to.size, AX.setSize(w, to.size) != .success { AX.setFrame(w, to, pid: pid); return }
        active[key] = Anim(w: w, pid: pid, from: from.origin, to: to, start: clock_gettime_nsec_np(CLOCK_UPTIME_RAW))
        if timer == nil {
            let t = DispatchSource.makeTimerSource(queue: AX.queue)
            t.schedule(deadline: .now() + .nanoseconds(16_666_667), repeating: .nanoseconds(16_666_667), leeway: .milliseconds(1))
            t.setEventHandler { [weak self] in self?.tick() }
            t.resume()
            timer = t
        }
    }

    func cancel(_ key: UInt) {
        guard active.removeValue(forKey: key) != nil else { return }
        stopIfIdle()
    }

    func cancelAll() {
        active.removeAll()
        stopIfIdle()
    }

    /// Time-based: a slow tick drops frames, never lengthens the slide.
    private func tick() {
        let elapsed = Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9
        for (k, a) in active {
            let t = elapsed - Double(a.start) / 1e9
            let err = AX.setPosition(a.w, Geometry.slidePosition(from: a.from, to: a.to.origin, elapsed: t))
            if err != .success {
                active[k] = nil
                Log.write("slide.jump err=\(err.rawValue)")
                AX.setFrame(a.w, a.to, pid: a.pid)  // unresponsive / refused → jump to the final frame
            } else if t >= Geometry.slideDuration {
                active[k] = nil
                // A grow set at the old position may have been clipped to the screen; fix it now that it fits.
                if let s = AX.size(a.w), abs(s.width - a.to.width) > 2 || abs(s.height - a.to.height) > 2 { AX.setSize(a.w, a.to.size) }
            }
        }
        stopIfIdle()
    }

    private func stopIfIdle() {
        guard active.isEmpty, let t = timer else { return }
        t.cancel()
        timer = nil
    }
}
