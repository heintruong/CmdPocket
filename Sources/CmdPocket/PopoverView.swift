import AppKit
import CmdPocketKit
import SwiftUI

// MARK: shared copy (UI §11)

extension ModuleID {
    var title: String {
        switch self {
        case .windows: return L("Cửa sổ", "Windows")
        case .altTab: return L("Chuyển cửa sổ", "Window Switcher")
        case .finder: return "Finder"
        case .screenshot: return L("Chụp màn hình", "Screenshot")
        case .keepAwake: return L("Giữ máy thức", "Stay Awake")
        }
    }

    var symbol: String {
        switch self {
        case .windows: return "rectangle.split.2x1"
        case .altTab: return "rectangle.on.rectangle"
        case .finder: return "scissors"
        case .screenshot: return "camera.viewfinder"
        case .keepAwake: return "sun.max"
        }
    }

    var desc: String {
        switch self {
        case .windows: return L("Chia nửa, góc, phóng to và xếp chồng cửa sổ bằng phím tắt.", "Snap, maximize and cascade windows with shortcuts.")
        case .altTab: return L("Chuyển qua từng cửa sổ bằng ⌘Tab hoặc vuốt 3 ngón.", "Switch between individual windows with ⌘Tab or a 3-finger swipe.")
        case .finder: return L("Cắt và dán file trong Finder bằng ⌘X, ⌘V.", "Cut and paste files in Finder with ⌘X and ⌘V.")
        case .screenshot: return L("Chụp một vùng, chú thích rồi chép hoặc lưu.", "Capture an area, annotate it, then copy or save.")
        case .keepAwake: return L("Giữ màn hình sáng và giữ máy chạy khi gập nắp.", "Keep the display on and the Mac running with the lid closed.")
        }
    }

    /// Accessibility is needed by M1–M4, Screen Recording by M4 (UI §3).
    var needsAccessibility: Bool { self != .keepAwake }
}

extension Action {
    var title: String {
        switch self {
        case .snapLeft: return L("Nửa trái", "Left Half")
        case .snapRight: return L("Nửa phải", "Right Half")
        case .snapTop: return L("Nửa trên", "Top Half")
        case .snapBottom: return L("Nửa dưới", "Bottom Half")
        case .maximize: return L("Phóng to", "Maximize")
        case .center: return L("Căn giữa", "Center")
        case .cornerTL: return L("Góc trên trái", "Top Left")
        case .cornerTR: return L("Góc trên phải", "Top Right")
        case .cornerBL: return L("Góc dưới trái", "Bottom Left")
        case .cornerBR: return L("Góc dưới phải", "Bottom Right")
        case .restore: return L("Khôi phục khung cũ", "Restore Previous Frame")
        case .nextDisplay: return L("Sang màn hình kế", "Next Display")
        case .prevDisplay: return L("Sang màn hình trước", "Previous Display")
        case .cascadeForward: return L("Xếp chồng từ trên trái", "Cascade from Top Left")
        case .cascadeBackward: return L("Xếp chồng từ dưới phải", "Cascade from Bottom Right")
        case .cascadeWider: return L("Cột dọc rộng hơn", "Wider Portrait Column")
        case .cascadeNarrower: return L("Cột dọc hẹp hơn", "Narrower Portrait Column")
        case .swapUp: return L("Đổi chỗ với cửa sổ trên", "Swap with Window Above")
        case .swapDown: return L("Đổi chỗ với cửa sổ dưới", "Swap with Window Below")
        case .altTabCmd, .altTabOpt: return L("Mở trình chuyển cửa sổ", "Open Window Switcher")
        case .finderCut: return L("Cắt", "Cut")
        case .finderPaste: return L("Chuyển mục đã cắt vào đây", "Move Cut Items Here")
        case .screenshot: return L("Chụp vùng màn hình", "Capture Area")
        }
    }
}

