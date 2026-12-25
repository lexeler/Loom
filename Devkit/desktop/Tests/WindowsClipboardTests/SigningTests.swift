#if os(Windows) && LOOM_PLATFORM_SERVICES
import Foundation
import PlatformServices
import PlatformWindows
import XCTest
@testable import WindowsClipboard

final class SigningTests: XCTestCase {
    private static let certificate =
        "MIIBWDCB/qADAgECAhQVTD4yDR9XVEldHN8iqDYwtLkUXTAKBggqhkjOPQQDAjASMRAwDgYDVQQDDAdGaXh0dXJlMB4XDTI2MTIyMzA3MzM1OVoXDTM2MTIyMDA3MzM1OVowEjEQMA4GA1UEAwwHRml4dHVyZTBZMBMG" +
        "ByqGSM49AgEGCCqGSM49AwEHA0IABIByA6TO8vAkSGzbvZNqEVCZDN6xVapD/rBXJeTRUy9/LJyV7QG/y5WvNw+CA5WvD8JhY+mA3q0aNThAUw9VwzqjMjAwMB0GA1UdDgQWBBSE2BFMdSnDVjIiiHpnCHKPfZ3RBTAP" +
        "BgNVHRMBAf8EBTADAQH/MAoGCCqGSM49BAMCA0kAMEYCIQDZ/GhrEorthVCh2A1/yo7I8F1fbR5zrJ4evfBRDBwPrAIhAJhs4B6p7QVCGBDu6S40Blp/zEBgThLIa1ocC71/+PA2"
    private static let signature =
        "MEYCIQDwSPTNIG7H6Z7Rb4YkQOlTsd/0vByFv+e8EOREUhqJpQIhAMzh/phzYrKeGVAd9X+T2ARvYIaoXffXCPn1+sEaOSzg"
    private let signing = WindowsPlatform(FakeOwner()).codeSigning

    func testASignatureHoldsOnlyForItsMessage() throws {
        XCTAssertTrue(signing is WindowsCodeSigning)
        let certificate = try XCTUnwrap(Data(base64Encoded: Self.certificate)), signature = try XCTUnwrap(Data(base64Encoded: Self.signature))
        XCTAssertTrue(signing.verify(signature, of: Data("message".utf8), algorithm: .ecdsaSHA256, certificate: certificate))
        XCTAssertFalse(signing.verify(signature, of: Data("massage".utf8), algorithm: .ecdsaSHA256, certificate: certificate))
        XCTAssertFalse(signing.verify(signature, of: Data("message".utf8), algorithm: .rsaSHA256, certificate: certificate))
    }

    func testAFileWithoutASignatureHasNoSigner() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("loom-unsigned-\(UUID().uuidString).exe")
        try Data("MZ".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertNil(signing.identity(ofBundleAt: file))
    }
}
#endif
