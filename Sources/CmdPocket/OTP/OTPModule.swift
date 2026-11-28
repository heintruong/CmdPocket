import AppKit
import CmdPocketKit
import Combine
import CryptoKit
import LocalAuthentication

/// 2FA codes. Secrets live in one file sealed with AES-GCM under a key derived (ECDH + HKDF) from a Secure Enclave key
/// that requires user presence (Touch ID or the login password) for every use, so the file and the key blob are useless
/// off this Mac or without the user. No Keychain: works with the self-signed build, no entitlements.
/// Unlocked = decrypted accounts in memory, for `unlockedFor` seconds or until sleep / screen lock / user switch.
final class OTPModule: Module, ObservableObject {
    let id = ModuleID.otp
    static let unlockedFor: TimeInterval = 90

    /// nil = locked. Main thread.
    @Published private(set) var accounts: [OTPAccount]?
    private var waiters: [() -> Void]?          // non-nil while a Touch ID prompt is up
    private var lockTimer: Timer?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    private static let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("CmdPocket")
    private static let keyURL = dir.appendingPathComponent("otp-key.bin")      // SE key blob (dataRepresentation)
    private static let vaultURL = dir.appendingPathComponent("otp-vault.bin")  // ephemeral pubkey (65 B) + AES-GCM box
    private static let info = Data("CmdPocket OTP vault v1".utf8)

    var hasVault: Bool { FileManager.default.fileExists(atPath: Self.vaultURL.path) }