enum Copy {
    static let needAX = L("Cần quyền Trợ năng", "Needs Accessibility permission")
    static let needSR = L("Cần quyền Ghi màn hình", "Needs Screen Recording permission")
    static let openSettings = L("Mở Cài đặt", "Open Settings")
    static let noThumbs = L("Chưa có quyền Ghi màn hình: chỉ hiện icon, không có ảnh thu nhỏ.", "No Screen Recording permission: icons only, no thumbnails.")
    // A grant made for an earlier build with another signature stays "on" in the list but doesn't apply to this one.
    static let axStale = L("Đã bật mà vẫn báo thiếu? Xoá CmdPocket khỏi danh sách (−) rồi thêm lại.",
                           "Already on but still listed as missing? Remove CmdPocket from the list (−), then add it again.")
    static let axWhy = L("Cho phím tắt, chia cửa sổ và Finder.", "For shortcuts, window snapping and Finder.")
    static let srRelaunch = L("Có thể cần mở lại CmdPocket sau khi cấp.", "You may need to reopen CmdPocket after granting.")
    static let srWhy = L("Cho chụp màn hình và ảnh thu nhỏ cửa sổ.", "For screenshots and window thumbnails.")
    static let lidWarnShort = L("Vẫn toả nhiệt — đừng bỏ vào balo.", "Still gets warm — keep it out of a bag.")
    static let lidWarn = L("Máy vẫn toả nhiệt khi gập — đừng bỏ vào balo.", "Your Mac still gets warm when closed — don't put it in a bag.")
    static let currentDisplayOnly = L("Chỉ cửa sổ trên màn hình hiện tại", "Only windows on the current display")
    static func switcherTrigger(_ replaceCmdTab: Bool) -> String { replaceCmdTab ? "⌘Tab" : "⌥Tab" }

}

// MARK: small building blocks

struct Card<Content: View>: View {
    let module: ModuleID
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: module.symbol).foregroundStyle(.secondary)
                Text(verbatim: module.title).fontWeight(.semibold)
            }
            .font(.callout)
            content
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
    }
}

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

