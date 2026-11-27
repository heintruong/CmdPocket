import Foundation
import Testing
@testable import CmdPocketKit

// RFC 6238 Appendix B (8 digits; each algorithm has its own seed length).
@Test func rfc6238Vectors() {
    let seed = Data("1234567890".utf8)
    let cases: [(OTPAccount.Algorithm, Data, [String])] = [
        (.sha1, Data((0..<2).flatMap { _ in seed }), ["94287082", "07081804", "14050471", "89005924", "69279037", "65353130"]),
        (.sha256, Data((0..<3).flatMap { _ in seed }) + seed.prefix(2), ["46119246", "68084774", "67062674", "91819424", "90698825", "77737706"]),
        (.sha512, Data((0..<6).flatMap { _ in seed }) + seed.prefix(4), ["90693936", "25091201", "99943326", "93441116", "38618901", "47863826"]),
    ]
    let times: [TimeInterval] = [59, 1111111109, 1111111111, 1234567890, 2000000000, 20000000000]
    for (algo, key, expected) in cases {
        let a = OTPAccount(issuer: "", name: "", secret: key, algorithm: algo, digits: 8)
        #expect(times.map { a.code(at: Date(timeIntervalSince1970: $0)) } == expected, "\(algo)")
    }
    let six = OTPAccount(issuer: "", name: "", secret: Data((0..<2).flatMap { _ in seed }))
    #expect(six.code(at: Date(timeIntervalSince1970: 1111111109)) == "081804")   // leading zero kept
    #expect(six.secondsLeft(at: Date(timeIntervalSince1970: 59)) == 1)
}

@Test func base32() {
    #expect(OTPImport.base32("MZXW6YTBOI======") == Data("foobar".utf8))
    #expect(OTPImport.base32("mzxw 6ytb-oi") == Data("foobar".utf8))
    #expect(OTPImport.base32("GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ") == Data("12345678901234567890".utf8))
    #expect(OTPImport.base32("MZ1W") == nil)
}

@Test func otpauthURI() throws {
    let r = try OTPImport.parse("otpauth://totp/ACME%20Co:john@example.com?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&issuer=ACME%20Co&digits=8&algorithm=SHA256")
    #expect(r.skipped == 0)
    #expect(r.accounts == [OTPAccount(issuer: "ACME Co", name: "john@example.com", secret: Data("12345678901234567890".utf8),
                                      algorithm: .sha256, digits: 8)])
    #expect(r.accounts[0].label == "ACME Co (john@example.com)")
    #expect(try OTPImport.parse("otpauth://totp/bob?secret=MZXW6YTBOI").accounts[0].label == "bob")
    #expect(throws: OTPImport.Failure.unsupported("hotp")) { try OTPImport.parse("otpauth://hotp/x?secret=MZXW6YTBOI&counter=1") }
    #expect(throws: OTPImport.Failure.badSecret) { try OTPImport.parse("otpauth://totp/x?secret=") }
    #expect(throws: OTPImport.Failure.notOTP) { try OTPImport.parse("https://example.com") }
}

/// Google Authenticator export: one TOTP account and one HOTP account (skipped).
@Test func migrationPayload() throws {
    func varint(_ v: UInt64) -> [UInt8] {
        var v = v, out: [UInt8] = []
        while v >= 0x80 { out.append(UInt8(v & 0x7F) | 0x80); v >>= 7 }
        return out + [UInt8(v)]
    }
    func bytes(_ f: UInt64, _ d: [UInt8]) -> [UInt8] { varint(f << 3 | 2) + varint(UInt64(d.count)) + d }
    func int(_ f: UInt64, _ v: UInt64) -> [UInt8] { varint(f << 3) + varint(v) }
    let secret = Array("12345678901234567890".utf8)
    let totp = bytes(1, secret) + bytes(2, Array("Google:me@gmail.com".utf8)) + bytes(3, Array("Google".utf8))
        + int(4, 1) + int(5, 1) + int(6, 2)
    let hotp = bytes(1, secret) + bytes(2, Array("counter".utf8)) + int(6, 1) + int(7, 5)
    let payload = Data(bytes(1, totp) + bytes(1, hotp) + int(2, 1) + int(3, 1) + int(4, 0) + int(5, 12345))
    let b64 = payload.base64EncodedString()
    let enc = b64.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!

    for uri in ["otpauth-migration://offline?data=\(enc)", "otpauth-migration://offline?data=\(b64.replacingOccurrences(of: "=", with: ""))"] {
        let r = try OTPImport.parse(uri)
        #expect(r.skipped == 1)
        #expect(r.accounts == [OTPAccount(issuer: "Google", name: "me@gmail.com", secret: Data(secret))])
    }
    #expect(throws: OTPImport.Failure.notOTP) { try OTPImport.parse("otpauth-migration://offline?data=AAAA") }
}
