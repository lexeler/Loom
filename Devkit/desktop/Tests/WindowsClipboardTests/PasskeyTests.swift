#if os(Windows) && LOOM_PLATFORM_SERVICES
import Foundation
import PlatformServices
import PlatformWindows
import WinSDK
import XCTest
@testable import WindowsClipboard

final class PasskeyTests: XCTestCase {
    private final class Window: PlatformWindow {
        let isKeyWindow = true
        let canBecomeKey = true
        let windowNumber = 0
        let backingScaleFactor: CGFloat = 1
        let visibleScreenFrame: CGRect? = nil
        let contentHost: PlatformHost? = nil
        let pointerLocation: CGPoint = .zero
        let frame: CGRect = .zero
        let isExposed = true
        func hasFocus(in host: PlatformHost) -> Bool { false }
        func orderFrontRegardless() {}
        func setCaptureExclusion(_ rect: CGRect?) -> Bool { true }
        func convertToScreen(_ rect: CGRect) -> CGRect { rect }
        func convertFromScreen(_ rect: CGRect) -> CGRect { rect }
        func host(at point: CGPoint) -> PlatformHost? { nil }
    }

    private let window = Window()
    private let desktop = UInt64(UInt(bitPattern: GetDesktopWindow()))
    private let request = PlatformPasskeyRegistrationRequest(relyingParty: "telegram.org", challenge: Data([1, 2, 3]), userName: "Test", userID: Data([4]), algorithms: [-7, -257])

    func testThePlatformCreatesPasskeysAndDoesNotOfferToSignIn() {
        let platform = WindowsPlatform(FakeOwner())
        XCTAssertTrue(platform.passkeys is WindowsPasskeys)
        XCTAssertTrue(HostPasskeys().isSupported)
        XCTAssertFalse(platform.passkeys.isAvailable)
        let refused = expectation(description: "sign in")
        platform.passkeys.assert(relyingParty: "telegram.org", challenge: Data([1]), anchor: window) {
            XCTAssertNil($0)
            refused.fulfill()
        }
        wait(for: [refused], timeout: 10)
    }

    func testAWindowOfAnotherProgramGetsNoDialog() {
        let passkeys = WindowsPasskeys(host: HostPasskeys(window: { [desktop] in desktop }))
        let done = expectation(description: "refused")
        let observation = passkeys.register(request, anchor: window) {
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual($0, .failure(.cancelled))
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        observation.cancel()
    }

    func testEveryCancelledCreationIsAnsweredOnceAndLetsTheNextOneStart() {
        let passkeys = WindowsPasskeys(host: HostPasskeys(window: { [desktop] in desktop }))
        var answers = [Int](repeating: 0, count: 25)
        for index in answers.indices {
            let observation = passkeys.register(request, anchor: window) {
                XCTAssertEqual($0, .failure(.cancelled))
                answers[index] += 1
            }
            observation.cancel()
            observation.cancel()
        }
        let last = expectation(description: "last")
        let observation = passkeys.register(request, anchor: window) { _ in last.fulfill() }
        wait(for: [last], timeout: 20)
        observation.cancel()
        XCTAssertEqual(answers, [Int](repeating: 1, count: 25))
    }
}
#endif