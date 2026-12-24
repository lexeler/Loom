#if os(Windows) && LOOM_PLATFORM_SERVICES
import Foundation
import PlatformServices
import PlatformWindows
import WinSDK
import XCTest
@testable import WindowsClipboard

final class WorkspaceTests: XCTestCase {
    private var workspace: PlatformWorkspace { WindowsPlatform(FakeOwner()).workspace }

    private func file(_ name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("loom-\(UUID().uuidString)-\(name)")
        try Data(name.utf8).write(to: url)
        return url
    }

    private func recycle(_ urls: [URL]) -> (moved: [URL: URL], error: Error?) {
        var result: (moved: [URL: URL], error: Error?) = ([:], nil)
        let done = expectation(description: "recycled")
        workspace.recycle(urls) { moved, error in
            XCTAssertTrue(Thread.isMainThread)
            result = (moved, error)
            done.fulfill()
        }
        wait(for: [done], timeout: 20)
        return result
    }

    func testRecycledFilesMoveToTheRecycleBin() throws {
        let files = [try file("a #1.txt"), try file("東京.txt")]
        let result = recycle(files + files)
        XCTAssertNil(result.error)
        XCTAssertEqual(Set(result.moved.keys), Set(files))
        for (from, to) in result.moved {
            XCTAssertFalse(FileManager.default.fileExists(atPath: from.path))
            XCTAssertTrue(from.lastPathComponent.hasSuffix(try String(contentsOf: to, encoding: .utf8)))
            try FileManager.default.removeItem(at: to)
            let record = to.lastPathComponent.replacingOccurrences(of: "$R", with: "$I")
            try FileManager.default.removeItem(at: to.deletingLastPathComponent().appendingPathComponent(record))
        }
    }

    func testAFileThatIsNotThereIsAnError() throws {
        let result = recycle([URL(fileURLWithPath: #"C:\loom-missing\file.txt"#)])
        XCTAssertEqual(result.error as? WindowsWorkspaceError, .recycleFailed)
        XCTAssertTrue(result.moved.isEmpty)
    }

    func testMissingFilesAndOtherSchemesDoNotOpen() {
        XCTAssertFalse(workspace.openFile(#"C:\loom-missing\file.txt"#))
        XCTAssertFalse(workspace.open(URL(fileURLWithPath: #"C:\loom-missing\file.txt"#)))
        XCTAssertFalse(workspace.open(URL(string: "file://localhost/C$/Windows/win.ini")!))
        XCTAssertFalse(workspace.open(URL(string: "loom-unknown:value")!))
    }

    func testTheRegistryKeepsWhatIsWritten() {
        let registry = HostRegistry(), key = "Software\\Loom-" + UUID().uuidString, shell = key + "\\shell"
        let command = #""C:\Телеграм 1\App.exe" -- "%1""#, variable = Array(#"%TEMP%\a.exe"#.utf16) + [0]
        defer { XCTAssertEqual(RegDeleteTreeW(HKEY_CURRENT_USER, Array(key.utf16) + [0]), ERROR_SUCCESS) }
        XCTAssertNil(registry.string("", inUserKey: shell))
        for (name, value) in ["": command, "URL Protocol": "", "long": String(repeating: "a", count: 5_000)] {
            XCTAssertTrue(registry.setString(value, for: name, inUserKey: shell), name)
        }
        XCTAssertEqual(["", "URL Protocol", "long", "other"].map { registry.string($0, inUserKey: shell) }, [command, "", "", nil])
        XCTAssertEqual(RegSetKeyValueW(HKEY_CURRENT_USER, Array(key.utf16) + [0], nil, DWORD(REG_EXPAND_SZ), variable, DWORD(variable.count * 2)), ERROR_SUCCESS)
        XCTAssertEqual(registry.string("", inUserKey: key), #"%TEMP%\a.exe"#)
        XCTAssertFalse(registry.hasPackageIdentity)
    }

    func testTheDefaultBrowserIsOnlyKnownForWebLinks() {
        XCTAssertNotNil(workspace.urlForApplication(toOpen: URL(string: "https://telegram.org")!))
        XCTAssertNil(HostShell().defaultProgID(forURLScheme: "loom-unknown"))
    }

    func testWaitingWindowsMessagesDoNotHoldBackBlocksForTheMainThread() {
        var ran = false
        for _ in 0..<3 { XCTAssertTrue(PostThreadMessageW(GetCurrentThreadId(), UINT(WM_NULL), 0, 0)) }
        DispatchQueue.main.async { ran = true }
        WindowsPlatform.drain()
        XCTAssertTrue(ran)
    }

    func testSleepAndWakeReachTheObserversOnTheMainThread() {
        let workspace = self.workspace
        var events: [String] = []
        let woke = expectation(description: "wake")
        let sleep = workspace.observe(.willSleep) { events.append("sleep") }
        let wake = workspace.observe(.didWake) {
            XCTAssertTrue(Thread.isMainThread)
            events.append("wake")
            woke.fulfill()
        }
        HostSessionEvents.changed(sleeping: true)
        HostSessionEvents.changed(sleeping: false)
        wait(for: [woke], timeout: 10)
        XCTAssertEqual(events, ["sleep", "wake"])
        sleep.cancel()
        wake.cancel()
    }
}
#endif