/// The two keep-awake controls, shared by the popover card and the Settings tab (UI §2.2).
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
            Text(verbatim: model.lidError.map { L("Không cài được trình trợ giúp: ", "Couldn't install the helper: ") + $0 }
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

// MARK: popover (UI §2)

struct PopoverView: View {
    @ObservedObject var model: AppModel
    @AppStorage("module.windows") private var windowsOn = true
    @AppStorage("module.altTab") private var altTabOn = true
    @AppStorage("module.finder") private var finderOn = true
    @AppStorage("module.screenshot") private var screenshotOn = true
    @AppStorage("module.keepAwake") private var keepAwakeOn = true
    @AppStorage("altTab.replaceCmdTab") private var replaceCmdTab = true
    @AppStorage("altTab.swipe") private var swipe = false
    @AppStorage("altTab.currentDisplayOnly") private var currentDisplayOnly = false
    @AppStorage("screenshot.retina") private var retina = false

    private var missingAX: Bool { !model.accessibility && (windowsOn || altTabOn || finderOn || screenshotOn) }
    private var missingSR: Bool { !model.screenRecording && screenshotOn }

    var body: some View {
        // ponytail: no scroll view; all cards fit well under the 640 pt cap. Add one if cards grow.
        VStack(alignment: .leading, spacing: 8) {
            header
            if missingAX || missingSR { permissionCard }
            let b = Settings.bindings
            if windowsOn { windowsCard(b) }
            if altTabOn { altTabCard }
            if screenshotOn { screenshotCard(b) }
            if finderOn { finderCard }
            if keepAwakeOn { Card(module: .keepAwake) { KeepAwakeControls(model: model) } }
            if !(windowsOn || altTabOn || finderOn || screenshotOn || keepAwakeOn) {
                Text(verbatim: L("Chưa bật module nào.", "No modules are turned on.")).foregroundStyle(.secondary)
                Button(L("Mở Cài đặt…", "Open Settings…")) { openSettings() }
            }
            Divider()
            footer
        }
        .padding(12)
        .frame(width: 320)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(verbatim: "CmdPocket").font(.headline)
                Spacer()
                if (missingAX || missingSR) && !model.welcome {
                    Label { Text(verbatim: L("Thiếu quyền", "Permissions needed")) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.orange.opacity(0.15), in: Capsule())
                }
            }
            if model.welcome {
                HintLine(text: L("Chào bạn! Cấp quyền bên dưới để bắt đầu.", "Welcome! Grant the permissions below to get started."))
            }
        }
    }

    private var permissionCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label { Text(verbatim: L("Cần cấp quyền", "Permissions needed")) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                .font(.callout.weight(.semibold))
            if missingAX {
                permRow(L("Trợ năng", "Accessibility"), Copy.axWhy, Permissions.openAccessibility)
                Text(verbatim: Copy.axStale).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if missingSR {
                permRow(L("Ghi màn hình", "Screen Recording"), Copy.srWhy, Permissions.openScreenRecording)
                Text(verbatim: L("Có thể cần mở lại CmdPocket sau khi cấp.", "You may need to reopen CmdPocket after granting."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }

    private func permRow(_ name: String, _ why: String, _ open: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(verbatim: name)
                Spacer()
                Button(Copy.openSettings, action: open).buttonStyle(.bordered).controlSize(.small)
            }
            HintLine(text: why)
        }
    }

    private func windowsCard(_ b: [Action: Hotkey]) -> some View {
        Card(module: .windows) {
            HStack {
                cascadeButton(.cascadeForward, "arrow.down.right", L("Xếp từ trên trái", "From top left"), b)
                cascadeButton(.cascadeBackward, "arrow.up.left", L("Xếp từ dưới phải", "From bottom right"), b)
            }
            .font(.callout)
            .disabled(!model.accessibility)
            if model.accessibility { windowsHint(b).map { HintLine(text: $0) } } else { WarningLine(text: Copy.needAX) }
        }
    }

    private func cascadeButton(_ a: Action, _ symbol: String, _ title: String, _ b: [Action: Hotkey]) -> some View {
        Button {
            MenuBar.shared.close()
            ModuleRegistry.shared.run(a)
        } label: {
            Label { Text(verbatim: title) } icon: { Image(systemName: symbol) }.frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .help(a.title + (b[a].map { " (\($0.display))" } ?? ""))
    }

    /// "⌃⌥[ · ⌃⌥] xếp chồng · ⌃⌥ + mũi tên: chia nửa", unbound parts omitted.
    private func windowsHint(_ b: [Action: Hotkey]) -> String? {
        var parts: [String] = []
        let cascade = [b[.cascadeForward], b[.cascadeBackward]].compactMap { $0?.display }
        if !cascade.isEmpty { parts.append(cascade.joined(separator: " · ") + L(" xếp chồng", " cascade")) }
        if let l = b[.snapLeft] { parts.append(Hotkey.modsDisplay(l.mods) + L(" + mũi tên: chia nửa", " + arrows: halves")) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var altTabCard: some View {
        Card(module: .altTab) {
            if model.accessibility {
                HintLine(text: String(format: L("Mở bằng %@", "Opens with %@"), Copy.switcherTrigger(replaceCmdTab)))
            } else {
                WarningLine(text: Copy.needAX)
            }
            Toggle(isOn: $swipe) { Text(verbatim: L("Vuốt 3 ngón", "3-finger swipe")) }
                .toggleStyle(TrailingSwitch())
                .disabled(!model.accessibility)
            if swipe { HintLine(text: L("Vuốt ngang 3 ngón để chuyển cửa sổ", "Swipe sideways with 3 fingers to switch")) }
            Toggle(isOn: $currentDisplayOnly) { Text(verbatim: Copy.currentDisplayOnly) }
                .toggleStyle(TrailingSwitch())
                .disabled(!model.accessibility)
            if !model.screenRecording { HintLine(text: Copy.noThumbs) }
        }
    }

    private func screenshotCard(_ b: [Action: Hotkey]) -> some View {
        Card(module: .screenshot) {
            HStack {
                Button(Action.screenshot.title) {
                    MenuBar.shared.close()
                    ModuleRegistry.shared.run(.screenshot)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!model.accessibility || !model.screenRecording)
                Spacer()
                if let hk = b[.screenshot] { Text(verbatim: hk.display).foregroundStyle(.secondary) }
            }
            HStack {
                Text(verbatim: L("Cỡ ảnh", "Image size")).font(.callout)
                Picker(selection: $retina) {
                    Text(verbatim: "1x").tag(false)
                    Text(verbatim: L("Gốc Retina", "Full Retina")).tag(true)
                } label: { EmptyView() }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            if !model.screenRecording { WarningLine(text: Copy.needSR) } else if !model.accessibility { WarningLine(text: Copy.needAX) }
        }
    }

    private var finderCard: some View {
        Card(module: .finder) {
            if model.accessibility {
                HintLine(text: L("⌘X cắt · ⌘V chuyển vào thư mục đang mở", "⌘X cuts · ⌘V moves into the open folder"))
                if model.finderCutCount > 0 {
                    HintLine(text: String(format: L("Đang giữ %d mục đã cắt", "%d items cut, ready to move"), model.finderCutCount))
                }
            } else {
                WarningLine(text: Copy.needAX)
            }
        }
    }

    private var footer: some View {
        HStack {
            Button { openSettings() } label: {
                Text(verbatim: L("Cài đặt…", "Settings…")) + Text(verbatim: "  ⌘,").foregroundColor(.secondary)
            }
            .keyboardShortcut(",", modifiers: .command)
            Spacer()
            Button { NSApp.terminate(nil) } label: {
                Text(verbatim: L("Thoát", "Quit")) + Text(verbatim: " ⌘Q").foregroundColor(.secondary)
            }
            .keyboardShortcut("q", modifiers: .command)
        }
        .buttonStyle(.borderless)
    }

    private func openSettings() {
        MenuBar.shared.close()
        SettingsWindow.shared.show()
    }
}
