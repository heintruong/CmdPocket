import CryptoKit
import Foundation

/// One TOTP account. HOTP is not supported: Google Authenticator's export marks it and we skip it.
public struct OTPAccount: Codable, Equatable, Sendable {
    public enum Algorithm: String, Codable, Sendable { case sha1, sha256, sha512 }
    public var issuer: String
    public var name: String
    public var secret: Data
    public var algorithm: Algorithm = .sha1
    public var digits = 6
    public var period = 30

    public init(issuer: String, name: String, secret: Data, algorithm: Algorithm = .sha1, digits: Int = 6, period: Int = 30) {
        self.issuer = issuer; self.name = name; self.secret = secret
        self.algorithm = algorithm; self.digits = digits; self.period = period
    }

    public var label: String { issuer.isEmpty ? name : name.isEmpty || name == issuer ? issuer : "\(issuer) (\(name))" }

    /// RFC 6238 (RFC 4226 dynamic truncation).
    public func code(at date: Date) -> String {
        var counter = UInt64(max(0, date.timeIntervalSince1970) / Double(period)).bigEndian
        let msg = Data(bytes: &counter, count: 8), key = SymmetricKey(data: secret)
        let mac: [UInt8] = switch algorithm {
        case .sha1: Array(HMAC<Insecure.SHA1>.authenticationCode(for: msg, using: key))
        case .sha256: Array(HMAC<SHA256>.authenticationCode(for: msg, using: key))
        case .sha512: Array(HMAC<SHA512>.authenticationCode(for: msg, using: key))
        }
        let o = Int(mac[mac.count - 1] & 0x0F)
        let bin = UInt32(mac[o] & 0x7F) << 24 | UInt32(mac[o + 1]) << 16 | UInt32(mac[o + 2]) << 8 | UInt32(mac[o + 3])
        var pow10: UInt32 = 1
        for _ in 0..<digits { pow10 &*= 10 }
        let s = String(bin % pow10)
        return String(repeating: "0", count: digits - s.count) + s
    }

    public func secondsLeft(at date: Date) -> Int { period - Int(date.timeIntervalSince1970) % period }
}

public enum OTPImport {
    public enum Failure: Error, Equatable { case notOTP, badSecret, unsupported(String) }

