import AppKit
import CmdPocketKit

// Stub: filled in by the module engineer (ARCHITECTURE §7).
final class KeepAwakeModule: Module {
    let id = ModuleID.keepAwake
    func start() {}
    func stop() {}
    func handle(_ action: Action, event: CGEvent?) {}
    // UI entry points; the stub only flips UI state.
    func setDisplayAwake(_ on: Bool) { AppModel.shared.displayAwake = on }
    func setLidClosed(_ on: Bool) { AppModel.shared.lidClosed = on }
}