    func start() {
        let ws = NSWorkspace.shared.notificationCenter, dn = DistributedNotificationCenter.default()
        for n in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            observers.append((ws, ws.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in self?.lock() }))
        }
        observers.append((dn, dn.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in self?.lock() }))
    }

    func stop() {
        lock()
        for (c, o) in observers { c.removeObserver(o) }
        observers = []
    }

    func handle(_ action: Action, event: CGEvent?) {}

    func lock() {
        accounts = nil
        lockTimer?.invalidate()
        lockTimer = nil
        OTPWindow.shared.close()
    }

    /// Runs `then` once unlocked (immediately when already unlocked). A cancelled prompt drops it silently.
    func unlock(then: @escaping () -> Void) {
        if accounts != nil { return then() }
        if waiters != nil { waiters!.append(then); return }
        waiters = [then]
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try Self.open() }
            DispatchQueue.main.async { [self] in
                let w = waiters ?? []
                waiters = nil
                // The Touch ID prompt takes activation; when it closes macOS re-activates the previous app and our
                // camera / codes window drops behind it. Bring ours back.
                if NSApp.windows.contains(where: { $0.isVisible && $0.styleMask.contains(.titled) }) {
                    NSApp.activate(ignoringOtherApps: true)
                }
                switch result {
                case .success(let a):
                    accounts = a
                    lockTimer?.invalidate()
                    lockTimer = Timer.scheduledTimer(withTimeInterval: Self.unlockedFor, repeats: false) { [weak self] _ in self?.lock() }
                    w.forEach { $0() }
                case .failure(let e):
                    if let la = e as? LAError, [.userCancel, .appCancel, .systemCancel].contains(la.code) { return }
                    Log.write("otp unlock_failed \(e)")
                    alert(L("Không mở được kho mã 2FA", "Couldn't open the 2FA vault"), "\(e.localizedDescription)")
                }
            }
        }
    }

    /// Adds accounts not already stored (same secret, issuer and name); returns how many were new.
    func add(_ new: [OTPAccount], done: @escaping (Int) -> Void) {
        unlock { [self] in
            var all = accounts ?? []
            let fresh = new.reduce(into: [OTPAccount]()) { r, a in
                if !all.contains(where: { $0.secret == a.secret && $0.issuer == a.issuer && $0.name == a.name }) && !r.contains(a) { r.append(a) }
            }
            guard !fresh.isEmpty else { return done(0) }
            all += fresh
            do {
                try Self.save(all)
                accounts = all
                done(fresh.count)
            } catch {
                Log.write("otp save_failed \(error)")
                alert(L("Không lưu được tài khoản 2FA", "Couldn't save the 2FA accounts"), error.localizedDescription)
            }
        }
    }

    /// Confirm, then remove `targets`. The removal re-enters `unlock` so a vault that locked while the alert was up is
    /// reopened (and re-read) instead of being saved as empty.
    func remove(_ targets: [OTPAccount]) {
        guard !targets.isEmpty else { return }
        let confirm = NSAlert()
        confirm.messageText = targets.count == 1 ? L("Xoá \(targets[0].label)?", "Remove \(targets[0].label)?")
                                                 : L("Xoá \(targets.count) tài khoản 2FA?", "Remove \(targets.count) 2FA accounts?")
        confirm.informativeText = (targets.count > 1 ? targets.map { "• " + $0.label }.joined(separator: "\n") + "\n\n" : "")
            + L("CmdPocket sẽ không hiện mã của các tài khoản này nữa và không hoàn tác được. Tài khoản trên điện thoại không bị ảnh hưởng.",
                "CmdPocket will stop showing codes for these accounts. This can't be undone. Your phone is not affected.")
        confirm.addButton(withTitle: L("Xoá", "Remove")).hasDestructiveAction = true
        confirm.addButton(withTitle: L("Huỷ", "Cancel"))
        NSApp.activate(ignoringOtherApps: true)
        guard confirm.runModal() == .alertFirstButtonReturn else { return }
        unlock { [self] in
            guard let all = accounts else { return }
            let kept = all.filter { !targets.contains($0) }
            guard kept.count < all.count else { return }
            do {
                try Self.save(kept)
                accounts = kept
                let n = all.count - kept.count
                Toast.show(symbol: "trash", n == 1 ? L("Đã xoá \(targets[0].label)", "Removed \(targets[0].label)")
                                                   : L("Đã xoá \(n) tài khoản", "Removed \(n) accounts"))
            } catch {
                Log.write("otp save_failed \(error)")
                alert(L("Không xoá được tài khoản 2FA", "Couldn't remove the 2FA accounts"), error.localizedDescription)
            }
        }
    }

    /// Parses QR payloads / pasted URIs and adds what they hold, then reports in a toast (or an alert when nothing was usable).
    func importPayloads(_ payloads: [String], done: ((Int) -> Void)? = nil) {
        var found: [OTPAccount] = [], skipped = 0
        for p in payloads {
            if let r = try? OTPImport.parse(p) { found += r.accounts; skipped += r.skipped }
        }
        guard !found.isEmpty else {
            if done == nil {
                alert(L("Không tìm thấy mã 2FA", "No 2FA account found"),
                      skipped > 0 ? L("Chỉ có tài khoản HOTP (theo bộ đếm), chưa hỗ trợ.", "Only counter-based (HOTP) accounts, not supported.")
                                  : L("Cần mã QR otpauth:// hoặc mã xuất từ Google Authenticator.", "Needs an otpauth:// QR code or a Google Authenticator export."))
            }
            return
        }
        add(found) { n in
            var msg = L("Đã thêm \(n) tài khoản", "Added \(n) account\(n == 1 ? "" : "s")")
            if n < found.count { msg += L(", \(found.count - n) đã có", ", \(found.count - n) already there") }
            if skipped > 0 { msg += L(", bỏ qua \(skipped) HOTP", ", skipped \(skipped) HOTP") }
            Toast.show(symbol: "key.fill", msg)
            done?(n)
        }
    }

    /// One "Add Code…" menu row: pick the source here.
    func chooseAdd() {
        let a = NSAlert()
        a.messageText = L("Thêm mã 2FA", "Add 2FA Code")
        a.informativeText = L("Google Authenticator: ⋮ › Chuyển tài khoản › Xuất tài khoản để lấy mã QR.",
                              "Google Authenticator: ⋮ › Transfer accounts › Export accounts shows the QR codes.")
        a.addButton(withTitle: L("Từ ảnh QR…", "From QR Image…"))
        a.addButton(withTitle: L("Quét bằng camera…", "Scan with Camera…"))
        a.addButton(withTitle: L("Dán link otpauth://", "Paste otpauth:// Link"))
        a.addButton(withTitle: L("Huỷ", "Cancel")).keyEquivalent = "\u{1b}"
        NSApp.activate(ignoringOtherApps: true)
        switch a.runModal() {
        case .alertFirstButtonReturn: importImages()
        case .alertSecondButtonReturn: QRScanner.show()
        case .alertThirdButtonReturn: importClipboard()
        default: break
        }
    }

    func importImages() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.message = L("Chọn ảnh chụp mã QR (có thể chọn nhiều ảnh)", "Choose screenshots of QR codes (several allowed)")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return }
        let payloads = panel.urls.flatMap(QR.read(url:))
        guard !payloads.isEmpty else {
            return alert(L("Không đọc được mã QR trong ảnh", "No QR code found in the image"),
                         L("Thử ảnh rõ hơn, chụp trọn mã QR.", "Try a sharper image that shows the whole code."))
        }
        importPayloads(payloads)
    }

    func importClipboard() {
        guard let s = NSPasteboard.general.string(forType: .string) else { return importPayloads([]) }
        importPayloads(s.split(whereSeparator: \.isNewline).map(String.init))
    }

    /// Copies the current code; marked concealed (clipboard managers skip it) and cleared after 30 s if still ours.
    func copy(_ a: OTPAccount) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(a.code(at: Date()), forType: .string)
        pb.setString("", forType: .init("org.nspasteboard.ConcealedType"))
        let change = pb.changeCount
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { if pb.changeCount == change { pb.clearContents() } }
        Toast.show(symbol: "doc.on.clipboard", L("Đã chép mã \(a.label)", "Copied code for \(a.label)"))
    }

    static func format(_ code: String) -> String {
        let mid = code.index(code.startIndex, offsetBy: code.count / 2)
        return code[..<mid] + " " + code[mid...]
    }

    // MARK: vault file

    private static func key(context: LAContext? = nil) throws -> SecureEnclave.P256.KeyAgreement.PrivateKey {
        if let blob = try? Data(contentsOf: keyURL) {
            return try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: blob, authenticationContext: context)
        }
        var err: Unmanaged<CFError>?
        guard let ac = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                                                       [.privateKeyUsage, .userPresence], &err) else { throw err!.takeRetainedValue() as Error }
        let k = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: ac)
        try write(k.dataRepresentation, to: keyURL)
        return k
    }

    /// Background queue: shows the Touch ID / password prompt. No vault yet → empty (and no prompt).
    private static func open() throws -> [OTPAccount] {
        guard let blob = try? Data(contentsOf: vaultURL) else { return [] }
        let ctx = LAContext()
        ctx.localizedReason = L("hiện mã 2FA", "show your 2FA codes")
        let eph = try P256.KeyAgreement.PublicKey(x963Representation: blob.prefix(65))
        let shared = try key(context: ctx).sharedSecretFromKeyAgreement(with: eph)
        let plain = try AES.GCM.open(AES.GCM.SealedBox(combined: blob.dropFirst(65)), using: symmetric(shared, blob.prefix(65)))
        return try JSONDecoder().decode([OTPAccount].self, from: plain)
    }

    /// Needs only the public key: no prompt.
    private static func save(_ accounts: [OTPAccount]) throws {
        let eph = P256.KeyAgreement.PrivateKey(), pub = eph.publicKey.x963Representation
        let shared = try eph.sharedSecretFromKeyAgreement(with: key().publicKey)
        let box = try AES.GCM.seal(try JSONEncoder().encode(accounts), using: symmetric(shared, pub))
        try write(pub + box.combined!, to: vaultURL)
    }

    private static func symmetric(_ s: SharedSecret, _ salt: Data) -> SymmetricKey {
        s.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt, sharedInfo: info, outputByteCount: 32)
    }

    private static func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

func alert(_ title: String, _ text: String) {
    let a = NSAlert()
    a.messageText = title
    a.informativeText = text
    NSApp.activate(ignoringOtherApps: true)
    a.runModal()
}
