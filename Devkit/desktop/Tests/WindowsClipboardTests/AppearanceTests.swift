#if LOOM_PLATFORM_SERVICES
import Foundation
import HostInput
import PlatformServices
import PlatformWindows
import XCTest
@testable import WindowsClipboard

private final class FakeSettings: WindowsSettingsSource {
    let observers = HostObservers()
    var settings = WindowsSystemSettingsSnapshot()

    func currentSettings() -> WindowsSystemSettingsSnapshot { settings }
    func observeChanges(_ handler: @escaping () -> Void) -> PlatformObservation { observers.add(handler) }

    func change(_ edit: (inout WindowsSystemSettingsSnapshot) -> Void) {
        edit(&settings)
        observers.notify()
    }
}

final class AppearanceTests: XCTestCase {
    func testThePlatformFollowsTheSystemSettings() throws {
        let source = FakeSettings()
        let platform = WindowsPlatform(FakeOwner(), appearance: WindowsAppearanceCenter(source: source, deliver: { $0() }))
        var calls: [String] = []
        let appearance = platform.application.observeAppearance { calls.append("appearance") }
        let display = platform.accessibility.observeDisplayOptions { calls.append("display") }
        XCTAssertEqual(platform.application.effectiveAppearance, .light)
        XCTAssertNil(platform.application.accentColor)
        XCTAssertFalse(platform.accessibility.reduceMotion)
        XCTAssertFalse(platform.accessibility.reduceTransparency)

        source.change {
            $0.appsUseLightTheme = 0
            $0.accentColorABGR = 0xff00_80ff
        }
        XCTAssertEqual(calls, ["appearance"])
        XCTAssertEqual(platform.application.effectiveAppearance, .dark)
        let accent = try XCTUnwrap(platform.application.accentColor)
        XCTAssertEqual([accent.red, accent.green, accent.blue, accent.alpha], [1, 128.0 / 255, 0, 1])

        source.change {
            $0.clientAreaAnimation = false
            $0.enableTransparency = 0
        }
        XCTAssertEqual(calls, ["appearance", "display"])
        XCTAssertTrue(platform.accessibility.reduceMotion)
        XCTAssertTrue(platform.accessibility.reduceTransparency)

        source.change { _ in }
        XCTAssertEqual(calls.count, 2)
        appearance.cancel()
        display.cancel()
        source.change {
            $0.appsUseLightTheme = 1
            $0.clientAreaAnimation = true
        }
        XCTAssertEqual(calls.count, 2)
    }

    func testWithoutSettingsTheBaseStaysInstalled() {
        let platform = WindowsPlatform(FakeOwner())
        XCTAssertTrue(platform.application === Platform.current.application)
        XCTAssertTrue(platform.accessibility === Platform.current.accessibility)
    }

    #if os(Windows)
    func testWindowsReportsItsSettings() throws {
        let settings = HostAppearance().currentSettings()
        XCTAssertNotNil(settings.appsUseLightTheme)
        XCTAssertNotNil(settings.clientAreaAnimation)
        XCTAssertNotNil(settings.enableTransparency)
        XCTAssertEqual(try XCTUnwrap(settings.accentColorABGR) >> 24, 0xff)
    }

    func testTheInstalledPlatformHearsAChange() {
        let saved = Platform.current
        defer { Platform.install(saved) }
        WindowsPlatform.install()
        XCTAssertTrue(Platform.current.accessibility is WindowsAccessibility)
        var calls = 0
        let observation = HostAppearance().observeChanges { calls += 1 }
        HostAppearance.changed()
        XCTAssertEqual(calls, 1)
        observation.cancel()
        HostAppearance.changed()
        XCTAssertEqual(calls, 1)
    }
    #endif
}
#endif
