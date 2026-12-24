import HostInput
import PlatformLinux
import PlatformServices
import XCTest
@testable import LinuxPortal

final class LinuxInputTests: XCTestCase {
    private final class Monitors: LinuxDisplaySource {
        let list: [LinuxMonitor]

        init(_ list: [LinuxMonitor]) { self.list = list }

        func currentMonitors() -> [LinuxMonitor] { list }
        func observeDisplayChanges(_ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    }

    private var previous: PlatformServicing!

    override func setUp() { previous = Platform.current }
    override func tearDown() { Platform.install(previous) }

    private func events(on monitors: [LinuxMonitor], environment: [String: String] = [:]) -> HostInputEvents {
        let idle = LinuxIdleTime(isWaylandSession: false, mutter: { nil }, screenSaver: { nil })
        let platform = LinuxPlatform(portal: nil, notifications: nil, monitors: Monitors(monitors), idle: idle, environment: environment)
        Platform.install(platform)
        return (platform.input as! HostInput).events
    }

    private func monitor(_ name: String, _ x: Double, _ y: Double, _ width: Double, _ height: Double, scale: Double = 1, primary: Bool = false) -> LinuxMonitor {
        LinuxMonitor(name: name, geometry: LinuxRect(x: x, y: y, width: width, height: height), scale: scale, isPrimary: primary)
    }

    private func place(_ events: HostInputEvents, at origin: CGPoint) -> CGPoint? {
        events.pointer(.moved(held: nil), at: CGPoint(x: 10, y: 20), clicks: 0, modifiers: 0, in: nil, place: HostInputPlace(origin: origin, size: CGSize(width: 400, height: 300))) {}
        return events.mouseLocation
    }

    func testThePlaceOnTheScreenIsInPointsOnAScreenOfScaleOne() {
        let events = events(on: [monitor("a", 0, 0, 1920, 1080, primary: true)])
        XCTAssertEqual(place(events, at: CGPoint(x: 100, y: 50)), CGPoint(x: 110, y: 1010))
    }

    func testThePlaceOnTheScreenIsInPointsOnAScreenOfScaleTwo() {
        let events = events(on: [monitor("a", 0, 0, 1920, 1080, scale: 2, primary: true)])
        XCTAssertEqual(place(events, at: CGPoint(x: 100, y: 50)), CGPoint(x: 110, y: 1010))
    }

    func testAWindowOnASecondScreenKeepsTheOriginOfTheMainScreen() {
        let events = events(on: [monitor("a", 0, 0, 1920, 1080, primary: true), monitor("b", 1920, 0, 1920, 1080)])
        XCTAssertEqual(place(events, at: CGPoint(x: 2020, y: 50)), CGPoint(x: 2030, y: 1010))
    }

    func testAWindowOnAScreenLeftOfTheMainScreenHasANegativePlace() {
        let events = events(on: [monitor("a", 1920, 0, 1920, 1080, primary: true), monitor("b", 0, 0, 1920, 1080)])
        XCTAssertEqual(place(events, at: CGPoint(x: 2020, y: 50)), CGPoint(x: 110, y: 1010))
        XCTAssertEqual(place(events, at: CGPoint(x: 100, y: 50)), CGPoint(x: -1810, y: 1010))
    }

    func testAWindowOnAScreenAboveTheMainScreenIsHigherThanTheMainScreen() {
        let events = events(on: [monitor("a", 0, 1080, 1920, 1080, primary: true), monitor("b", 0, 0, 1920, 1080)])
        XCTAssertEqual(place(events, at: CGPoint(x: 100, y: 1130)), CGPoint(x: 110, y: 1010))
        let above = place(events, at: CGPoint(x: 100, y: 100))
        XCTAssertEqual(above, CGPoint(x: 110, y: 2040))
        XCTAssertGreaterThan(above?.y ?? 0, 1080)
    }

    func testTheMainScreenOfTwoScalesIsTheOneThatIsPrimary() {
        let events = events(on: [monitor("a", 0, 0, 1280, 720, scale: 2, primary: true), monitor("b", 1280, 0, 1920, 1080)])
        XCTAssertEqual(place(events, at: CGPoint(x: 0, y: 0)), CGPoint(x: 10, y: 720 - 20))
    }

    func testWaylandHasNoPlaceOnTheScreen() {
        let on = events(on: [monitor("a", 0, 0, 1920, 1080, primary: true)], environment: ["XDG_SESSION_TYPE": "wayland"])
        XCTAssertFalse(on.isPlaceKnown)
        XCTAssertEqual(place(on, at: CGPoint(x: 700, y: 300)), CGPoint(x: 10, y: 1060))
        let x11 = events(on: [monitor("a", 0, 0, 1920, 1080, primary: true)], environment: ["XDG_SESSION_TYPE": "x11"])
        XCTAssertTrue(x11.isPlaceKnown)
        XCTAssertEqual(place(x11, at: CGPoint(x: 700, y: 300)), CGPoint(x: 710, y: 760))
    }

    func testWaylandIsAlsoKnownByItsDisplayName() {
        XCTAssertFalse(events(on: [], environment: ["WAYLAND_DISPLAY": "wayland-0"]).isPlaceKnown)
    }

    func testTheInputOfThePlatformIsTheOneThatKnowsTheEvents() {
        let events = events(on: [monitor("a", 0, 0, 1920, 1080, primary: true)])
        var seen: PlatformEventKind?
        events.pointer(.pressed(button: 0), at: .zero, clicks: 1, modifiers: 0, in: nil, place: HostInputPlace(origin: .zero, size: CGSize(width: 10, height: 10))) {
            seen = Platform.current.input.currentEvent?.kind
        }
        XCTAssertEqual(seen, .mouseDown)
        XCTAssertEqual(Platform.current.input.pressedMouseButtons, 1)
    }
}
