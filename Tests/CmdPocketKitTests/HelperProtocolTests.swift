import Foundation
import Testing
@testable import CmdPocketKit

@Test func helperRequirementPinsIdentifierAndLeafCert() {
    let sha1 = Data((0..<20).map { UInt8($0 * 13) })
    #expect(Helper.requirement(leafCertSHA1: sha1) ==
        "identifier \"com.heintruong.cmdpocket\" and certificate leaf = H\"000d1a2734414e5b6875828f9ca9b6c3d0ddeaf7\"")
}

@Test func helperRequirementRefusesAdHoc() {
    #expect(Helper.requirement(leafCertSHA1: nil) == nil)          // ad-hoc: no certificate
    #expect(Helper.requirement(leafCertSHA1: Data([1, 2, 3])) == nil)  // not a SHA-1
}
