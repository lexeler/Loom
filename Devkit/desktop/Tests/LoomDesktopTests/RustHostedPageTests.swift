#if os(Linux) || os(Windows)
@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class RustHostedPageTests: XCTestCase {
    func testTheRustPageDrawsAsSwiftAfterPressesThatChangeItsState() throws {
        let was = RustHostedPage.isOn
        defer { RustHostedPage.isOn = was }
        let size = CGSize(width: 400, height: 240)
        let source = """
        state count = 0
        VStack(spacing: 16) {
            Text("Pressed \\(count) times")
            Button("Press me").frame(width: 400, height: 100).onTap { count += 1 }
        }
        """
        let press: [Options.Step] = [.click(200, 150), .wait(1), .click(200, 150), .wait(1)]
        func picture(rust: Bool) throws -> Data {
            RustHostedPage.isOn = rust
            let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
            let data = try pictureData(screen, steps: press)
            XCTAssertEqual(screen.drawsRustPage, rust)
            XCTAssertEqual(screen.runtime.value(of: "count"), .int(2))
            return data
        }
        XCTAssertEqual(try picture(rust: true), try picture(rust: false))
    }
}
#endif
