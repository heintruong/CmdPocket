import AppKit
import CmdPocketKit
import Combine

/// One per feature module (ARCHITECTURE §3). Instances are tiny; heavy state is created in `start()`.
protocol Module: AnyObject {
    var id: ModuleID { get }
    /// Main thread. Install the observers/taps this module needs.
    func start()
    /// Main thread. Remove everything, release memory.
    func stop()
    /// On `action.queue`. `event` is a copy of the triggering key event (nil when run from the UI).
    func handle(_ action: Action, event: CGEvent?)
}

extension ModuleID {
    var settingsKey: String { "module.\(rawValue)" }
}

/// UserDefaults keys and defaults (ARCHITECTURE §3). Keep-awake on/off is never persisted.
enum Settings {
    static let d = UserDefaults.standard

    static func register() {
        var defaults: [String: Any] = [
            "windows.displayMove": "keepSize",
            "windows.cascadePeek": 48.0,
            "windows.cascadePeekY": 48.0,
            "windows.cascadeMaxWidth": Double(Geometry.clusterMaxSize.width),
            "windows.cascadeMaxHeight": Double(Geometry.clusterMaxSize.height),
            "altTab.replaceCmdTab": false,
            "altTab.swipe": false,
            "altTab.currentDisplayOnly": false,
            "screenshot.retina": false,
            "diag.log": true,
        ]
        for m in ModuleID.allCases { defaults[m.settingsKey] = true }
        d.register(defaults: defaults)
    }

    static var overrides: [String: String] { d.dictionary(forKey: "hotkeys") as? [String: String] ?? [:] }
    static var bindings: [Action: Hotkey] { HotkeyTable.bindings(overrides: overrides) }
    static func isOn(_ m: ModuleID) -> Bool { d.bool(forKey: m.settingsKey) }

    /// Cascade cluster (SPEC 4.2), clamped to the Settings bounds; read on every cascade/reflow.
    static var cascadePeek: CGFloat { clamped("windows.cascadePeek", peekRange) }
    static var cascadePeekY: CGFloat { clamped("windows.cascadePeekY", peekRange) }
    static var cascadeMaxSize: CGSize {
        CGSize(width: clamped("windows.cascadeMaxWidth", maxWidthRange), height: clamped("windows.cascadeMaxHeight", maxHeightRange))
    }
    static let peekRange = 24.0...200, maxWidthRange = 640.0...3840, maxHeightRange = 400.0...2400
    private static func clamped(_ key: String, _ r: ClosedRange<Double>) -> CGFloat {
        CGFloat(min(max(d.double(forKey: key), r.lowerBound), r.upperBound))
    }
}

/// Owns the module instances; on launch and every settings change it starts/stops modules and
/// publishes a new tap snapshot (which starts/stops the tap).
final class ModuleRegistry {
    static let shared = ModuleRegistry()

    let modules: [ModuleID: Module] = Dictionary(uniqueKeysWithValues: ([
        WindowsModule(), AltTabModule(), FinderModule(), ScreenshotModule(), KeepAwakeModule(), OTPModule(),
    ] as [Module]).map { ($0.id, $0) })
    private(set) var running: Set<ModuleID> = []

    /// The settings `apply()` depends on; any other defaults write (AppKit's own, other keys) is a no-op.
    private struct Applied: Equatable { let enabled: Set<ModuleID>, overrides: [String: String], replaceCmdTab: Bool, swipe: Bool, log: Bool }
    private var applied: Applied?

    func apply() {
        let enabled = Set(ModuleID.allCases.filter(Settings.isOn))
        let now = Applied(enabled: enabled, overrides: Settings.overrides,
                          replaceCmdTab: Settings.d.bool(forKey: "altTab.replaceCmdTab"), swipe: Settings.d.bool(forKey: "altTab.swipe"),
                          log: Settings.d.bool(forKey: "diag.log"))
        // Same settings and the tap already up (or not wanted) → nothing to do. A missing tap is retried (permission grant).
        guard now != applied || (!EventTap.shared.isRunning && !enabled.isEmpty) else { return }
        applied = now
        Log.on = now.log
        for id in running.subtracting(enabled) { modules[id]!.stop() }
        for id in enabled.subtracting(running) { modules[id]!.start() }
        running = enabled
        (modules[.altTab] as! AltTabModule).setSwipe(enabled.contains(.altTab) && now.swipe)   // gesture tap only while on
        let table = HotkeyTable.build(enabled: enabled, bindings: HotkeyTable.bindings(overrides: now.overrides),
                                      replaceCmdTab: now.replaceCmdTab)
        EventTap.shared.publish(TapSnapshot(table: table, modules: modules.filter { enabled.contains($0.key) }))
        let tap = EventTap.shared.isRunning
        if AppModel.shared.tapRunning != tap { AppModel.shared.tapRunning = tap }
    }

    func stopAll() {
        if running.contains(.keepAwake) { keepAwake.quit() }
        for id in running { modules[id]!.stop() }
        running = []
    }

    /// Runs an action from the UI (menu rows) exactly like the tap would.
    func run(_ action: Action) {
        guard running.contains(action.module), let m = modules[action.module] else { return }
        (action.queue == .main ? DispatchQueue.main : AX.queue).async { m.handle(action, event: nil) }
    }

    var keepAwake: KeepAwakeModule { modules[.keepAwake] as! KeepAwakeModule }
    var otp: OTPModule { modules[.otp] as! OTPModule }
}

/// Runtime UI state (settings themselves are read via @AppStorage). Main thread only.
final class AppModel: ObservableObject {
    static let shared = AppModel()

    // Read by refreshPermissions() before any UI shows them; not at launch (TCC round trips).
    @Published var accessibility = false
    @Published var screenRecording = false
    @Published var tapRunning = false
    @Published var welcome = false
    @Published var displayAwake = false { didSet { MenuBar.shared.updateIcon() } }
    @Published var lidClosed = false { didSet { MenuBar.shared.updateIcon(); ModuleRegistry.shared.keepAwake.watchLid(lidClosed) } }
    @Published var lidState = LidState.notRegistered
    @Published var lidError: String?          // why registering the helper failed (shown in the error row)

    /// Re-read permissions (menu open, Settings open, app activation — never polled) and retry the tap.
    func refreshPermissions() {
        let ax = Permissions.accessibility, sr = Permissions.screenRecording
        if accessibility != ax { accessibility = ax }
        if screenRecording != sr { screenRecording = sr }
        if ax && !EventTap.shared.isRunning { ModuleRegistry.shared.apply() }
        if ModuleRegistry.shared.running.contains(.keepAwake) { ModuleRegistry.shared.keepAwake.refreshLid() }
    }

    var keepingAwake: Bool { displayAwake || lidClosed }
}
