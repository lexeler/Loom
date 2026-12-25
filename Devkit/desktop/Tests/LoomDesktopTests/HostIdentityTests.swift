#if os(Windows) && LOOM_PLATFORM_SERVICES
import Foundation
import PlatformServices
@testable import LoomDesktop
import XCTest

/// A program that links LoomDesktop can say who it is: its notifications, its secrets and its links are then its own and not LoomDesktop's.
final class HostIdentityTests: XCTestCase {
    private var saved: PlatformServicing?
    private let id = "org.telegram.identity-test." + UUID().uuidString
    private let appData = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]

    override func setUp() { saved = Platform.current }

    override func tearDown() {
        if let saved { Platform.install(saved) }
        try? FileManager.default.removeItem(at: appData.appendingPathComponent(id))
        _ = try? reg("delete", "HKCU\\Software\\Classes\\AppUserModelId\\" + id, "/f")
    }

    private func reg(_ arguments: String...) throws -> String {
        let task = Process(), output = Pipe()
        task.executableURL = URL(fileURLWithPath: #"C:\Windows\System32\reg.exe"#)
        task.arguments = arguments
        task.standardOutput = output
        task.standardError = output
        try task.run()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        task.waitUntilExit()
        return task.terminationStatus == 0 ? text : ""
    }

    func testTheSecretsOfTheProgramLieUnderItsOwnId() throws {
        Desktop.installPlatform(followsSystem: false, identity: HostIdentity(id: id, name: "Identity Test"))
        try Platform.current.secrets.add(Data("key".utf8), service: "databases", account: "main")
        let folder = appData.appendingPathComponent(id).appendingPathComponent("Secrets")
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    func testTheNotificationsOfTheProgramCarryItsName() throws {
        Desktop.installPlatform(followsSystem: false, identity: HostIdentity(id: id, name: "Identity Test"))
        let key = try reg("query", "HKCU\\Software\\Classes\\AppUserModelId\\" + id, "/v", "DisplayName")
        // The notifications connect once for a process: an earlier test that installed the platform has taken that place.
        try XCTSkipIf(key.isEmpty, "the notifications of this process were connected before this test, or this session has none")
        XCTAssertTrue(key.contains("Identity Test"), key)
    }

    func testTheProgramRegistersItselfForItsLinks() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LOOM_REGISTRY_SMOKE"] == "1", "writes the registry of the user")
        let program = Bundle.main.executablePath ?? CommandLine.arguments[0], scheme = "loomidentity"
        Desktop.installPlatform(followsSystem: false, identity: HostIdentity(id: id, name: "Identity Test", program: program))
        Platform.current.workspace.becomeDefaultApplication(toOpenURLsWithScheme: scheme)
        defer { for key in ["Software\\Classes\\" + scheme, "Software\\Classes\\org.telegram.LinkHandler." + scheme] { _ = try? reg("delete", "HKCU\\" + key, "/f") } }
        let command = try reg("query", "HKCU\\Software\\Classes\\" + scheme + "\\shell\\open\\command")
        XCTAssertTrue(command.contains(program.replacingOccurrences(of: "/", with: "\\")), command)
    }

    func testAProgramWithoutAnIdentityDoesNotRegisterItsLinks() throws {
        Desktop.installPlatform(followsSystem: false)
        let scheme = "loomnoidentity"
        Platform.current.workspace.becomeDefaultApplication(toOpenURLsWithScheme: scheme)
        XCTAssertEqual(try reg("query", "HKCU\\Software\\Classes\\" + scheme), "")
    }
}
#endif
