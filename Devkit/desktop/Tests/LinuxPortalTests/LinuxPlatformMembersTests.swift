import Foundation
import XCTest

final class LinuxPlatformMembersTests: XCTestCase {
    private static let builtOnOwnMembers: Set<String> = ["paymentPage", "verifiedSecrets", "webEmbed"]

    private static var package: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private static var services: URL {
        ProcessInfo.processInfo.environment["LOOM_PLATFORM_SERVICES"].map { URL(fileURLWithPath: $0) }
            ?? package.appendingPathComponent("../../../PlatformServices").standardizedFileURL
    }

    private func members(ofProtocolIn text: String) throws -> [String] {
        let lines = text.components(separatedBy: "\n")
        let start = try XCTUnwrap(lines.firstIndex { $0.contains("protocol PlatformServicing") })
        let body = lines[(start + 1)...].prefix { $0 != "}" }
        let name = try NSRegularExpression(pattern: #"^\s*(?:@discardableResult\s+)?(?:var|func)\s+(\w+)"#)
        return body.compactMap { line in
            name.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)).flatMap { Range($0.range(at: 1), in: line).map { String(line[$0]) } }
        }
    }

    private func declares(_ name: String, in text: String) -> Bool {
        text.range(of: #"\b(var|let|func)\s+"# + name + #"\b"#, options: .regularExpression) != nil
    }

    private func linuxPlatformSource() throws -> String {
        let folder = Self.package.appendingPathComponent("Sources/LinuxPortal")
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("LinuxPlatform") && $0.hasSuffix(".swift") }
        return try files.sorted().map { try String(contentsOf: folder.appendingPathComponent($0), encoding: .utf8) }.joined(separator: "\n")
    }

    func testEveryMemberOfThePlatformProtocolIsAnsweredByTheLinuxPlatform() throws {
        let protocolFile = Self.services.appendingPathComponent("Sources/PlatformServices/Platform.swift")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: protocolFile.path))
        let all = try members(ofProtocolIn: String(contentsOf: protocolFile, encoding: .utf8))
        XCTAssertGreaterThan(all.count, 80)
        let source = try linuxPlatformSource()
        let lost = Set(all).subtracting(Self.builtOnOwnMembers).filter { !declares($0, in: source) }
        XCTAssertEqual(lost.sorted(), [])
    }

    func testTheMembersBuiltOnTheOwnAnswersOfTheLinuxPlatformAreStillOnTheProtocol() throws {
        let protocolFile = Self.services.appendingPathComponent("Sources/PlatformServices/Platform.swift")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: protocolFile.path))
        let all = try members(ofProtocolIn: String(contentsOf: protocolFile, encoding: .utf8))
        XCTAssertEqual(Self.builtOnOwnMembers.subtracting(all), [])
        let source = try linuxPlatformSource()
        XCTAssertTrue(Self.builtOnOwnMembers.allSatisfy { !declares($0, in: source) })
    }

    func testTheCheckFindsAMemberThatIsMissing() throws {
        let text = "public protocol PlatformServicing: AnyObject {\n    var alpha: Int { get }\n    @discardableResult func beta(_ x: Int) -> Bool\n}\n"
        XCTAssertEqual(try members(ofProtocolIn: text), ["alpha", "beta"])
        XCTAssertTrue(declares("alpha", in: "public var alpha: Int { 1 }"))
        XCTAssertFalse(declares("beta", in: "public var betaMax: Int { 1 }"))
    }
}
