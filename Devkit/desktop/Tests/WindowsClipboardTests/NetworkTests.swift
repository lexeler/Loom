#if os(Windows) && LOOM_PLATFORM_SERVICES
import Foundation
import HostInput
import PlatformServices
import PlatformWindows
import XCTest
@testable import WindowsClipboard

final class NetworkTests: XCTestCase {
    func testThePlatformReportsTheConnectionInUse() throws {
        let saved = Platform.current
        defer { Platform.install(saved) }
        WindowsPlatform.install()
        XCTAssertTrue(Platform.current.network is WindowsNetwork)
        let state = try XCTUnwrap(HostNetwork().currentNetworkState())
        let reported = expectation(description: "path")
        let observation = Platform.current.network.observePath(on: .global()) {
            XCTAssertEqual($0.isConnected, !state.connectivity.isEmpty)
            XCTAssertEqual($0.isMetered, !state.cost.isDisjoint(with: [.fixed, .variable, .overDataLimit, .roaming]))
            XCTAssertEqual($0.address, HostAddress.current())
            reported.fulfill()
        }
        wait(for: [reported], timeout: 10)
        observation.cancel()
    }

    func testAnotherAddressIsReportedWhileTheConnectionStaysUp() {
        let saved = Platform.current
        defer { Platform.install(saved) }
        let cable = Data([10, 0, 0, 2]), radio = Data([192, 168, 1, 7])
        var address = cable
        WindowsPlatform.install(address: { address })
        let first = expectation(description: "cable"), second = expectation(description: "radio")
        var addresses: [Data?] = []
        let observation = Platform.current.network.observePath(on: .main) { path in
            addresses.append(path.address)
            (path.address == cable ? first : second).fulfill()
        }
        defer { observation.cancel() }
        wait(for: [first], timeout: 10)
        address = radio
        HostNetwork.changed()
        wait(for: [second], timeout: 10)
        XCTAssertEqual(addresses, [cable, radio])
    }

    func testAChangeReachesEveryObserverUntilItIsCancelled() {
        var calls: [String] = []
        let first = HostNetwork().observeNetworkChanges { calls.append("first") }
        let second = HostNetwork().observeNetworkChanges { calls.append("second") }
        HostNetwork.changed()
        XCTAssertEqual(calls.sorted(), ["first", "second"])
        first.cancel()
        HostNetwork.changed()
        XCTAssertEqual(calls.sorted(), ["first", "second", "second"])
        second.cancel()
        HostNetwork.changed()
        XCTAssertEqual(calls.count, 3)
    }
}
#endif
