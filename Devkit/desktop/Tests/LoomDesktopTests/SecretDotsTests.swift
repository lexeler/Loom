@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class SecretDotsTests: XCTestCase {
    override func setUp() {
        super.setUp()
        prepareDesktopText()
    }

    private func open(_ text: String, _ modifiers: String = "", rightToLeft: Bool = false) throws -> (screen: Screen, field: Field, layout: FieldLayout) {
        let source = "state text = \"\(text)\"\nVStack { TextField(\"Password\", text: $text).secure()\(modifiers).id(\"password\").frame(width: 200) }"
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: CGSize(width: 240, height: 100), state: [:], rightToLeft: rightToLeft)
        screen.frame(screen.size, scale: 1, time: 0)
        XCTAssertTrue(screen.focus(on: "password"))
        screen.frame(screen.size, scale: 1, time: 0)
        let field = try XCTUnwrap(screen.painter.field)
        return (screen, field, FieldLayout(try XCTUnwrap(field.element), screen.type, field: field, texts: screen.painter.texts))
    }

    func testDotsHaveTheSizeOfAppKit() throws {
        for (font, diameter, rise) in [("size: 13", 5.54, 4.58), ("size: 17", 7.24, 5.99), ("size: 13, weight: .bold", 6.39, 4.58)] {
            let layout = try open("abcdef", ".font(\(font))").layout, dots = layout.dots
            XCTAssertEqual(dots.count, 6)
            for dot in dots {
                XCTAssertEqual(Double(dot.width), diameter, accuracy: 0.02, font)
                XCTAssertEqual(Double(dot.midY), layout.top + layout.block.baselines[0] - rise, accuracy: 0.02, font)
            }
            let bullet = Double(try open("", ".font(\(font))").screen.type.line("•", layout.block.layout.face, Ink(0, 0, 0)).size.width)
            XCTAssertGreaterThan(Double(dots[1].minX), Double(dots[0].maxX) + 1)
            XCTAssertGreaterThan(Double(dots[1].minX - dots[0].minX), bullet)
        }
    }

    func testTheCaretStandsBetweenDotsAndClicksReachIt() throws {
        for rightToLeft in [false, true] {
            let (screen, field, layout) = try open("a👩‍👧b", rightToLeft: rightToLeft)
            let dots = layout.dots, offsets = [0, 1, 6, 7], element = try XCTUnwrap(field.element)
            XCTAssertEqual(dots.count, 3)
            for (index, dot) in dots.enumerated() {
                let left = layout.caret(offsets[index]).minX, right = layout.caret(offsets[index + 1]).minX
                XCTAssertEqual(Double(dot.midX), Double(left + right) / 2, accuracy: 0.01)
                for (part, offset) in [(-0.5, offsets[index]), (0.5, offsets[index + 1])] {
                    let point = screen.window(element).apply(CGPoint(x: dot.midX + dot.width * CGFloat(part) * 0.8, y: dot.midY))
                    screen.down(point, button: 0, clicks: 1, modifiers: 0)
                    screen.up(point, button: 0, clicks: 1, modifiers: 0)
                    XCTAssertEqual(field.edit.caret, offset)
                }
            }
            let selected = try XCTUnwrap(layout.rects(0..<7).first)
            XCTAssertTrue(selected.minX <= dots[0].minX && selected.maxX >= dots[2].maxX)
        }
    }

    func testOnlyDotsInsideTheFieldAreDrawn() throws {
        XCTAssertEqual(try open("").layout.dots, [])
        let long = try open(String(repeating: "a", count: 200))
        XCTAssertTrue((10..<30).contains(long.layout.dots.count))
        XCTAssertLessThanOrEqual(try XCTUnwrap(long.layout.dots.last).midX, long.layout.clip.maxX)
    }

    private func everyDot(_ layout: FieldLayout) -> [CGRect] {
        let dots = SecretDots(layout.block.layout.face), size = CGFloat(dots.diameter), block = layout.block
        return (0..<block.lines).flatMap { line -> [CGRect] in
            let lead = layout.lead(line), y = CGFloat(layout.top + block.baselines[line] - dots.rise) - size / 2
            return stride(from: block.start(line), to: block.end(line), by: 3).compactMap { byte in
                let middle = (block.x(line, byte) + block.x(line, byte + 3)) / 2
                let dot = CGRect(x: CGFloat(lead + middle) - size / 2, y: y, width: size, height: size)
                return dot.intersects(layout.clip) ? dot : nil
            }
        }
    }

    func testTheDotsAreTheSameAsWhenEveryCharacterIsVisited() throws {
        for rightToLeft in [false, true] {
            for modifiers in ["", ".textAlign(.end)", ".lineLimit(3)", ".font(size: 17, weight: .bold)"] {
                for count in [1, 6, 23, 24, 25, 200] {
                    let (screen, field, _) = try open(String(repeating: "a", count: count), modifiers, rightToLeft: rightToLeft)
                    for offset in [0, count / 2, count] {
                        field.edit.place(offset)
                        for shift in [field.shift, field.shift / 2, field.shift + 3.3] {
                            field.shift = shift
                            let layout = FieldLayout(try XCTUnwrap(field.element), screen.type, field: field, texts: screen.painter.texts)
                            XCTAssertEqual(layout.dots, everyDot(layout), "\(modifiers) \(count) \(offset) \(shift) \(rightToLeft)")
                        }
                    }
                }
            }
        }
    }

    func testALongPasswordVisitsOnlyWhatIsSeenAndWorksAtBothEnds() throws {
        let count = 10_000
        for rightToLeft in [false, true] {
            let (screen, field, _) = try open(String(repeating: "a", count: count), rightToLeft: rightToLeft)
            let element = try XCTUnwrap(field.element)
            for (key, end, part) in [("home", 0, -0.4), ("end", count, 0.4)] {
                screen.key(key, modifiers: 0)
                screen.frame(screen.size, scale: 1, time: 0)
                XCTAssertEqual(field.edit.caret, end)
                let layout = FieldLayout(element, screen.type, field: field, texts: screen.painter.texts), dots = layout.dots
                XCTAssertLessThan(layout.secrets(0).count / 3, 40)
                XCTAssertGreaterThan(dots.count, 10)
                XCTAssertEqual(dots, everyDot(layout))
                let caret = layout.caret(end)
                XCTAssertTrue(caret.minX >= layout.clip.minX && caret.maxX <= layout.clip.maxX, "\(caret) \(layout.clip)")
                let dot = try XCTUnwrap(end == 0 ? dots.first : dots.last)
                field.edit.place(count / 2)
                let point = screen.window(element).apply(CGPoint(x: dot.midX + dot.width * CGFloat(part), y: dot.midY))
                screen.down(point, button: 0, clicks: 1, modifiers: 0)
                screen.up(point, button: 0, clicks: 1, modifiers: 0)
                XCTAssertEqual(field.edit.caret, end)
            }
        }
    }
}
