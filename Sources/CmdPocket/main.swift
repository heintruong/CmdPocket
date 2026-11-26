import AppKit
import CmdPocketKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var sigterm: DispatchSourceSignal?
    #if DEBUG
    private var debugMenu: DispatchSourceSignal?
    #endif

    func applicationDidFinishLaunching(_ note: Notification) {
        Settings.register()
        AX.setGlobalTimeout()
        ModuleRegistry.shared.apply()  // module start()s + tap (logs "ready launch_ms=")
        MenuBar.shared.install()       // after the tap: the symbol image costs ~30 ms

        // Settings changes (in-process writes only) → restart modules / rebuild the table.
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
            ModuleRegistry.shared.apply()
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            AppModel.shared.refreshPermissions()
        }
        // Accessibility grant/revoke in System Settings → re-check live, without waiting for the popover. The system
        // posts this distributed notification when the trusted list changes; TCC settles a moment later. Zero idle cost.
        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.accessibility.api"), object: nil, queue: .main) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { AppModel.shared.refreshPermissions() }
        }

        // SIGTERM (build.sh's pkill) → normal terminate so modules clean up. kqueue-backed: zero idle cost.
        signal(SIGTERM, SIG_IGN)
        let s = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        s.setEventHandler { NSApp.terminate(nil) }
        s.resume()
        sigterm = s
        #if DEBUG
        signal(SIGUSR1, SIG_IGN)
        let u = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        u.setEventHandler { MenuBar.shared.debugOpen() }
        u.resume()
        debugMenu = u
        // `-debug.appearance NSAppearanceNameAqua|NSAppearanceNameDarkAqua`: check light/dark without touching the system.
        if let a = Settings.d.string(forKey: "debug.appearance") { NSApp.appearance = NSAppearance(named: .init(a)) }
        #endif

        // Lid-closed mode left on by a previous run (SPEC §8) → off. After ready; no-op unless our marker is set.
        DispatchQueue.main.async { ModuleRegistry.shared.keepAwake.cleanUpStaleLid() }

        if !Settings.d.bool(forKey: "general.launched") {
            Settings.d.set(true, forKey: "general.launched")
            AppModel.shared.welcome = true
            MenuBar.shared.show()
        }
    }

    /// Opened again (Finder, Spotlight, Launchpad) while running → Settings: the way in when the menu bar hides our icon.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        SettingsWindow.shared.show()
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        ModuleRegistry.shared.stopAll()
        return .terminateNow
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)  // LSUIElement in the bundle; also right when run as a bare binary
app.run()
