import AppKit
import Security

/// "Kiểm tra cập nhật…" (menu): latest release of the public CmdPocket-releases repo → download its `CmdPocket.zip` →
/// install only if it is signed with the same certificate as this copy (our designated requirement) → swap the bundle
/// in place → relaunch. Manual only: no timer, no background check (idle stays at 0 %).
enum Updater {
    private static let latest = URL(string: "https://api.github.com/repos/heintruong/CmdPocket-releases/releases/latest")!
    private static var busy = false

    private struct Release: Decodable {
        struct Asset: Decodable { let name: String, browser_download_url: URL }
        let tag_name: String, body: String?, assets: [Asset]
    }
    private struct Failure: Error { let message: String }

    static var current: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }

    @MainActor static func check() {
        guard !busy else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                var req = URLRequest(url: latest, timeoutInterval: 15)
                req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                let (data, resp) = try await URLSession.shared.data(for: req)
                guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
                    throw Failure(message: L("GitHub không trả lời. Thử lại sau.", "GitHub didn't respond. Try again later."))
                }
                let r = try JSONDecoder().decode(Release.self, from: data)
                let version = r.tag_name.hasPrefix("v") ? String(r.tag_name.dropFirst()) : r.tag_name
                guard version.compare(current, options: .numeric) == .orderedDescending else {
                    return alert(L("Bạn đang dùng bản mới nhất", "You're up to date"), "CmdPocket \(current)")
                }
                guard let zip = r.assets.first(where: { $0.name == "CmdPocket.zip" })?.browser_download_url else {
                    throw Failure(message: L("Bản \(version) chưa có file CmdPocket.zip.", "Release \(version) has no CmdPocket.zip."))
                }
                // Release notes are Markdown: keep the text, drop the ** and `.
                let notes = r.body.flatMap { try? AttributedString(markdown: $0, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) }
                    .map { String($0.characters) } ?? ""
                let a = NSAlert()
                a.messageText = L("Đã có CmdPocket \(version)", "CmdPocket \(version) is available")
                a.informativeText = L("Bạn đang dùng bản \(current).", "You have \(current).") + "\n\n" + notes.prefix(1200)
                a.addButton(withTitle: L("Cập nhật và mở lại", "Update and Relaunch"))
                a.addButton(withTitle: L("Để sau", "Later"))
                NSApp.activate(ignoringOtherApps: true)
                guard a.runModal() == .alertFirstButtonReturn else { return }
                Toast.show(symbol: "arrow.down.circle", L("Đang tải bản cập nhật…", "Downloading the update…"))
                try await install(zip, version: version)
            } catch let f as Failure {
                alert(L("Không cập nhật được", "Couldn't update"), f.message)
            } catch {
                alert(L("Không cập nhật được", "Couldn't update"), error.localizedDescription)
            }
        }
    }

    @MainActor private static func install(_ url: URL, version: String) async throws {
        let fm = FileManager.default, app = Bundle.main.bundleURL
        guard fm.isWritableFile(atPath: app.deletingLastPathComponent().path) else {
            throw Failure(message: L("Không ghi được vào \(app.deletingLastPathComponent().path). Hãy tải bản mới từ trang phát hành.",
                                     "Can't write to \(app.deletingLastPathComponent().path). Download the new version from the releases page."))
        }
        // On the app's volume, so the swap below is a rename, never a half-copied bundle.
        let work = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? fm.removeItem(at: work) }
        let (tmp, resp) = try await URLSession.shared.download(from: url)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
            throw Failure(message: L("Tải bản cập nhật không thành công.", "The download failed."))
        }
        let zip = work.appendingPathComponent("CmdPocket.zip")
        try fm.moveItem(at: tmp, to: zip)
        let ditto = try Process.run(URL(fileURLWithPath: "/usr/bin/ditto"), arguments: ["-x", "-k", zip.path, work.path])
        ditto.waitUntilExit()   // ~1.5 MB: a fraction of a second
        let new = work.appendingPathComponent("CmdPocket.app")
        guard ditto.terminationStatus == 0, signedLikeMe(new) else {
            throw Failure(message: L("Bản tải về không có chữ ký khớp với CmdPocket đang chạy nên đã bị huỷ.",
                                     "The download isn't signed like this copy of CmdPocket, so it was discarded."))
        }
        guard Bundle(url: new)?.infoDictionary?["CFBundleShortVersionString"] as? String == version else {
            throw Failure(message: L("Bản tải về không phải bản \(version).", "The download isn't version \(version)."))
        }
        _ = try fm.replaceItemAt(app, withItemAt: new)
        Log.write("update installed \(current) -> \(version)")
        // Reopen once this process is gone (one instance at a time: event tap, status item, helper); then a normal
        // terminate so the modules clean up. The path goes in as $0, never into the script text.
        let pid = ProcessInfo.processInfo.processIdentifier
        try Process.run(URL(fileURLWithPath: "/bin/sh"),
                        arguments: ["-c", "while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done; exec /usr/bin/open \"$0\"", app.path])
        NSApp.terminate(nil)
    }

    /// The download satisfies this copy's designated requirement: same bundle id and same signing certificate
    /// (self-signed leaf hash), all architectures and nested code (the helper) valid. An ad-hoc build matches nothing.
    private static func signedLikeMe(_ app: URL) -> Bool {
        var me: SecCode?, meStatic: SecStaticCode?, req: SecRequirement?, new: SecStaticCode?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me,
              SecCodeCopyStaticCode(me, [], &meStatic) == errSecSuccess, let meStatic,
              SecCodeCopyDesignatedRequirement(meStatic, [], &req) == errSecSuccess, let req,
              SecStaticCodeCreateWithPath(app as CFURL, [], &new) == errSecSuccess, let new else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        return SecStaticCodeCheckValidity(new, flags, req) == errSecSuccess
    }
}
