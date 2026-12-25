import Foundation
import LinuxPortal
import PlatformServices
import XCTest

final class AppearanceSmokeTests: XCTestCase {
    func testAppearanceInADesktopSession() throws {
        guard let driver = ProcessInfo.processInfo.environment["LOOM_APPEARANCE_SMOKE"] else { throw XCTSkip("LOOM_APPEARANCE_SMOKE is not set") }
        XCTAssertTrue(LinuxPlatform.install())
        let application = Platform.current.application
        let accessibility = Platform.current.accessibility
        var log: [String] = []
        let observations = [
            application.observeAppearance { log.append("appearance") },
            accessibility.observeDisplayOptions { log.append("motion") },
        ]
        defer { observations.forEach { $0.cancel() } }

        func state() -> String {
            let accent = application.accentColor.map { "\($0.red) \($0.green) \($0.blue) \($0.alpha)" } ?? "none"
            return "\(application.effectiveAppearance), accent \(accent), reduced motion \(accessibility.reduceMotion)"
        }
        func check(_ step: String, _ expected: String, events: [String]) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: driver)
            process.arguments = [step]
            try process.run()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0, step)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 1))
            print("appearance smoke: \(step): \(state()), events \(log)")
            XCTAssertEqual(state(), expected, step)
            XCTAssertEqual(log.sorted(), events, step)
            log = []
        }

        try check("dark", "dark, accent 0.25 0.5 1.0 1.0, reduced motion true", events: ["appearance", "motion"])
        try check("repeat", "dark, accent 0.25 0.5 1.0 1.0, reduced motion true", events: [])
        try check("contrast", "dark, accent 0.25 0.5 1.0 1.0, reduced motion true", events: ["motion"])
        XCTAssertTrue(accessibility.reduceTransparency)
        try check("invalid-accent", "dark, accent none, reduced motion true", events: ["appearance"])
        try check("stop", "dark, accent none, reduced motion true", events: [])
        try check("restart-light", "light, accent none, reduced motion false", events: ["appearance", "motion"])
        observations[0].cancel()
        try check("dark", "dark, accent 0.25 0.5 1.0 1.0, reduced motion true", events: ["motion"])
    }
}
