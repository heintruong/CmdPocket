import AppKit
import CmdPocketKit
import SwiftUI

/// 2FA codes window, opened after the vault unlocks; closes itself when the vault locks (OTPModule.lock).
/// Double-click a row to copy; ⌘/⇧-click (or ⌘A) to select several, then Delete / the trash button to remove them.
final class OTPWindow: NSObject, NSWindowDelegate {
    static let shared = OTPWindow()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: OTPList(otp: ModuleRegistry.shared.otp)))
            w.styleMask = [.titled, .closable, .resizable]
            w.title = L("Mã 2FA", "2FA Codes")
            w.setContentSize(NSSize(width: 420, height: 420))
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func close() { window?.close() }

    func windowWillClose(_ n: Notification) {
        window?.contentViewController = nil
        window = nil
    }
}

private struct OTPList: View {
    @ObservedObject var otp: OTPModule
    @State private var selection = Set<Int>()

    var body: some View {
        let accounts = otp.accounts ?? []
        VStack(spacing: 0) {
            if accounts.isEmpty {
                Text(L("Chưa có tài khoản. Thêm bằng ảnh QR hoặc camera trong menu.", "No accounts yet. Add one from a QR image or the camera in the menu."))
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity).padding()
            } else {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    List(selection: $selection) {
                        ForEach(accounts.indices, id: \.self) { i in
                            let a = accounts[i]
                            HStack {
                                Image(systemName: "key").foregroundStyle(.secondary)
                                Text(a.label).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Text(OTPModule.format(a.code(at: ctx.date))).font(.body.monospacedDigit().weight(.medium))
                                Text("\(a.secondsLeft(at: ctx.date))s").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                                    .frame(width: 30, alignment: .trailing)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    .contextMenu(forSelectionType: Int.self) { ids in
                        Button(L("Chép mã", "Copy Code")) { if let i = ids.first { otp.copy(accounts[i]) } }.disabled(ids.count != 1)
                        Button(L("Xoá…", "Remove…"), role: .destructive) { remove(ids, accounts) }
                    } primaryAction: { ids in
                        if ids.count == 1, let i = ids.first { otp.copy(accounts[i]) }
                    }
                    .onDeleteCommand { remove(selection, accounts) }
                }
            }
            Divider()
            HStack {
                Button { remove(selection, accounts) } label: {
                    Label(L("Xoá (\(selection.count))", "Remove (\(selection.count))"), systemImage: "trash")
                }
                .disabled(selection.isEmpty)
                Spacer()
                Text(L("Nháy đúp để chép · ⌘-bấm chọn nhiều", "Double-click to copy · ⌘-click to select several"))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button { otp.lock() } label: { Label(L("Khoá", "Lock"), systemImage: "lock") }
            }
            .padding(10)
        }
        .frame(minWidth: 380, minHeight: 240)
        .onChange(of: otp.accounts) { selection = [] }
    }

    private func remove(_ ids: Set<Int>, _ accounts: [OTPAccount]) {
        let targets = ids.sorted().compactMap { accounts.indices.contains($0) ? accounts[$0] : nil }
        if !targets.isEmpty { otp.remove(targets) }
    }
}
