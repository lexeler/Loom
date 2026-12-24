#if os(Windows) && LOOM_PLATFORM_SERVICES
import Foundation
import PlatformServices
import PlatformWindows
import WinSDK
import XCTest
@testable import WindowsClipboard

final class FilePanelsTests: XCTestCase {
    func testThePlatformInstallsTheNativePanels() {
        let saved = Platform.current
        defer { Platform.install(saved) }
        WindowsPlatform.install()
        XCTAssertTrue(Platform.current.filePanels is WindowsFilePanels)
    }
}

final class FileDialogTests: XCTestCase {
    private let panels = WindowsFilePanels(driver: HostFileDialogs())
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dialog-" + UUID().uuidString, isDirectory: true)

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LOOM_DIALOG_SMOKE"] == "1")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["a b.txt", "c#1%.txt", "Отчёт №1.txt"] { try Data().write(to: folder.appendingPathComponent(name)) }
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testOpen() {
        check("open", ["Отчёт №1.txt"], open(), act: { Self.accept($0, typing: "Отчёт №1.txt") })
        check("open-many", ["a b.txt", "c#1%.txt", "Отчёт №1.txt"], open(allowsMultipleSelection: true),
              act: { Self.accept($0, typing: #""a b.txt" "c#1%.txt" "Отчёт №1.txt""#) })
        check("folder", [folder.lastPathComponent], open(folders: true), act: { Self.accept($0) })
    }

    func testSave() {
        check("save", ["Отчёт 2.txt"], save("Отчёт 2"), act: { Self.accept($0) })
        check("save-variable", ["_TEMP_.txt"], save("%TEMP%"), act: { Self.accept($0) })
        check("save-percent", ["100% paid.txt"], save("100% paid"), act: { Self.accept($0) })
        check("replace", ["cancelled"], save("a b"), act: { dialog in
            Self.accept(dialog)
            XCTAssertTrue(Self.wait { !IsWindowEnabled(dialog) }, "no question about replacing the file")
        }, cancels: true)
    }

    func testCancel() {
        check("dismiss", ["cancelled"], open(), act: { PostMessageW($0, UINT(WM_COMMAND), WPARAM(IDCANCEL), 0) })
        check("cancel", ["cancelled"], open(), act: { _ in }, cancels: true)
        check("cancel-early", ["cancelled"], open(), act: nil, cancels: true)
    }

    func testParentWindow() throws {
        let parent = try XCTUnwrap(ParentWindow())
        check("parent", ["a b.txt"], open(host: .sheet(window: parent)), act: { dialog in
            XCTAssertTrue(Self.wait { !IsWindowEnabled(parent.window) })
            XCTAssertEqual(GetWindow(dialog, UINT(GW_OWNER)), parent.window)
            Self.accept(dialog, typing: "a b.txt")
        })
        XCTAssertTrue(IsWindowEnabled(parent.window))
        check("parent-closes", ["cancelled"], open(host: .sheet(window: parent)), act: { _ in parent.close() })
        check("parent-gone", ["failed"], open(host: .sheet(window: parent)), act: nil)
        check("parent-foreign", ["failed"], open(host: .sheet(window: ShellWindow())), act: nil)
    }

    private typealias Show = (String, @escaping ([String]) -> Void) -> PlatformPanel

    private func open(allowsMultipleSelection: Bool = false, folders: Bool = false, host: PlatformPanelHost = .modal) -> Show {
        { [self] title, completion in
            let request = PlatformOpenPanelRequest(canChooseFiles: !folders, canChooseDirectories: folders, allowsMultipleSelection: allowsMultipleSelection,
                                                   allowedFileExtensions: ["txt"], directoryURL: folder, message: title, prompt: "Pick & go")
            return panels.open(request, host: host) { completion(Self.describe($0) { $0.map(self.chosen) }) }
        }
    }

    private func save(_ name: String) -> Show {
        { [self] title, completion in
            let request = PlatformSavePanelRequest(nameFieldStringValue: name, allowedFileExtensions: ["txt"], directoryURL: folder, message: title)
            return panels.save(request, host: .modal) { completion(Self.describe($0) { [self.chosen($0)] }) }
        }
    }

    private func chosen(_ url: URL) -> String {
        [url, url.deletingLastPathComponent()].contains { $0.lastPathComponent == folder.lastPathComponent } ? url.lastPathComponent : url.path
    }

    private func check(_ step: String, _ expected: [String], _ show: Show, act: ((HWND) -> Void)?, cancels: Bool = false) {
        let title = "Loom \(step) \(UUID().uuidString)"
        let finished = expectation(description: step)
        var results: [[String]] = []
        let panel = show(title) {
            results.append($0)
            finished.fulfill()
        }
        if let act {
            DispatchQueue.global().async {
                guard let dialog = Self.dialog(title) else { return XCTFail("\(step) did not appear") }
                act(dialog)
                if cancels { panel.cancel() }
            }
        } else if cancels {
            panel.cancel()
        }
        wait(for: [finished], timeout: 20)
        panel.cancel()
        _ = Self.wait { HostFileDialogs.openCount == 0 }
        print("dialog smoke: \(step): \(results)")
        XCTAssertEqual(results, [expected], step)
        XCTAssertEqual(HostFileDialogs.openCount, 0, step)
        XCTAssertNil(FindWindowW(nil, Array(title.utf16) + [0]), step)
    }

    private static func describe<Value>(_ result: PlatformPanelResult<Value>, _ names: (Value) -> [String]) -> [String] {
        switch result {
        case let .chosen(value): return names(value)
        case .cancelled: return ["cancelled"]
        case .failed: return ["failed"]
        }
    }

    private static func dialog(_ title: String) -> HWND? {
        var found: HWND?
        let visible = wait {
            found = FindWindowW(nil, Array(title.utf16) + [0])
            return found != nil && IsWindowVisible(found)
        }
        return visible ? found : nil
    }

    private static func accept(_ dialog: HWND, typing text: String? = nil) {
        if let text { XCTAssertTrue(SetDlgItemTextW(dialog, 1148, Array(text.utf16) + [0])) }
        PostMessageW(dialog, UINT(WM_COMMAND), WPARAM(IDOK), 0)
    }

    private static func wait(_ condition: () -> Bool) -> Bool {
        for _ in 0..<200 {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return false
    }
}

private final class ShellWindow: WindowsParentWindow {
    let windowHandle = UInt64(UInt(bitPattern: GetShellWindow()))
    func observeClose(_ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
}

private final class ParentWindow: WindowsParentWindow {
    private(set) var window: HWND?
    private let lock = NSLock()
    private var handlers: [() -> Void] = []
    private let stopped = DispatchSemaphore(value: 0)

    init?() {
        let started = DispatchSemaphore(value: 0)
        Thread.detachNewThread { [self] in
            window = CreateWindowExW(0, Array("STATIC".utf16) + [0], Array("Loom parent".utf16) + [0], DWORD(WS_OVERLAPPEDWINDOW) | DWORD(WS_VISIBLE),
                                     100, 100, 700, 500, nil, nil, nil, nil)
            started.signal()
            var message = MSG()
            while IsWindow(window), GetMessageW(&message, nil, 0, 0) {
                if message.message == UINT(WM_APP) { DestroyWindow(window) }
                DispatchMessageW(&message)
            }
            stopped.signal()
        }
        started.wait()
        if window == nil { return nil }
    }

    var windowHandle: UInt64 { UInt64(UInt(bitPattern: window)) }

    func observeClose(_ handler: @escaping () -> Void) -> PlatformObservation {
        lock.withLock { handlers.append(handler) }
        return PlatformBlockObservation { [weak self] in self?.lock.withLock { self?.handlers = [] } }
    }

    func close() {
        lock.withLock { handlers }.forEach { $0() }
        PostMessageW(window, UINT(WM_APP), 0, 0)
        stopped.wait()
    }
}
#endif
