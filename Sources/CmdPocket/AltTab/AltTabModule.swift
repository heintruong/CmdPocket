import AppKit
import CmdPocketKit

// Stub: filled in by the module engineer (ARCHITECTURE §7).
final class AltTabModule: Module {
    let id = ModuleID.altTab
    func start() {}
    func stop() {}
    func handle(_ action: Action, event: CGEvent?) {}
    /// Hold-session keys from the tap (main thread).
    func session(_ key: SessionKey) {}
}
