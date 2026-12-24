#if LOOM_PLATFORM_SERVICES
import HostInput
import PlatformWindows
import XCTest
@testable import WindowsClipboard

final class WindowsWindowPlaceTests: XCTestCase {
    private static func monitor(_ name: String, _ left: Int, _ top: Int, _ width: Int, _ height: Int, dpi: Int, primary: Bool = false) -> WindowsMonitor {
        let rect = WindowsRect(left: left, top: top, right: left + width, bottom: top + height)
        return WindowsMonitor(devicePath: name, bounds: rect, workArea: rect, dpi: dpi, refreshRate: 60, isPrimary: primary)
    }

    func testAWindowOnASharperScreenIsPlacedFromThePhysicalPixelsOfThatScreen() {
        let places = WindowsWindowPlace(monitors: { [Self.monitor("a", 0, 0, 1920, 1080, dpi: 96, primary: true), Self.monitor("b", 1920, 0, 3840, 2160, dpi: 192)] })
        let place = HostInputPlace(origin: CGPoint(x: 1060, y: 50), size: CGSize(width: 400, height: 300), scale: 2)
        XCTAssertEqual(places.frame(of: place), CGRect(x: 2020, y: 730, width: 400, height: 300))
    }

    func testAWindowOnThePrimaryScreenKeepsItsPlace() {
        let places = WindowsWindowPlace(monitors: { [Self.monitor("a", 0, 0, 1920, 1080, dpi: 96, primary: true), Self.monitor("b", 1920, 0, 3840, 2160, dpi: 192)] })
        let place = HostInputPlace(origin: CGPoint(x: 100, y: 50), size: CGSize(width: 400, height: 300))
        XCTAssertEqual(places.frame(of: place), CGRect(x: 100, y: 730, width: 400, height: 300))
    }

    func testAWindowOnAScreenLeftOfThePrimaryScreenHasANegativePlace() {
        let places = WindowsWindowPlace(monitors: { [Self.monitor("a", 0, 0, 1920, 1080, dpi: 96, primary: true), Self.monitor("b", -1920, 0, 1920, 1080, dpi: 96)] })
        let place = HostInputPlace(origin: CGPoint(x: -1800, y: 100), size: CGSize(width: 400, height: 300))
        XCTAssertEqual(places.frame(of: place), CGRect(x: -1800, y: 680, width: 400, height: 300))
    }

    func testAPlaceOutsideEveryScreenIsLeftToTheCaller() {
        let places = WindowsWindowPlace(monitors: { [Self.monitor("a", 0, 0, 1920, 1080, dpi: 96, primary: true)] })
        XCTAssertNil(places.frame(of: HostInputPlace(origin: CGPoint(x: 5000, y: 5000), size: CGSize(width: 10, height: 10))))
        XCTAssertNil(WindowsWindowPlace(monitors: { [] }).frame(of: HostInputPlace(origin: .zero, size: CGSize(width: 10, height: 10))))
    }
}
#endif
