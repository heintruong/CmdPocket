import AppKit
import CmdPocketKit
import SwiftUI

/// Settings window (UI §4): toolbar tabs, created on open, released on close.
final class SettingsWindow: NSObject, NSWindowDelegate {
    static let shared = SettingsWindow()
    private var window: NSWindow?
    private var tabs: NSTabViewController?

    enum Tab: Int { case general, windows, altTab, screenshot, keepAwake, shortcuts }

    func show(_ tab: Tab? = nil) {
        AppModel.shared.refreshPermissions()
        if window == nil { build() }
        if let tab { tabs?.selectedTabViewItemIndex = tab.rawValue }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func build() {
        let model = AppModel.shared
        let tc = NSTabViewController()
        tc.tabStyle = .toolbar
        tc.transitionOptions = []
        func add<V: View>(_ title: String, _ symbol: String, _ view: V) {
            let host = NSHostingController(rootView: view.frame(width: 600).frame(maxHeight: 560))
            host.sizingOptions = .preferredContentSize
            host.title = title
            let item = NSTabViewItem(viewController: host)
            item.label = title
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            tc.addTabViewItem(item)
        }
        add(L("Chung", "General"), "gearshape", GeneralTab(model: model))
        add(ModuleID.windows.title, ModuleID.windows.symbol, WindowsTab())
        add(ModuleID.altTab.title, ModuleID.altTab.symbol, AltTabTab(model: model))
        add(ModuleID.screenshot.title, ModuleID.screenshot.symbol, ScreenshotTab(model: model))
        add(ModuleID.keepAwake.title, ModuleID.keepAwake.symbol, KeepAwakeTab(model: model))
        add(L("Phím tắt", "Shortcuts"), "keyboard", ShortcutsTab())

        let w = NSWindow(contentViewController: tc)
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        w.animationBehavior = .none
        w.delegate = self
        w.center()
        window = w
        tabs = tc
    }

    func windowWillClose(_ notification: Notification) {
        window?.contentViewController = nil
        window = nil
        tabs = nil
    }
}

private func openFolder(_ url: URL) {
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    NSWorkspace.shared.activateFileViewerSelecting([url])
}

/// "Bật module này" section that every module tab starts with.
private struct ModuleOnSection: View {
    let module: ModuleID
    @AppStorage private var on: Bool
    init(_ module: ModuleID) {
        self.module = module
        _on = AppStorage(wrappedValue: true, module.settingsKey)
    }
    var body: some View {
        Section { Toggle(isOn: $on) { Text(verbatim: L("Bật module này", "Turn on this module")) } }
    }
}

private struct EditShortcutsButton: View {
    var body: some View {
        Button(L("Sửa phím tắt…", "Edit Shortcuts…")) { SettingsWindow.shared.show(.shortcuts) }
    }
}

// MARK: Chung (UI §4.1)

private struct GeneralTab: View {
    @ObservedObject var model: AppModel
    @AppStorage("diag.log") private var log = true
    @AppStorage("module.screenshot") private var screenshotOn = true

