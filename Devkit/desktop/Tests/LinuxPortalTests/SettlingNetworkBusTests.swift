import PlatformLinux
import PlatformServices
import XCTest
@testable import LinuxPortal

final class SettlingNetworkBusTests: XCTestCase {
    private final class Portal: PortalNetworkBus {
        var status = PortalNetworkStatus(isAvailable: false, isMetered: false, connectivity: PortalNetworkStatus.localOnly)
        var changed: (() -> Void)?

        func readNetworkStatus(_ reply: @escaping (PortalNetworkStatus?) -> Void) { reply(status) }

        func onNetworkChange(_ handler: @escaping () -> Void) -> PlatformObservation {
            changed = handler
            return PlatformBlockObservation { [weak self] in self?.changed = nil }
        }
    }

    func testAStateThatArrivesAfterTheSignalIsStillSeen() {
        let portal = Portal(), offline = expectation(description: "offline"), online = expectation(description: "online")
        let observation = PortalNetwork(bus: SettlingNetworkBus(portal, pauses: [.milliseconds(300)])).observePath(on: .main) { ($0.isConnected ? online : offline).fulfill() }
        wait(for: [offline], timeout: 10)
        portal.changed?()
        portal.status = PortalNetworkStatus(isAvailable: true, isMetered: false, connectivity: 4)
        wait(for: [online], timeout: 10)
        observation.cancel()
    }

    func testAChangeAsksAtOnceAndOnceAfterEveryPause() {
        let portal = Portal(), asked = expectation(description: "asked"), more = expectation(description: "asked too often")
        (asked.expectedFulfillmentCount, more.expectedFulfillmentCount, more.isInverted) = (4, 5, true)
        let observation = SettlingNetworkBus(portal, pauses: Array(repeating: .milliseconds(1), count: 3)).onNetworkChange {
            asked.fulfill()
            more.fulfill()
        }
        asked.assertForOverFulfill = false
        portal.changed?()
        wait(for: [asked], timeout: 10)
        wait(for: [more], timeout: 0.2)
        observation.cancel()
    }

    func testANewerChangeAndACancelEndTheOldPauses() {
        let portal = Portal(), lock = NSLock()
        var asked = 0
        let observation = SettlingNetworkBus(portal, pauses: [.milliseconds(200)]).onNetworkChange { lock.withLock { asked += 1 } }
        for _ in 0..<3 { portal.changed?() }
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertEqual(lock.withLock { asked }, 4)
        portal.changed?()
        observation.cancel()
        XCTAssertNil(portal.changed)
        Thread.sleep(forTimeInterval: 0.4)
        XCTAssertEqual(lock.withLock { asked }, 5)
    }
}
