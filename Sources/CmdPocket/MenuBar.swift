import AppKit
import CmdPocketKit
import Combine

/// Status item + its menu (UI §2): a real NSMenu, built when the item is clicked and dropped when it closes, so the
/// system gives material, placement, Esc/outside-click and ↑/↓/Return for free and nothing is alive while closed.
final class MenuBar: NSObject, NSMenuDelegate {
    static let shared = MenuBar()

    private var item: NSStatusItem?
    private var menu: NSMenu?
    private var refreshers: [() -> Void] = []   // per open: re-read state into the rows
    private var modelSub: AnyCancellable?
    private var pending: (() -> Void)?          // action row clicked: runs once the menu has closed
    fileprivate var openT0: TimeInterval = 0     // click time (systemUptime) for `menu open_ms`

    func install() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "CmdPocket"  // stable name: the ⌘-dragged position survives relaunches and rebuilds
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])   // open on press, like the system menus
        self.item = item
        updateIcon()
    }

    func updateIcon() {
        guard let button = item?.button else { return }
        let awake = AppModel.shared.keepingAwake
        let label = awake ? L("CmdPocket — đang giữ máy thức", "CmdPocket — keeping awake") : "CmdPocket"
        let image = NSImage(systemSymbolName: awake ? "command.circle.fill" : "command", accessibilityDescription: label)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
        image?.isTemplate = true
        button.image = image
        button.setAccessibilityLabel(label)
    }

    @objc private func clicked() { open(t0: NSApp.currentEvent?.timestamp ?? ProcessInfo.processInfo.systemUptime) }

    /// Programmatic open (first launch, capture without Screen Recording).
    func show() {
        guard menu == nil, let button = item?.button else { return }
        // Right after launch the status window isn't in the menu bar yet (0 high at 0,0, then below the screen, then at the
        // left edge, then sliding in) and a menu shown then lands in a corner: show once it is placed (first-launch menu).
        if let w = button.window, !Self.placed(w) {
            guard waitingForPlacement.isEmpty else { return }
            waitingForPlacement = [NSWindow.didMoveNotification, NSWindow.didResizeNotification].map {
                NotificationCenter.default.addObserver(forName: $0, object: w, queue: .main) { [weak self] _ in
                    guard let self, Self.placed(w) else { return }
                    self.waitingForPlacement.forEach(NotificationCenter.default.removeObserver)
                    self.waitingForPlacement = []
                    self.show()
                }
            }
            return
        }
        // Callers may be inside a main-queue block; tracking there would hold back every main-queue block (helper
        // replies, the deferred row action) until the menu closes. A run-loop block isn't a GCD block.
        let t0 = ProcessInfo.processInfo.systemUptime
        RunLoop.main.perform(inModes: [.default]) { self.open(t0: t0) }
    }

    private func open(t0: TimeInterval) {
        guard menu == nil else { return }
        openT0 = t0
        AppModel.shared.refreshPermissions()
        let m = build()
        menu = m
        // While tracking, the run loop is in event-tracking mode: model changes arrive through the main queue (common modes).
        modelSub = AppModel.shared.objectWillChange.sink { [weak self] in DispatchQueue.main.async { self?.refresh() } }
        if let item, let button = item.button, let w = button.window, Self.placed(w) {
            item.menu = m
            button.performClick(nil)   // shows the menu under the item; returns when it closes
        } else {
            // Item hidden by a full menu bar / the notch (only reachable via `debugOpen`): top right, under the menu bar.
            let f = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
            m.popUp(positioning: nil, at: NSPoint(x: f.maxX - Metrics.width - 8, y: f.maxY), in: nil)
        }
    }

    #if DEBUG
    /// `kill -USR1 <pid>` (main.swift): open the menu even when the menu bar hides the item.
    func debugOpen() { RunLoop.main.perform(inModes: [.default]) { self.open(t0: ProcessInfo.processInfo.systemUptime) } }
    #endif

    func menuDidClose(_ m: NSMenu) {
        item?.menu = nil
        menu = nil
        refreshers = []
        modelSub = nil
        AppModel.shared.welcome = false
        if let p = pending {
            pending = nil
            DispatchQueue.main.async(execute: p)   // after tracking: capture overlay / cascade aren't blocked by the menu
        }
    }

    /// The menu neither redraws view items on highlight changes nor sends their action on Return: track the highlight
    /// here and make the row first responder, so the Return the menu ignores reaches `MenuRow.keyDown`.
    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        // A click on a row makes the menu clear its highlight (nil) although the pointer is still there: keep that row lit.
        let mouse = NSEvent.mouseLocation
        for case let r as MenuRow in menu.items.map(\.view) {
            r.highlighted = item == nil ? r.highlighted && r.isUnder(mouse) : r === item?.view
            if r.highlighted { r.window?.makeFirstResponder(r) } else if r.window?.firstResponder === r { r.window?.makeFirstResponder(nil) }
        }
    }

    fileprivate func refresh() { refreshers.forEach { $0() } }

    /// Action row: close the menu first, act on the next main-loop turn.
    fileprivate func runAfterClose(_ action: @escaping () -> Void) {
        pending = action
        menu?.cancelTracking()
    }

    private var waitingForPlacement: [NSObjectProtocol] = []
    private static func placed(_ w: NSWindow) -> Bool {
        // ponytail: "placed" = off the left edge (the Apple menu lives there) and top flush with a screen's top (±1 pt,
        // the slide-in ends at maxY = screen top + 1 on macOS 27). Heuristic from observed frames; revisit if macOS changes.
        w.frame.height > 0 && w.frame.minX > 0 && NSScreen.screens.contains {
            $0.frame.minX < w.frame.midX && w.frame.midX < $0.frame.maxX && abs($0.frame.maxY - w.frame.maxY) <= 1
        }
    }

    // MARK: content (UI §2)

    private func build() -> NSMenu {
        let model = AppModel.shared, ka = ModuleRegistry.shared.keepAwake, b = Settings.bindings
        let m = NSMenu()
        m.autoenablesItems = false
        m.appearance = NSApp.appearance   // nil = system; set only by the DEBUG `-debug.appearance` check
        m.delegate = self
        refreshers = []

        func add(_ view: NSView, enabled: (() -> Bool)? = nil, hidden: (() -> Bool)? = nil, tip: String? = nil) {
            let i = NSMenuItem()
            i.view = view
            i.toolTip = tip
            // Header and notes are skipped by ↑/↓. A programmatic open (first launch, capture without permission)
            // highlights the first enabled row: the missing permission's row in exactly those cases.
            if !(view is MenuRow) { i.isEnabled = false }
            m.addItem(i)
            if enabled != nil || hidden != nil {
                let update = {
                    // Only real changes: touching an item makes the menu drop its highlight.
                    if let enabled, i.isEnabled != enabled() { i.isEnabled.toggle() }
                    if let hidden, i.isHidden != hidden() { i.isHidden.toggle() }
                    (view as? MenuRow)?.redraw()
                }
                update()
                refreshers.append(update)
            }
        }
        func action(_ title: String, _ symbol: String, shortcut: String? = nil, warning: Bool = false,
                    enabled: (() -> Bool)? = nil, hidden: (() -> Bool)? = nil, tip: String? = nil, _ run: @escaping () -> Void) {
            let r = MenuRow(title: title, symbol: symbol, shortcut: shortcut, warning: warning)
            r.onActivate = { [weak self] in self?.runAfterClose(run) }
            add(r, enabled: enabled, hidden: hidden, tip: tip)
        }
        func toggle(_ title: String, _ symbol: String, get: @escaping () -> Bool, set: @escaping (Bool) -> Void,
                    enabled: (() -> Bool)? = nil, busy: (() -> Bool)? = nil, tip: String? = nil) {
            let r = MenuRow(title: title, symbol: symbol)
            r.onActivate = { [weak self] in
                set(!get())
                self?.refresh()
            }
            refreshers.append { r.isOn = get(); r.busy = busy?() ?? false }
            add(r, enabled: enabled, tip: tip)
        }
        func toggle(_ title: String, _ symbol: String, key: String, enabled: (() -> Bool)? = nil, tip: String? = nil) {
            toggle(title, symbol, get: { Settings.d.bool(forKey: key) }, set: { Settings.d.set($0, forKey: key) }, enabled: enabled, tip: tip)
        }
        func note(_ text: String, x: CGFloat = Metrics.textX, hidden: (() -> Bool)? = nil) { add(MenuNote(text, x: x), hidden: hidden) }
        func section(_ id: ModuleID) {
            m.addItem(.separator())
            m.addItem(.sectionHeader(title: id.title))
        }

        // Header + permissions (UI §3): one compact row per missing permission.
        add(MenuHeader())
        if model.welcome { note(L("Chào bạn! Cấp quyền bên dưới để bắt đầu.", "Welcome! Grant the permissions below to get started."), x: Metrics.lead) }
        let axUsers: [ModuleID] = [.windows, .altTab, .finder, .screenshot]
        action(Copy.needAX, "exclamationmark.triangle.fill", warning: true,
               hidden: { model.accessibility || !axUsers.contains(where: Settings.isOn) },
               tip: Copy.axWhy + "\n" + Copy.axStale, Permissions.openAccessibility)
        action(Copy.needSR, "exclamationmark.triangle.fill", warning: true,
               hidden: { model.screenRecording || !Settings.isOn(.screenshot) },
               tip: Copy.srWhy + "\n" + Copy.srRelaunch, Permissions.openScreenRecording)

        // Module sections, enabled modules only; Finder has no controls (its on/off lives in Settings).
        let ax = { model.accessibility }
        if Settings.isOn(.windows) {
            section(.windows)
            action(Action.cascadeForward.title, "arrow.down.right", shortcut: b[.cascadeForward]?.display, enabled: ax) {
                ModuleRegistry.shared.run(.cascadeForward)
            }
            action(Action.cascadeBackward.title, "arrow.up.left", shortcut: b[.cascadeBackward]?.display, enabled: ax) {
                ModuleRegistry.shared.run(.cascadeBackward)
            }
        }
        if Settings.isOn(.altTab) {
            section(.altTab)
            toggle(L("Vuốt 3 ngón", "3-finger swipe"), "hand.draw", key: "altTab.swipe", enabled: ax,
                   tip: L("Vuốt phải để tới, vuốt trái để lùi, nhấc ngón để chọn.", "Swipe right for next, left for previous, lift to switch."))
            toggle(L("Chỉ màn hình hiện tại", "Current display only"), "display", key: "altTab.currentDisplayOnly", enabled: ax,
                   tip: Copy.currentDisplayOnly)
        }
        if Settings.isOn(.screenshot) {
            section(.screenshot)
            action(Action.screenshot.title, "camera.viewfinder", shortcut: b[.screenshot]?.display,
                   enabled: { model.accessibility && model.screenRecording }) { ModuleRegistry.shared.run(.screenshot) }
            toggle(L("Giữ ảnh gốc Retina", "Keep full Retina size"), "sparkles", key: "screenshot.retina",
                   tip: L("Tắt: ảnh 1x, nhẹ. Bật: nét nhất, file nặng hơn khoảng 4 lần.", "Off: 1x, small files. On: sharpest, about 4× larger."))
        }
        if Settings.isOn(.keepAwake) {
            section(.keepAwake)
            toggle(L("Giữ màn hình sáng", "Keep display on"), "sun.max", get: { model.displayAwake }, set: ka.setDisplayAwake)
            toggle(L("Gập máy vẫn chạy", "Run with lid closed"), "laptopcomputer", get: { model.lidClosed }, set: ka.setLidClosed,
                   enabled: { model.lidState.toggleEnabled }, busy: { model.lidState == .busy })
            note(Copy.lidWarnShort, hidden: { !model.lidClosed })
            // Helper states (UI §8), one short row each; nothing when ready.
            action(L("Cho phép trong Cài đặt hệ thống", "Allow in System Settings"), "exclamationmark.triangle.fill", warning: true,
                   hidden: { model.lidState != .needsApproval && model.lidState != .pending },
                   tip: L("macOS cần bạn cho phép trình trợ giúp của CmdPocket một lần.", "macOS needs you to allow CmdPocket's helper once."),
                   ka.openApproval)
            note(L("Đang chờ bạn cho phép…", "Waiting for your approval…"), hidden: { model.lidState != .pending })
            // After an update macOS keeps the helper "allowed" but won't start it until it's switched off and on again
            // under Login Items › Allow in the Background (self-signed build, no Team ID).
            action(L("Bật lại trong Cài đặt hệ thống", "Re-allow in System Settings"), "exclamationmark.triangle.fill", warning: true,
                   hidden: { model.lidState != .error },
                   tip: L("Tắt rồi bật lại CmdPocket ở Mục đăng nhập › Cho phép chạy nền, rồi bật lại công tắc.",
                          "Turn CmdPocket off and on in Login Items › Allow in the Background, then flip the switch again."),
                   ka.openApproval)
            note(L("Tắt rồi bật lại CmdPocket ở “Cho phép chạy nền”.", "Turn CmdPocket off and on under “Allow in the Background”."), hidden: { model.lidState != .error })
            note(L("Bản build chưa ký: không dùng được.", "Unsigned build: not available."), hidden: { model.lidState != .unavailable })
        }
        if Settings.isOn(.otp) {
            section(.otp)
            let otp = ModuleRegistry.shared.otp
            if otp.hasVault || otp.accounts != nil {
                action(L("Hiện mã…", "Show Codes…"), "lock.open", tip: L("Cần Touch ID hoặc mật khẩu máy.", "Needs Touch ID or your login password.")) {
                    otp.unlock { OTPWindow.shared.show() }
                }
            }
            action(L("Thêm mã…", "Add Code…"), "plus") { otp.chooseAdd() }
        }
        if Spotlight.lost {
            m.addItem(.separator())
            m.addItem(.sectionHeader(title: L("Công cụ", "Tools")))
            action(L("Đưa Spotlight về màn hình", "Bring Spotlight Back"), "magnifyingglass", warning: true,
                   tip: L("Spotlight đang mở ở vị trí của một màn hình đã rút ra nên không thấy được.",
                          "Spotlight opens where a disconnected display used to be, so you can't see it."), Spotlight.reset)
        }
        if !ModuleID.allCases.contains(where: Settings.isOn) {
            m.addItem(.separator())
            note(L("Chưa bật module nào.", "No modules are turned on."), x: Metrics.lead)
        }

        m.addItem(.separator())
        let settings = NSMenuItem(title: L("Cài đặt CmdPocket…", "CmdPocket Settings…"), action: #selector(openSettings), keyEquivalent: ",")
        let update = NSMenuItem(title: L("Kiểm tra cập nhật…", "Check for Updates…"), action: #selector(checkUpdates), keyEquivalent: "")
        let quit = NSMenuItem(title: L("Thoát", "Quit"), action: #selector(quit), keyEquivalent: "q")
        for i in [settings, update, quit] { i.target = self; m.addItem(i) }
        refresh()
        return m
    }

    @objc private func openSettings() { SettingsWindow.shared.show() }
    @MainActor @objc private func checkUpdates() { Updater.check() }
    @objc private func quit() { NSApp.terminate(nil) }
}

/// macOS 27 Spotlight (the "Siri AI" app, com.apple.campo) keeps the spot it was dragged to even after that display is
/// gone, so it opens off-screen: typing still works, nothing shows. Forget the spot and restart it (launchd relaunches it).
private enum Spotlight {
    static let domain = "com.apple.campo" as CFString

    /// Saved spot (Cocoa screen coordinates) on no current screen.
    static var lost: Bool {
        guard let s = CFPreferencesCopyAppValue("lastWindowPosition" as CFString, domain) as? String else { return false }
        let r = NSRectFromString(s)
        return !NSScreen.screens.contains { $0.frame.intersects(r) }
    }

    static func reset() {
        for k in ["lastWindowPosition", "lastVisibleScreenRect", "userHasMovedWindow"] {
            CFPreferencesSetAppValue(k as CFString, nil, domain)
        }
        CFPreferencesAppSynchronize(domain)
        // Kill, not quit: a clean quit could save the off-screen spot again.
        NSRunningApplication.runningApplications(withBundleIdentifier: domain as String).forEach { $0.forceTerminate() }
        Log.write("spotlight.reset")
    }
}

// MARK: row views (AppKit: no SwiftUI hosting in the menu)

private enum Metrics {
    static let width: CGFloat = 300
    static let inset: CGFloat = 5        // highlight inset from the menu edge
    static let lead: CGFloat = 16        // content start (aligns with standard item titles)
    static let icon: CGFloat = 26
    static let gap: CGFloat = 8
    static var textX: CGFloat { lead + icon + gap }
}

/// Full-width row: 26 pt circle with an SF Symbol, title, optional shortcut. Toggle rows fill the circle with the accent
/// colour when on (like the Wi-Fi menu); action rows keep it neutral. Hover = the system selection material, inset and
/// rounded like the standard items' highlight, under a body view that draws the content.
private final class MenuRow: NSView {
    let title: String, symbol: String, warning: Bool
    var shortcut: String?
    var onActivate: (() -> Void)?
    var isOn: Bool? { didSet { if isOn != oldValue { redraw(); setAccessibilityValue(isOn) } } }
    var busy = false { didSet { if busy != oldValue { updateSpinner() } } }
    var highlighted = false { didSet { if highlighted != oldValue { selection.isHidden = !highlighted; redraw() } } }
    private let selection = NSVisualEffectView()
    private var body: RowBody!
    private var spinner: NSProgressIndicator?

    init(title: String, symbol: String, shortcut: String? = nil, warning: Bool = false) {
        self.title = title; self.symbol = symbol; self.shortcut = shortcut; self.warning = warning
        super.init(frame: NSRect(x: 0, y: 0, width: Metrics.width, height: 34))
        autoresizingMask = [.width]
        selection.frame = bounds.insetBy(dx: Metrics.inset, dy: 0)
        selection.material = .selection
        selection.state = .active
        selection.isEmphasized = true
        selection.wantsLayer = true
        selection.layer?.cornerRadius = 7
        selection.autoresizingMask = [.width]
        selection.isHidden = true
        body = RowBody(row: self, frame: bounds)
        body.autoresizingMask = [.width]
        addSubview(selection)
        addSubview(body)
        setAccessibilityElement(true)
        setAccessibilityLabel(title)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func accessibilityRole() -> NSAccessibility.Role? { isOn == nil ? .button : .checkBox }
    override func accessibilityPerformPress() -> Bool { activate(); return true }

    var enabled: Bool { enclosingMenuItem?.isEnabled ?? true }
    func redraw() { body.needsDisplay = true }
    func isUnder(_ screenPoint: NSPoint) -> Bool {
        guard let w = window else { return false }
        return bounds.contains(convert(w.convertPoint(fromScreen: screenPoint), from: nil))
    }

    func activate() {
        guard enabled else { return }
        onActivate?()
    }

    override func mouseUp(with event: NSEvent) { activate() }
    override var acceptsFirstResponder: Bool { true }
    /// Keys arrive here after the menu has handled them (↑/↓/Esc); only Return / Enter are ours. Never passed up: the
    /// window would beep.
    override func keyDown(with event: NSEvent) {
        if highlighted && (event.keyCode == 36 || event.keyCode == 76) { activate() }
    }

    private func updateSpinner() {
        if busy, spinner == nil {
            let s = NSProgressIndicator(frame: NSRect(x: bounds.maxX - Metrics.lead - 16, y: (bounds.height - 16) / 2, width: 16, height: 16))
            s.style = .spinning
            s.controlSize = .small
            s.autoresizingMask = [.minXMargin]
            addSubview(s)
            s.startAnimation(nil)
            spinner = s
        } else if !busy, let s = spinner {
            s.stopAnimation(nil)
            s.removeFromSuperview()
            spinner = nil
        }
    }
}

private final class RowBody: NSView {
    unowned let row: MenuRow
    init(row: MenuRow, frame: NSRect) {
        self.row = row
        super.init(frame: frame)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }   // clicks go to the row

    override func draw(_ dirty: NSRect) {
        let highlighted = row.highlighted && row.enabled
        if !row.enabled { NSGraphicsContext.current?.cgContext.setAlpha(0.4) }
        let circle = NSRect(x: Metrics.lead, y: (bounds.height - Metrics.icon) / 2, width: Metrics.icon, height: Metrics.icon)
        let on = row.isOn == true
        (on ? NSColor.controlAccentColor : NSColor.labelColor.withAlphaComponent(0.1)).setFill()
        NSBezierPath(ovalIn: circle).fill()
        let glyph: NSColor = on ? .white : highlighted ? .selectedMenuItemTextColor : row.warning ? .systemOrange : .labelColor
        if let img = NSImage(systemSymbolName: row.symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .medium).applying(.init(paletteColors: [glyph]))) {
            img.draw(in: NSRect(x: circle.midX - img.size.width / 2, y: circle.midY - img.size.height / 2, width: img.size.width, height: img.size.height))
        }
        let text: NSColor = highlighted ? .selectedMenuItemTextColor : .labelColor
        let font = NSFont.menuFont(ofSize: 0)
        var right = bounds.maxX - 18   // standard key-equivalent margin
        if let shortcut = row.shortcut {
            let s = NSAttributedString(string: shortcut, attributes: [.font: font, .foregroundColor: highlighted ? text : .tertiaryLabelColor])
            right -= s.size().width
            s.draw(at: NSPoint(x: right, y: (bounds.height - s.size().height) / 2))
            right -= Metrics.gap
        }
        let t = NSAttributedString(string: row.title, attributes: [.font: font, .foregroundColor: text])
        t.draw(with: NSRect(x: Metrics.textX, y: (bounds.height - t.size().height) / 2, width: right - Metrics.textX, height: t.size().height),
               options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}

/// "CmdPocket" in the menu-header weight; also stamps `menu open_ms` the first time the menu draws.
private final class MenuHeader: NSView {
    private var logged = false
    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Metrics.width, height: 28))
        autoresizingMask = [.width]
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirty: NSRect) {
        let s = NSAttributedString(string: "CmdPocket", attributes: [.font: NSFont.boldSystemFont(ofSize: NSFont.systemFontSize), .foregroundColor: NSColor.labelColor])
        s.draw(at: NSPoint(x: Metrics.lead, y: (bounds.height - s.size().height) / 2))
        if !logged {
            logged = true
            Log.write("menu open_ms=\(String(format: "%.1f", (ProcessInfo.processInfo.systemUptime - MenuBar.shared.openT0) * 1000))")
        }
    }
}

/// One short secondary line, aligned with the row titles; wraps if a translation runs long.
private final class MenuNote: NSView {
    init(_ text: String, x: CGFloat) {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = .secondaryLabelColor
        label.preferredMaxLayoutWidth = Metrics.width - x - Metrics.lead
        let h = ceil(label.fittingSize.height)
        super.init(frame: NSRect(x: 0, y: 0, width: Metrics.width, height: h + 6))
        label.frame = NSRect(x: x - 2, y: 3, width: label.preferredMaxLayoutWidth, height: h)
        autoresizingMask = [.width]
        addSubview(label)
    }
    required init?(coder: NSCoder) { fatalError() }
}
