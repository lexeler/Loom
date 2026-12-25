#if os(Linux) && LOOM_PLATFORM_SERVICES
@testable import LinuxPortal
@testable import LoomDesktop
@testable import LoomRenderer
import LoomNavigation
import LoomUI
import PlatformLinux
import PlatformServices
import XCTest

final class WebPaneTests: XCTestCase {
    private final class Window: LoomViewWindow, PlatformWindow {
        let isExposed = true, contentHost: PlatformHost? = nil, pointerLocation = CGPoint.zero
        func hasFocus(in _: PlatformHost) -> Bool { false }
        func convertToScreen(_ rect: CGRect) -> CGRect { rect }
        func convertFromScreen(_ rect: CGRect) -> CGRect { rect }
        func host(at _: CGPoint) -> PlatformHost? { nil }
    }

    private final class Client: LinuxWebPageClient {
        var windows: [PlatformWindow?] = []
        func receive(_ event: LinuxWebEvent) { if case let .window(window) = event { windows.append(window) } }
    }

    func testAPageHearsOfTheWindowItsPaneEntersAndLeaves() {
        let window = Window(size: CGSize(width: 200, height: 100)), pane = WebPane(), client = Client()
        let page = HostWebPage([:], pane: pane, client: client)
        window.root.addSubview(pane)
        XCTAssertEqual(client.windows.count, 1)
        XCTAssertTrue(client.windows.last! === window)
        pane.removeFromSuperview()
        XCTAssertEqual(client.windows.count, 2)
        XCTAssertTrue(client.windows.last! == nil)
        window.root.addSubview(pane)
        page.close()
        XCTAssertEqual(client.windows.count, 3)
    }
}
#endif
