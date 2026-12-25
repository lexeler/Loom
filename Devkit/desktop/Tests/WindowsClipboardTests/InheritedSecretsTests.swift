#if os(Windows) && LOOM_PLATFORM_SERVICES
import Foundation
import PlatformServices
import XCTest
@testable import WindowsClipboard

final class InheritedSecretsTests: XCTestCase {
    private final class Store: PlatformSecrets {
        var secrets: [String: Data] = [:]
        var failsToWrite = false

        private func key(_ service: String, _ account: String) -> String { service + "\u{0}" + account }
        func accounts(service: String) throws -> [String] { secrets.keys.compactMap { $0.hasPrefix(service + "\u{0}") ? String($0.dropFirst(service.count + 1)) : nil }.sorted() }
        func read(service: String, account: String) throws -> Data? { secrets[key(service, account)] }
        func add(_ secret: Data, service: String, account: String) throws {
            if failsToWrite { throw PlatformSecretsError.unavailable }
            secrets[key(service, account)] = secret
        }
        func replace(_ secret: Data, service: String, account: String) throws -> Bool {
            guard secrets[key(service, account)] != nil else { return false }
            secrets[key(service, account)] = secret
            return true
        }
        func remove(service: String, account: String) throws { secrets[key(service, account)] = nil }
    }

    func testASecretOfTheEarlierIdIsFoundAndCopiedAndStaysThere() throws {
        let (own, earlier) = (Store(), Store())
        try earlier.add(Data([1, 2, 3]), service: "databases", account: "main")
        let secrets = InheritedSecrets(own: own, earlier: earlier)
        XCTAssertEqual(try secrets.read(service: "databases", account: "main"), Data([1, 2, 3]))
        XCTAssertEqual(try own.read(service: "databases", account: "main"), Data([1, 2, 3]), "copied")
        XCTAssertEqual(try earlier.read(service: "databases", account: "main"), Data([1, 2, 3]), "not moved")
    }

    func testTheOwnSecretWinsAndAChangeStaysInTheOwnFolder() throws {
        let (own, earlier) = (Store(), Store())
        try earlier.add(Data([1]), service: "s", account: "a")
        try own.add(Data([2]), service: "s", account: "a")
        let secrets = InheritedSecrets(own: own, earlier: earlier)
        XCTAssertEqual(try secrets.read(service: "s", account: "a"), Data([2]))
        XCTAssertTrue(try secrets.replace(Data([3]), service: "s", account: "a"))
        try secrets.remove(service: "s", account: "a")
        XCTAssertEqual(try earlier.read(service: "s", account: "a"), Data([1]))
        XCTAssertEqual(try secrets.read(service: "s", account: "a"), Data([1]), "what was removed comes back from the earlier id, as the earlier folder is untouched")
    }

    func testASecretThatNobodyHasIsNilAndAFailingCopyStillAnswers() throws {
        let (own, earlier) = (Store(), Store())
        let secrets = InheritedSecrets(own: own, earlier: earlier)
        XCTAssertNil(try secrets.read(service: "s", account: "a"))
        try earlier.add(Data([9]), service: "s", account: "a")
        own.failsToWrite = true
        XCTAssertEqual(try secrets.read(service: "s", account: "a"), Data([9]))
        XCTAssertEqual(try secrets.accounts(service: "s"), ["a"])
    }
}
#endif
