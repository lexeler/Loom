@testable import LoomDesktop
@testable import LoomRenderer
import Foundation
import LoomCore
import XCTest

#if os(Windows)
import ucrt
private func duplicate(_ descriptor: Int32) -> Int32 { _dup(descriptor) }
private func restore(_ source: Int32, _ target: Int32) { _ = _dup2(source, target) }
private func shut(_ descriptor: Int32) { _ = _close(descriptor) }
#else
private func duplicate(_ descriptor: Int32) -> Int32 { dup(descriptor) }
private func restore(_ source: Int32, _ target: Int32) { _ = dup2(source, target) }
private func shut(_ descriptor: Int32) { _ = close(descriptor) }
#endif

final class WarningTests: XCTestCase {
    func testWarningsSurviveWithoutErrorOutput() {
        var recorded: [String] = []
        Log.record = { recorded.append($0) }
        defer { Log.record = nil }
        fflush(nil)
        let kept = duplicate(2)
        shut(2)
        Log.warn("picture")
        LoomLibraries.onLateImplementation("app.rows")
        restore(kept, 2)
        shut(kept)
        XCTAssertEqual(recorded, ["picture"])
    }
}