    var body: some View {
        Form {
            Section(L("Module", "Modules")) {
                ForEach(ModuleID.allCases, id: \.self) { m in ModuleToggle(module: m) }
            }
            Section(L("Quyền", "Permissions")) {
                // Notes moved here from the old popover card: shown while the permission is missing.
                permRow(L("Trợ năng", "Accessibility"), model.accessibility, Copy.axWhy, model.accessibility ? nil : Copy.axStale,
                        Permissions.openAccessibility)
                permRow(L("Ghi màn hình", "Screen Recording"), model.screenRecording, Copy.srWhy,
                        screenshotOn ? nil : L("Không bắt buộc: chỉ dùng cho ảnh thu nhỏ khi chuyển cửa sổ.", "Optional: only used for switcher thumbnails."),
                        Permissions.openScreenRecording)
                if !model.screenRecording { HintLine(text: Copy.srRelaunch) }
            }
            Section(L("Chẩn đoán", "Diagnostics")) {
                Toggle(isOn: $log) { Text(verbatim: L("Ghi log chẩn đoán", "Diagnostic logging")) }
                HStack {
                    Text(verbatim: L("Lưu tại ~/Library/Logs/CmdPocket", "Saved in ~/Library/Logs/CmdPocket")).foregroundStyle(.secondary)
                    Spacer()
                    Button(L("Mở thư mục log", "Open Log Folder")) { openFolder(Log.dir) }
                }
            }
            HStack {
                Spacer()
                Text(verbatim: String(format: "CmdPocket %@ (%@)",
                                      Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev",
                                      Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func permRow(_ name: String, _ granted: Bool, _ why: String, _ note: String?, _ open: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(granted ? Color.green : Color.orange)
                Text(verbatim: name)
                Text(verbatim: granted ? L("Đã cấp", "Granted") : L("Chưa cấp", "Not granted")).foregroundStyle(.secondary)
                Spacer()
                if !granted { Button(Copy.openSettings, action: open) }
            }
            HintLine(text: why)
            if let note { HintLine(text: note) }
        }
    }
}

private struct ModuleToggle: View {
    let module: ModuleID
    @AppStorage private var on: Bool
    init(module: ModuleID) {
        self.module = module
        _on = AppStorage(wrappedValue: true, module.settingsKey)
    }
    var body: some View {
        Toggle(isOn: $on) {
            VStack(alignment: .leading, spacing: 2) {
                Label { Text(verbatim: module.title) } icon: { Image(systemName: module.symbol) }
                Text(verbatim: module.desc).font(.callout).foregroundStyle(.secondary)
            }
        }
        .toggleStyle(.switch)
    }
}

// MARK: module tabs (UI §4.2–4.5)

private struct WindowsTab: View {
    @AppStorage("module.windows") private var on = true
    @AppStorage("windows.displayMove") private var displayMove = "keepSize"
    @AppStorage("windows.cascadePeek") private var cascadePeek = 48.0
    @AppStorage("windows.cascadePeekY") private var cascadePeekY = 48.0
    @AppStorage("windows.cascadeMaxWidth") private var cascadeMaxWidth = Double(Geometry.clusterMaxSize.width)
    @AppStorage("windows.cascadeMaxHeight") private var cascadeMaxHeight = Double(Geometry.clusterMaxSize.height)
    var body: some View {
        Form {
            ModuleOnSection(.windows)
            Group {
                Section {
                    Picker(selection: $displayMove) {
                        Text(verbatim: L("Giữ nguyên kích thước", "Keep size")).tag("keepSize")
                        Text(verbatim: L("Co giãn theo tỉ lệ màn đích", "Scale to the target display")).tag("scale")
                    } label: { Text(verbatim: L("Khi chuyển sang màn hình khác", "When moving to another display")) }
                    .pickerStyle(.radioGroup)
                } footer: {
                    HintLine(text: L("Cửa sổ đang chia nửa, góc hoặc phóng to vẫn giữ bố cục đó.", "Halves, corners and maximized windows keep their layout."))
                }
                Section {
                    pointsRow(L("Chiều rộng tối đa", "Maximum width"), $cascadeMaxWidth, Settings.maxWidthRange, step: 40)
                    pointsRow(L("Chiều cao tối đa", "Maximum height"), $cascadeMaxHeight, Settings.maxHeightRange, step: 20)
                    pointsRow(L("Mép ngang lộ ra", "Horizontal peek"), $cascadePeek, Settings.peekRange, step: 8)
                    pointsRow(L("Mép dọc lộ ra", "Vertical peek"), $cascadePeekY, Settings.peekRange, step: 8)
                } header: {
                    Text(verbatim: L("Xếp chồng", "Cascade"))
                } footer: {
                    HintLine(text: L("Mép lộ ra là mức tối thiểu của cửa sổ bị che; màn hình còn chỗ thì mép tự giãn rộng hơn. Áp dụng từ lần xếp chồng tiếp theo.",
                                     "Peek is the minimum visible edge of covered windows; it widens when the display has room. Applies from the next cascade."))
                }
                Section {
                    EditShortcutsButton()
                } footer: {
                    HintLine(text: L("Hiệu ứng trượt tự tắt khi bật Giảm chuyển động.", "The slide effect is off when Reduce Motion is on."))
                    HintLine(text: L("Sau khi xếp chồng, kéo mép cột cửa sổ dọc (hoặc phím tắt Cột dọc rộng/hẹp hơn) để chia lại chỗ; tỉ lệ được nhớ cho lần sau.",
                                     "After cascading, drag the edge of the portrait column (or the Column wider/narrower shortcuts) to re-split; the ratio is remembered."))
                }
            }
            .disabled(!on)
        }
        .formStyle(.grouped)
    }

    private func pointsRow(_ label: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, step: Double) -> some View {
        LabeledContent {
            HStack {
                Text(verbatim: "\(Int(value.wrappedValue)) pt").monospacedDigit()
                Stepper("", value: value, in: range, step: step).labelsHidden()
            }
        } label: { Text(verbatim: label) }
    }
}

private struct AltTabTab: View {
    @ObservedObject var model: AppModel
    @AppStorage("module.altTab") private var on = true
    @AppStorage("altTab.replaceCmdTab") private var replaceCmdTab = false
    @AppStorage("altTab.swipe") private var swipe = false
    @AppStorage("altTab.currentDisplayOnly") private var currentDisplayOnly = false
    var body: some View {
        Form {
            ModuleOnSection(.altTab)
            Group {
                Section {
                    Toggle(isOn: $replaceCmdTab) {
                        Text(verbatim: L("Dùng cho cả ⌘Tab", "Use for ⌘Tab too"))
                        Text(verbatim: L("⌥Tab luôn mở trình chuyển. Tắt: ⌘Tab là trình chuyển app gốc của macOS.",
                                         "⌥Tab always opens the switcher. Off: ⌘Tab stays the macOS app switcher."))
                    }
                    Toggle(isOn: $currentDisplayOnly) { Text(verbatim: Copy.currentDisplayOnly) }
                }
                Section {
                    Toggle(isOn: $swipe) {
                        Text(verbatim: L("Vuốt 3 ngón", "3-finger swipe"))
                        Text(verbatim: L("Vuốt phải để tới, vuốt trái để lùi, nhấc ngón để chọn.", "Swipe right for next, left for previous, lift to switch."))
                    }
                    HStack(alignment: .top) {
                        Image(systemName: "info.circle").foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 6) {
                            HintLine(text: L("macOS cũng dùng vuốt 3 ngón. Hãy đổi các cử chỉ đó sang 4 ngón trong Bàn di chuột › Cử chỉ khác.",
                                             "macOS also uses 3-finger swipes. Switch those gestures to 4 fingers in Trackpad › More Gestures."))
                            Button(L("Mở cài đặt Bàn di chuột", "Open Trackpad Settings")) {
                                Permissions.open("x-apple.systempreferences:com.apple.Trackpad-Settings.extension")
                            }
                        }
                    }
                    if !model.screenRecording { HintLine(text: Copy.noThumbs) }   // UI §4.3: last, after the hint box
                }
            }
            .disabled(!on)
        }
        .formStyle(.grouped)
    }
}

private struct ScreenshotTab: View {
    @ObservedObject var model: AppModel
    @AppStorage("module.screenshot") private var on = true
    @AppStorage("screenshot.retina") private var retina = false
    var body: some View {
        Form {
            ModuleOnSection(.screenshot)
            Group {
                Section {
                    Picker(selection: $retina) {
                        Text(verbatim: L("1x — nhẹ, hợp gửi mạng xã hội (mặc định)", "1x — small, good for sharing (default)")).tag(false)
                        Text(verbatim: L("Gốc Retina — nét nhất, file nặng hơn khoảng 4 lần", "Full Retina — sharpest, about 4× larger")).tag(true)
                    } label: { Text(verbatim: L("Cỡ ảnh khi chép và lưu", "Image size for copy and save")) }
                    .pickerStyle(.radioGroup)
                }
                Section {
                    HStack {
                        Text(verbatim: L("Thư mục lưu", "Save folder"))
                        Spacer()
                        Text(verbatim: "~/Downloads/Screenshots").textSelection(.enabled)
                        Button(L("Hiện trong Finder", "Show in Finder")) { openFolder(Export.folder) }
                    }
                    HStack {
                        Text(verbatim: Action.screenshot.title)
                        Spacer()
                        if let hk = Settings.bindings[.screenshot] { Text(verbatim: hk.display).foregroundStyle(.secondary) }
                        EditShortcutsButton()
                    }
                    if !model.screenRecording {
                        HStack {
                            WarningLine(text: Copy.needSR)
                            Spacer()
                            Button(Copy.openSettings, action: Permissions.openScreenRecording)
                        }
                    }
                }
            }
            .disabled(!on)
        }
        .formStyle(.grouped)
    }
}

private struct KeepAwakeTab: View {
    @ObservedObject var model: AppModel
    @AppStorage("module.keepAwake") private var on = true
    var body: some View {
        Form {
            ModuleOnSection(.keepAwake)
            Section { KeepAwakeControls(model: model, showDescriptions: true) }.disabled(!on)
        }
        .formStyle(.grouped)
    }
}

// MARK: Phím tắt (UI §4.6)

private struct ShortcutsTab: View {
    @State private var overrides = Settings.overrides
    @State private var recording: Action?
    @State private var error: (action: Action, text: String)?
    @State private var confirmReset = false
    @State private var mouseMonitor: Any?
    @AppStorage("altTab.replaceCmdTab") private var replaceCmdTab = false

    private var bindings: [Action: Hotkey] { HotkeyTable.bindings(overrides: overrides) }

    var body: some View {
        let b = bindings
        let conflicted = Set(HotkeyTable.conflicts(b).flatMap { [$0.0, $0.1] })
        Form {
            section(.windows) {
                ForEach(Action.allCases.filter { $0.module == .windows }, id: \.self) { recorderRow($0, b, conflicted) }
            }
            section(.altTab) {
                lockedRow(Action.altTabCmd.title, Copy.switcherTrigger(replaceCmdTab), L("Đổi ở tab Chuyển cửa sổ", "Change in the Window Switcher tab"), .altTab)
            }
            section(.screenshot) { recorderRow(.screenshot, b, conflicted) }
            section(.finder) {
                lockedRow(Action.finderCut.title, "⌘X", L("Cố định", "Fixed"), .finder)
                lockedRow(Action.finderPaste.title, "⌘V", L("Cố định", "Fixed"), .finder)
            }
            HStack {
                Spacer()
                Button(L("Khôi phục mặc định", "Restore Defaults")) { confirmReset = true }
            }
        }
        .formStyle(.grouped)
        .alert(L("Đưa mọi phím tắt về mặc định?", "Reset all shortcuts to their defaults?"), isPresented: $confirmReset) {
            Button(L("Khôi phục", "Reset"), role: .destructive) {
                stopRecording()
                Settings.d.removeObject(forKey: "hotkeys")
                overrides = [:]
                error = nil
            }
            Button(L("Huỷ", "Cancel"), role: .cancel) {}
        }
        .onDisappear { stopRecording() }
    }

    private func section<C: View>(_ m: ModuleID, @ViewBuilder _ rows: () -> C) -> some View {
        Section {
            rows().foregroundStyle(Settings.isOn(m) ? .primary : .secondary)
        } header: {
            Text(verbatim: m.title + (Settings.isOn(m) ? "" : " " + L("(đang tắt)", "(off)")))
        }
    }

    private func lockedRow(_ title: String, _ keys: String, _ note: String, _ m: ModuleID) -> some View {
        HStack {
            Text(verbatim: title)
            Spacer()
            Text(verbatim: keys)
            Text(verbatim: note).foregroundStyle(.secondary).frame(minWidth: 140, alignment: .leading)
        }
    }

    private func recorderRow(_ a: Action, _ b: [Action: Hotkey], _ conflicted: Set<Action>) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            HStack {
                Text(verbatim: a.title)
                Spacer()
                Button { startRecording(a) } label: {
                    Group {
                        if recording == a {
                            Text(verbatim: L("Nhấn tổ hợp phím…", "Press shortcut…")).foregroundStyle(Color.accentColor)
                        } else if let hk = b[a] {
                            Text(verbatim: hk.display).foregroundStyle(conflicted.contains(a) ? Color.red : Color.primary)
                        } else {
                            Text(verbatim: "—").foregroundStyle(.tertiary)
                        }
                    }
                    .frame(minWidth: 140)
                }
                .buttonStyle(.bordered)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.accentColor, lineWidth: recording == a ? 2 : 0))
                Button { reset(a) } label: { Image(systemName: "arrow.counterclockwise") }
                    .buttonStyle(.borderless)
                    .help(L("Khôi phục mặc định cho hành động này", "Reset this shortcut"))
                    .accessibilityLabel(L("Khôi phục mặc định cho hành động này", "Reset this shortcut"))
                    .opacity(overrides[a.rawValue] == nil ? 0 : 1)
                    .disabled(overrides[a.rawValue] == nil)
            }
            if let e = error, e.action == a { Text(verbatim: e.text).font(.callout).foregroundStyle(.red) }
        }
    }

    // Recording is captured by the event tap (so ⌘Tab / ⌘⇧1 can be recorded and no shortcut fires meanwhile).

    private func startRecording(_ a: Action) {
        stopRecording()
        error = nil
        recording = a
        EventTap.shared.onRecord = { hk in recorded(hk) }
        EventTap.shared.setRecording(true)
        guard EventTap.shared.isRunning else {
            stopRecording()
            error = (a, Copy.needAX)
            return
        }
        // Clicking anywhere else cancels (a click on another recorder then starts that one).
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { e in
            stopRecording()
            return e
        }
    }

    private func stopRecording() {
        if let m = mouseMonitor { NSEvent.removeMonitor(m) }
        mouseMonitor = nil
        guard recording != nil else { return }
        recording = nil
        EventTap.shared.onRecord = nil
        EventTap.shared.setRecording(false)
    }

    private func recorded(_ hk: Hotkey) {
        guard let a = recording else { return }
        if hk.mods == 0, hk.keyCode == 0x35 { return stopRecording() }  // Esc: cancel
        if hk.mods == 0, hk.keyCode == 0x33 || hk.keyCode == 0x75 {      // ⌫ / ⌦: unbind
            save(a, "")
            return stopRecording()
        }
        guard hk.isValidShortcut else {
            error = (a, L("Cần có ⌘, ⌃ hoặc ⌥", "Include ⌘, ⌃ or ⌥"))
            return
        }
        if let owner = HotkeyTable.owner(of: hk, in: bindings, except: a) {
            error = (a, String(format: L("Đã dùng cho “%@”", "Already used by “%@”"), owner.title))
            return
        }
        error = nil
        save(a, hk == a.defaultHotkey ? nil : hk.encoded)
        stopRecording()
    }

    private func reset(_ a: Action) {
        if let owner = HotkeyTable.owner(of: a.defaultHotkey, in: bindings, except: a) {
            error = (a, String(format: L("Phím mặc định %@ đang dùng cho “%@”", "Default %@ is used by “%@”"), a.defaultHotkey.display, owner.title))
            return
        }
        error = nil
        save(a, nil)
    }

    private func save(_ a: Action, _ value: String?) {
        overrides[a.rawValue] = value
        if overrides.isEmpty { Settings.d.removeObject(forKey: "hotkeys") } else { Settings.d.set(overrides, forKey: "hotkeys") }
    }
}