    /// `otpauth://totp/…` or Google Authenticator's `otpauth-migration://offline?data=…`. HOTP entries in a migration
    /// payload are skipped (the count is returned); a lone HOTP URI throws.
    public static func parse(_ text: String) throws -> (accounts: [OTPAccount], skipped: Int) {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let c = URLComponents(string: s), let scheme = c.scheme?.lowercased() else { throw Failure.notOTP }
        let q = Dictionary((c.queryItems ?? []).map { ($0.name.lowercased(), $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        switch scheme {
        case "otpauth":
            guard c.host?.lowercased() == "totp" else { throw Failure.unsupported(c.host ?? "") }
            guard let secret = base32(q["secret"] ?? ""), !secret.isEmpty else { throw Failure.badSecret }
            // Path "/Issuer:name" (already percent-decoded); the issuer parameter wins when both are present.
            let path = String(c.path.dropFirst())
            let parts = path.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            let name = parts.last ?? "", issuer = q["issuer"].flatMap { $0.isEmpty ? nil : $0 } ?? (parts.count == 2 ? parts[0] : "")
            let algo = OTPAccount.Algorithm(rawValue: (q["algorithm"] ?? "sha1").lowercased()) ?? .sha1
            let digits = Int(q["digits"] ?? "") ?? 6, period = Int(q["period"] ?? "") ?? 30
            guard (6...8).contains(digits), period > 0 else { throw Failure.unsupported("digits/period") }
            return ([OTPAccount(issuer: issuer, name: name, secret: secret, algorithm: algo, digits: digits, period: period)], 0)
        case "otpauth-migration":
            // Standard base64, percent-encoded or raw (URLComponents keeps a raw '+'), padding optional.
            guard let b64 = q["data"],
                  let data = Data(base64Encoded: b64 + String(repeating: "=", count: (4 - b64.count % 4) % 4))
            else { throw Failure.notOTP }
            return try migration(data)
        default:
            throw Failure.notOTP
        }
    }

    /// RFC 4648 base32, case-insensitive, ignoring spaces, dashes and padding.
    public static func base32(_ s: String) -> Data? {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567".utf8)
        var out = Data(), buffer: UInt32 = 0, bits = 0
        for ch in s.uppercased().utf8 where ch != 0x3D && ch != 0x20 && ch != 0x2D {
            guard let v = alphabet.firstIndex(of: ch) else { return nil }
            buffer = buffer << 5 | UInt32(v)
            bits += 5
            if bits >= 8 { bits -= 8; out.append(UInt8(truncatingIfNeeded: buffer >> UInt32(bits))) }
        }
        return out
    }

    /// Google Authenticator MigrationPayload (protobuf): field 1 = repeated OtpParameters { 1 secret, 2 name, 3 issuer,
    /// 4 algorithm (1 SHA1, 2 SHA256, 3 SHA512, 4 MD5), 5 digits (1 six, 2 eight), 6 type (1 HOTP, 2 TOTP) }.
    static func migration(_ data: Data) throws -> (accounts: [OTPAccount], skipped: Int) {
        var accounts: [OTPAccount] = [], skipped = 0
        for (field, value) in try fields(data) where field == 1 {
            guard case .bytes(let entry) = value else { continue }
            var a = OTPAccount(issuer: "", name: "", secret: Data()), type: UInt64 = 2, md5 = false
            for (f, v) in try fields(entry) {
                switch (f, v) {
                case (1, .bytes(let b)): a.secret = b
                case (2, .bytes(let b)): a.name = String(decoding: b, as: UTF8.self)
                case (3, .bytes(let b)): a.issuer = String(decoding: b, as: UTF8.self)
                case (4, .varint(let n)): a.algorithm = n == 2 ? .sha256 : n == 3 ? .sha512 : .sha1; md5 = n == 4
                case (5, .varint(let n)): a.digits = n == 2 ? 8 : 6
                case (6, .varint(let n)): type = n
                default: break
                }
            }
            // GA puts "Issuer:name" in name as well; keep just the name part.
            if !a.issuer.isEmpty, a.name.hasPrefix(a.issuer + ":") { a.name = String(a.name.dropFirst(a.issuer.count + 1)) }
            if type == 1 || md5 || a.secret.isEmpty { skipped += 1 } else { accounts.append(a) }
        }
        guard !accounts.isEmpty || skipped > 0 else { throw Failure.notOTP }
        return (accounts, skipped)
    }

    enum Value { case varint(UInt64), bytes(Data) }

    /// Minimal protobuf reader: varint and length-delimited fields; fixed32/64 skipped.
    static func fields(_ data: Data) throws -> [(Int, Value)] {
        let b = [UInt8](data)
        var i = 0, out: [(Int, Value)] = []
        func varint() throws -> UInt64 {
            var r: UInt64 = 0, shift: UInt64 = 0
            while true {
                guard i < b.count, shift < 64 else { throw Failure.notOTP }
                let x = b[i]; i += 1
                r |= UInt64(x & 0x7F) << shift
                if x & 0x80 == 0 { return r }
                shift += 7
            }
        }
        while i < b.count {
            let key = try varint(), field = Int(key >> 3)
            switch key & 7 {
            case 0: out.append((field, .varint(try varint())))
            case 2:
                let n = try varint()
                guard n <= UInt64(b.count - i) else { throw Failure.notOTP }
                out.append((field, .bytes(Data(b[i..<i + Int(n)]))))
                i += Int(n)
            case 1: i += 8
            case 5: i += 4
            default: throw Failure.notOTP
            }
        }
        guard i == b.count else { throw Failure.notOTP }
        return out
    }
}
