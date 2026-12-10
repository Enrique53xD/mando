import XCTest

/// Pure logic, no app or Mac needed: -only-testing:MacRemoteUITests/HostKeyTrustTests
final class HostKeyTrustTests: XCTestCase {
    func testTrustOnFirstUse() {
        let key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAABAgMEBQYHCAkKCwwNDg8QERITFBUWFxgZGhscHR4f"
        let fingerprint = HostKeyTrust.fingerprint(key)
        XCTAssertTrue(fingerprint.hasPrefix("SHA256:"))
        XCTAssertEqual(fingerprint, HostKeyTrust.fingerprint(key + " comment"))
        XCTAssertTrue(HostKeyTrust.accepts(fingerprint, stored: nil), "first use")
        XCTAssertTrue(HostKeyTrust.accepts(fingerprint, stored: fingerprint), "same key")
        let other = HostKeyTrust.fingerprint(key.replacingOccurrences(of: "HR4f", with: "HR4g"))
        XCTAssertFalse(HostKeyTrust.accepts(other, stored: fingerprint), "changed key")
    }
}
