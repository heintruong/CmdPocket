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
            "altTab.replaceCmdTab": true,
            "altTab.swipe": false,
            "screenshot.retina": false,
            "keepAwake.minutes": 0,
            "diag.log": true,
        ]
        for m in ModuleID.allCases { defaults[m.settingsKey] = true }
        d.register(defaults: defaults)
    }

    static var overrides: [String: String] { d.dictionary(forKey: "hotkeys") as? [String: String] ?? [:] }
    static var bindings: [Action: Hotkey] { HotkeyTable.bindings(overrides: overrides) }
    static func isOn(_ m: ModuleID) -> Bool { d.bool(forKey: m.settingsKey) }
}

/// Owns the module instances; on launch and every settings change it starts/stops modules and
/// publishes a new tap snapshot (which starts/stops the tap).
final class ModuleRegistry {
    static let shared = ModuleRegistry()

    let modules: [ModuleID: Module] = Dictionary(uniqueKeysWithValues: ([
        WindowsModule(), AltTabModule(), FinderModule(), ScreenshotModule(), KeepAwakeModule(),
    ] as [Module]).map { ($0.id, $0) })
    private(set) var running: Set<ModuleID> = []

    func apply() {
        Log.on = Settings.d.bool(forKey: "diag.log")
        let enabled = Set(ModuleID.allCases.filter(Settings.isOn))
        for id in running.subtracting(enabled) { modules[id]!.stop() }
        for id in enabled.subtracting(running) { modules[id]!.start() }
        running = enabled
        let table = HotkeyTable.build(enabled: enabled, bindings: Settings.bindings,
                                      replaceCmdTab: Settings.d.bool(forKey: "altTab.replaceCmdTab"))
        EventTap.shared.publish(TapSnapshot(table: table, modules: modules.filter { enabled.contains($0.key) }))
        AppModel.shared.tapRunning = EventTap.shared.isRunning
    }

    func stopAll() {
        for id in running { modules[id]!.stop() }
        running = []
    }

    /// Runs an action from the UI (popover buttons) exactly like the tap would.
    func run(_ action: Action) {
        guard running.contains(action.module), let m = modules[action.module] else { return }
        (action.queue == .main ? DispatchQueue.main : AX.queue).async { m.handle(action, event: nil) }
    }

    var keepAwake: KeepAwakeModule { modules[.keepAwake] as! KeepAwakeModule }
}

/// Runtime UI state (settings themselves are read via @AppStorage). Main thread only.
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published var accessibility = Permissions.accessibility
    @Published var screenRecording = Permissions.screenRecording
    @Published var tapRunning = false
    @Published var welcome = false
    @Published var displayAwake = false { didSet { MenuBar.shared.updateIcon() } }
    @Published var displayAwakeUntil: Date?
    @Published var lidClosed = false { didSet { MenuBar.shared.updateIcon() } }
    @Published var finderCutCount = 0

    /// Re-read permissions (popover open, Settings open, app activation — never polled) and retry the tap.
    func refreshPermissions() {
        let ax = Permissions.accessibility, sr = Permissions.screenRecording
        if accessibility != ax { accessibility = ax }
        if screenRecording != sr { screenRecording = sr }
        if ax && !EventTap.shared.isRunning { ModuleRegistry.shared.apply() }
    }

    var keepingAwake: Bool { displayAwake || lidClosed }
}
