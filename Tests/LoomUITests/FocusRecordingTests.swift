import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@_spi(LoomTools) @testable import LoomUI

final class FocusRecordingTests: LoomUITestCase {
    private let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("rust/runtime/tests/fixtures")
    private var pressed: [String] = []

    private func open(_ page: Data) throws -> LoomView {
        let view = shown(LoomView(document: try Document(data: page), theme: .light, frame: NSRect(x: 0, y: 0, width: 400, height: 400), trust: .app))
        view.onEmit = { [weak self] name, _ in self?.pressed.append(name) }
        view.window?.makeFirstResponder(view)
        return view
    }

    private func play(_ step: String, on view: LoomView) throws -> String {
        let words = step.components(separatedBy: " ")
        pressed = []
        switch words[0] {
        case "key": XCTAssertTrue(view.automationKey(words[1]), step)
        case "set": view.runtime.set(words[1], Int(words[2]).map(Value.int) ?? .bool(words[2] == "true"))
        default: view.window?.setContentSize(NSSize(width: try XCTUnwrap(Double(words[1])), height: 400))
        }
        view.updateNow()
        let ring = view.focusRing, place = ring.frame
        let outline = ring.superlayer == nil || ring.isHidden ? "-" : [place.minX, place.minY, place.width, place.height].map { "\(Double($0))" }.joined(separator: " ")
        return [step, view.focused?.style.id ?? "-", outline, pressed.isEmpty ? "-" : pressed.joined(separator: " ")].joined(separator: " | ")
    }

    func testTheFocusMovesAsInTheRecordingForRust() throws {
        let file = fixtures.appendingPathComponent("focus-keys.txt")
        let recorded = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init)
        let records = ProcessInfo.processInfo.environment["LOOM_RECORD"] == "1"
        let source = try String(contentsOf: fixtures.appendingPathComponent("focus-keys.loom"), encoding: .utf8)
        let page = try LoomCompiler.compile(source).encoded()
        var view = try open(page), played = [page.map { String(format: "%02x", $0) }.joined()], name = ""
        for line in recorded.dropFirst() {
            if line.hasPrefix("case ") {
                view = try open(page)
                name = line
                played.append(line)
            } else {
                played.append(try play(line.components(separatedBy: " | ")[0], on: view))
                if !records { XCTAssertEqual(played.last, line, name) }
            }
        }
        if records { try (played.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8) }
        XCTAssertEqual(played.count, 435)
    }
}
