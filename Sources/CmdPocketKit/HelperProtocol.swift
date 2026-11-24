import Foundation

/// XPC contract between the app and the root helper (ARCHITECTURE §9). Nothing else is exported.
@objc(CmdPocketHelperProtocol) public protocol HelperProtocol {
    /// Disable (on) or restore (off) system sleep, clamshell included. Reply: the setting now matches `on`.
    func set(on: Bool, reply: @escaping (Bool) -> Void)
    /// Current SleepDisabled value as the helper sees it.
    func state(reply: @escaping (Bool) -> Void)
}

public enum Helper {
    public static let machService = "com.heintruong.cmdpocket.helper"
    public static let plistName = "com.heintruong.cmdpocket.helper.plist"
    public static let appIdentifier = "com.heintruong.cmdpocket"

    /// Code requirement the helper demands from callers: our app identifier, signed by the same leaf
    /// certificate as the helper itself. nil (no certificate = ad-hoc) → the helper refuses everyone.
    public static func requirement(leafCertSHA1 sha1: Data?) -> String? {
        guard let sha1, sha1.count == 20 else { return nil }
        let hex = sha1.map { String(format: "%02x", $0) }.joined()
        return "identifier \"\(appIdentifier)\" and certificate leaf = H\"\(hex)\""
    }
}
