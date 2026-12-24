#if LOOM_PLATFORM_SERVICES
import CLoomHost
import Foundation
import PlatformServices
import PlatformWindows
import XCTest
@testable import WindowsClipboard

private final class RecordingWorkspace: PlatformWorkspace {
    var revealed: [[URL]] = []
    var frontmostApplication: PlatformRunningApplication? { nil }
    var revealsFiles: Bool { true }
    @discardableResult func open(_ url: URL) -> Bool { false }
    func open(_ urls: [URL], withApplicationAt application: URL) {}
    @discardableResult func openFile(_ path: String) -> Bool { false }
    func setIcon(_ image: PlatformApplicationIcon?, forFile path: String) -> Bool { false }
    func activateFileViewerSelecting(_ urls: [URL]) { revealed.append(urls) }
    func urlForApplication(withBundleIdentifier bundleIdentifier: String) -> URL? { nil }
    func urlForApplication(toOpen url: URL) -> URL? { nil }
    func iconImage(forFile path: String, pixelSize: CGSize) -> PlatformImage? { nil }
    func iconImage(forFileExtension fileExtension: String, pixelSize: CGSize) -> PlatformImage? { nil }
    func thumbnail(for url: URL, size: CGSize, scale: CGFloat, completion: @escaping (PlatformImage?) -> Void) { completion(nil) }
    func recycle(_ urls: [URL], completion: (([URL: URL], Error?) -> Void)?) { completion?([:], nil) }
    func markDownloaded(_ file: URL) {}
    func launchApplication(at url: URL, activates: Bool, addsToRecentItems: Bool) {}
    func becomeDefaultApplication(toOpenURLsWithScheme scheme: String) {}
    func observe(_ event: PlatformWorkspaceEvent, _ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    func runningApplication(processIdentifier: Int32) -> PlatformRunningApplication? { nil }
}

final class FilePreviewsTests: XCTestCase {
    func testHostFilePreviewsTracksObserversForwardsRequestsAndWindowHandle() {
        var starts = 0
        var stops = 0
        var trigger: ((Bool) -> Void)?
        var shown: [(UInt64, String, String)] = []
        var hides = 0
        var handle: UInt64 = 12

        let host = HostFilePreviews(
            show: { owner, path, title, reply in
                shown.append((owner, path, title))
                reply(true)
            },
            hide: { hides += 1 },
            start: { changed in
                starts += 1
                trigger = changed
            },
            stop: {
                stops += 1
                trigger = nil
            },
            window: { handle }
        )

        var firstEvents: [Bool] = []
        var secondEvents: [Bool] = []
        let first = host.observePreviewer { firstEvents.append($0) }
        XCTAssertEqual(starts, 1)
        let second = host.observePreviewer { secondEvents.append($0) }
        XCTAssertEqual(starts, 1)

        trigger?(true)
        XCTAssertEqual(firstEvents, [true])
        XCTAssertEqual(secondEvents, [true])

        first.cancel()
        XCTAssertEqual(stops, 0)
        trigger?(false)
        XCTAssertEqual(firstEvents, [true])
        XCTAssertEqual(secondEvents, [true, false])

        second.cancel()
        XCTAssertEqual(stops, 1)
        XCTAssertNil(trigger)

        var replyValue: Bool?
        host.showPreview(path: #"C:\docs\a.pdf"#, title: "Report") { replyValue = $0 }
        XCTAssertEqual(replyValue, true)
        handle = 55
        host.showPreview(path: #"C:\docs\b.rtf"#, title: "Notes") { _ in }
        host.hidePreview()

        XCTAssertEqual(shown.map(\.0), [12, 55])
        XCTAssertEqual(shown.map(\.1), [#"C:\docs\a.pdf"#, #"C:\docs\b.rtf"#])
        XCTAssertEqual(shown.map(\.2), ["Report", "Notes"])
        XCTAssertEqual(hides, 1)
    }

    func testWindowsFilePreviewsUsesHostShowsHidesAndFallsBackToWorkspace() throws {
        var trigger: ((Bool) -> Void)?
        var shown: [(String, String)] = []
        var hides = 0
        var acceptNext = true
        let bus = HostFilePreviews(
            show: { _, path, title, reply in
                shown.append((path, title))
                let accepted = acceptNext
                reply(accepted)
                if accepted { trigger?(true) }
            },
            hide: {
                hides += 1
                trigger?(false)
            },
            start: { trigger = $0 },
            stop: { trigger = nil }
        )
        let workspace = RecordingWorkspace()
        let previews = WindowsFilePreviews(bus: bus, workspace: workspace, deliver: { $0() })

        let firstURL = try XCTUnwrap(WindowsFormat.fileURL(#"C:\docs\report.rtf"#))
        var firstClosed = 0
        previews.show { PlatformFilePreview(file: firstURL, title: "  Q1\nReport ", closed: { firstClosed += 1 }) }
        XCTAssertEqual(shown.count, 1)
        XCTAssertEqual(shown[0].0, #"C:\docs\report.rtf"#)
        XCTAssertEqual(shown[0].1, "Q1 Report")
        XCTAssertEqual(firstClosed, 0)
        XCTAssertTrue(workspace.revealed.isEmpty)

        trigger?(false)
        XCTAssertEqual(firstClosed, 1)

        acceptNext = false
        let secondURL = try XCTUnwrap(WindowsFormat.fileURL(#"C:\docs\unknown.bin"#))
        previews.show { PlatformFilePreview(file: secondURL, title: "Binary", closed: {}) }
        XCTAssertEqual(workspace.revealed, [[secondURL]])

        acceptNext = true
        var thirdClosed = 0
        previews.show { PlatformFilePreview(file: firstURL, title: "Again", closed: { thirdClosed += 1 }) }
        previews.hide()
        XCTAssertEqual(hides, 1)
        XCTAssertEqual(thirdClosed, 1)
    }

    func testPlatformWiresInjectedFilePreviewsBus() throws {
        var shownPaths: [String] = []
        let bus = HostFilePreviews(
            show: { _, path, _, reply in
                shownPaths.append(path)
                reply(true)
            },
            hide: {},
            start: { _ in },
            stop: {}
        )
        let platform = WindowsPlatform(FakeOwner(), filePreviews: bus)
        let previews = try XCTUnwrap(platform.filePreviews)
        XCTAssertTrue(previews is WindowsFilePreviews)
        let file = try XCTUnwrap(WindowsFormat.fileURL(#"C:\docs\wire.rtf"#))
        let done = expectation(description: "preview dispatched")
        previews.show {
            done.fulfill()
            return PlatformFilePreview(file: file, title: "Wire", closed: {})
        }
        #if os(Windows)
        WindowsPlatform.drain()
        #endif
        wait(for: [done], timeout: 5)
        XCTAssertEqual(shownPaths, [#"C:\docs\wire.rtf"#])
    }

    #if os(Windows)
    func testNativeHostFilePreviewsShowsRtfHidesAndRejectsUnhandledFiles() throws {
        let host = HostFilePreviews()
        var events: [Bool] = []
        let becameVisible = expectation(description: "preview visible")
        let becameHidden = expectation(description: "preview hidden")
        let observation = host.observePreviewer { isVisible in
            events.append(isVisible)
            if isVisible { becameVisible.fulfill() } else { becameHidden.fulfill() }
        }
        defer { observation.cancel() }

        let tempDir = FileManager.default.temporaryDirectory
        let unknown = tempDir.appendingPathComponent("loom-preview-\(UUID().uuidString).loom_nonexistent_ext_999")
        try Data("unknown".utf8).write(to: unknown)
        defer { try? FileManager.default.removeItem(at: unknown) }

        let rejected = expectation(description: "unknown rejected")
        var unknownShown: Bool?
        host.showPreview(path: unknown.path.replacingOccurrences(of: "/", with: "\\"), title: "Unknown") { shown in
            unknownShown = shown
            rejected.fulfill()
        }
        let deadline = Date().addingTimeInterval(5)
        while unknownShown == nil, Date() < deadline {
            WindowsPlatform.drain()
            Thread.sleep(forTimeInterval: 0.01)
        }
        wait(for: [rejected], timeout: 5)
        XCTAssertEqual(unknownShown, false)
        XCTAssertTrue(events.isEmpty)

        let rtf = tempDir.appendingPathComponent("loom-preview-\(UUID().uuidString).rtf")
        try Data(#"{\rtf1\ansi Hello Windows file preview.\par}"#.utf8).write(to: rtf)
        defer { try? FileManager.default.removeItem(at: rtf) }

        let showed = expectation(description: "rtf shown")
        var rtfShown: Bool?
        host.showPreview(path: rtf.path.replacingOccurrences(of: "/", with: "\\"), title: "RTF Preview") { shown in
            rtfShown = shown
            showed.fulfill()
        }
        let showDeadline = Date().addingTimeInterval(10)
        while (rtfShown == nil || !events.contains(true)), Date() < showDeadline {
            WindowsPlatform.drain()
            Thread.sleep(forTimeInterval: 0.01)
        }
        wait(for: [showed, becameVisible], timeout: 10)
        XCTAssertEqual(rtfShown, true)

        host.hidePreview()
        let hideDeadline = Date().addingTimeInterval(5)
        while !events.contains(false), Date() < hideDeadline {
            WindowsPlatform.drain()
            Thread.sleep(forTimeInterval: 0.01)
        }
        wait(for: [becameHidden], timeout: 5)
        XCTAssertEqual(events, [true, false])
    }
    #endif
}
#endif
