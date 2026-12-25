import XCTest
@testable import LoomCore

final class ThemeDefaultsTests: XCTestCase {
    func testDayAndNightHaveTheirOwnColours() {
        let day = LoomThemeDefaults.colors(dark: false), night = LoomThemeDefaults.colors(dark: true)
        XCTAssertEqual(Set(day.keys), Set(night.keys))
        XCTAssertEqual([day["text"], night["text"]], [0x0000_00ff, 0xffff_ffff])
        XCTAssertEqual([day["accent"], night["accent"]], [0x2481_ccff, 0x3e88_f7ff])
        XCTAssertEqual([day["background"], night["background"]], [0xffff_ffff, 0x1c1c_1eff])
        XCTAssertEqual([day["overlay"], night["overlay"]], [0x0000_0066, 0x0000_0099])
        XCTAssertEqual([day["clear"], night["clear"]], [0, 0])
    }

    func testASystemColourIsTheDefaultColourOfItsName() {
        XCTAssertEqual(LoomThemeDefaults.systemNames.keys.sorted(), ["systemBlue", "systemOrange", "systemTeal", "systemYellow"])
        for colors in [LoomThemeDefaults.colors(dark: false), LoomThemeDefaults.colors(dark: true)] {
            for (system, name) in LoomThemeDefaults.systemNames {
                XCTAssertEqual(system.lowercased(), "system" + name)
                XCTAssertNotNil(colors[name])
                XCTAssertEqual(colors[system], colors[name], system)
            }
        }
    }
}