// MARK: small building blocks

/// Label leading, switch trailing (UI §2); a bare `.switch` hugs its label outside a Form.
struct TrailingSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label
            Spacer()
            Toggle("", isOn: configuration.$isOn).toggleStyle(.switch).labelsHidden()
        }
    }
}

struct WarningLine: View {
    let text: String
    var body: some View {
        Label { Text(verbatim: text) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
            .font(.callout).foregroundStyle(.orange)
    }
}

struct HintLine: View {
    let text: String
    var body: some View { Text(verbatim: text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}

/// The two keep-awake controls of the Settings tab (UI §4.5, §8).
struct KeepAwakeControls: View {
    @ObservedObject var model: AppModel
    var showDescriptions = false

    var body: some View {
        let ka = ModuleRegistry.shared.keepAwake
        Toggle(isOn: Binding(get: { model.displayAwake }, set: { ka.setDisplayAwake($0) })) {
            Text(verbatim: L("Giữ màn hình sáng", "Keep display on"))
        }
        .toggleStyle(TrailingSwitch())
        if showDescriptions { HintLine(text: L("Màn hình không tự tắt khi bạn không dùng máy.", "The display won't sleep while you're idle.")) }
        HStack {
            Toggle(isOn: Binding(get: { model.lidClosed }, set: { ka.setLidClosed($0) })) {
                Text(verbatim: L("Gập máy vẫn chạy", "Run with lid closed"))
            }
            .toggleStyle(TrailingSwitch())
            .disabled(!model.lidState.toggleEnabled)
            if model.lidState == .busy { ProgressView().controlSize(.small) }
        }
        lidStateRow(ka)
        if showDescriptions {
            HintLine(text: L("Máy không ngủ khi gập nắp, kể cả không cắm màn ngoài. Tự tắt mỗi lần mở lại CmdPocket.",
                             "The Mac stays awake with the lid closed, even without an external display. Turns off each time CmdPocket starts."))
        }
        Label { Text(verbatim: Copy.lidWarn) } icon: { Image(systemName: "flame.fill") }
            .font(.callout)
            .foregroundStyle(model.lidClosed ? Color.orange : Color.secondary)
    }

    /// Helper states (UI §8); nothing extra when ready.
    @ViewBuilder private func lidStateRow(_ ka: KeepAwakeModule) -> some View {
        let allow = Button(L("Cho phép trong Cài đặt hệ thống", "Allow in System Settings")) { ka.openApproval() }.buttonStyle(.bordered)
        switch model.lidState {
        case .needsApproval:
            WarningLine(text: L("macOS cần bạn cho phép trình trợ giúp của CmdPocket một lần.", "macOS needs you to allow CmdPocket's helper once."))
            allow
        case .pending:
            Label { Text(verbatim: L("Đang chờ bạn cho phép trong Cài đặt hệ thống…", "Waiting for your approval in System Settings…")) }
                icon: { Image(systemName: "hourglass") }
                .font(.callout).foregroundStyle(.secondary)
            allow
        case .error:
            Text(verbatim: model.lidError.map { L("Không bật được: ", "Couldn't turn on: ") + $0 }
                 ?? L("Không bật được. Trình trợ giúp không phản hồi.", "Couldn't turn on. The helper didn't respond."))
                .font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            Button(L("Thử lại", "Try Again")) { ka.retryLid() }.buttonStyle(.bordered)
        case .unavailable:
            HintLine(text: L("Bản build ký ad-hoc (chưa có chứng chỉ ký) nên không cài được trình trợ giúp. Chạy scripts/setup-signing-identity.sh rồi build lại.",
                             "This build is ad-hoc signed (no signing certificate), so the helper can't be installed. Run scripts/setup-signing-identity.sh and rebuild."))
        case .notRegistered, .enabled, .busy:
            EmptyView()
        }
    }
}
