import AppKit
import XCTest
@testable import LoomCore
@testable import LoomUI

final class HostTextSpanTests: XCTestCase {
    func testDictionarySpanRecordHasSortedGenHostTextShape() throws {
        let dictionarySpan: Value = .record([
            "text": .string("Hello world"),
            "host": .string("chat/message/1"),
            "gen": .int(42),
        ])
        guard case let .record(record) = dictionarySpan else {
            return XCTFail("expected record value")
        }
        XCTAssertEqual(record.shape.keys, ["gen", "host", "text"])
        XCTAssertEqual(record["gen"], .int(42))
        XCTAssertEqual(record["host"], .string("chat/message/1"))
        XCTAssertEqual(record["text"], .string("Hello world"))
        XCTAssertEqual(LoomHostText.id(.list([dictionarySpan])), "chat/message/1")

        let intSpan = LoomHostText.span(id: "chat/message/1", generation: 42, text: "Hello world")
        let uintSpan = LoomHostText.span(id: "chat/message/1", generation: UInt64(42), text: "Hello world")
        XCTAssertEqual(intSpan, dictionarySpan)
        XCTAssertEqual(uintSpan, dictionarySpan)
        if case let .record(built) = intSpan {
            XCTAssertTrue(built.shape === LoomHostText.spanShape)
            XCTAssertTrue(built.shape === record.shape)
        } else {
            XCTFail("expected record from LoomHostText.span")
        }
        XCTAssertEqual(LoomHostText.spans(id: "chat/message/1", generation: 42, text: "Hello world"), .list([dictionarySpan]))
        XCTAssertEqual(LoomHostText.spans(id: "chat/message/1", generation: UInt64(42), text: "Hello world"), .list([dictionarySpan]))
        XCTAssertEqual(LoomHostText.id(LoomHostText.spans(id: "chat/message/1", generation: UInt64(42), text: "")), "chat/message/1")
    }

    func testAttributedTextPopulatesHostTextSpanRecordAndClearsOnEmpty() throws {
        let view = LoomAttributedText(frame: .zero)
        let loom = try XCTUnwrap(view.subviews.first as? LoomView)
        let attributed = NSAttributedString(
            string: "Host text sample",
            attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor]
        )
        view.update(LoomCoreTextBackend.Label(input: attributed), width: 200, lineLimit: 1)

        let populated = try XCTUnwrap(loom.runtime.value(of: "content"))
        XCTAssertEqual(LoomHostText.id(populated), "text")
        guard case let .list(items) = populated, items.count == 1, case let .record(record) = items[0] else {
            return XCTFail("expected single span record")
        }
        XCTAssertEqual(record.shape.keys, ["gen", "host", "text"])
        XCTAssertEqual(record["host"], .string("text"))
        XCTAssertEqual(record["text"], .string("Host text sample"))
        let firstGen = try XCTUnwrap(record["gen"]?.asInt)
        XCTAssertGreaterThan(firstGen, 0)

        view.update(LoomCoreTextBackend.Label(input: NSAttributedString(string: "")), width: 200, lineLimit: 1)
        let cleared = try XCTUnwrap(loom.runtime.value(of: "content"))
        XCTAssertEqual(cleared, .list([]))
        XCTAssertNil(LoomHostText.id(cleared))
    }

    func testAttributedTextReportsTheOriginalLinkValueOnClickAndHitsOnlyOverLinks() throws {
        final class Payload: NSObject {}
        let payload = Payload()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 80), styleMask: [.borderless], backing: .buffered, defer: false)
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 80))
        window.contentView = host
        let view = LoomAttributedText(frame: .zero)
        host.addSubview(view)
        let font = NSFont.systemFont(ofSize: 13)
        let text = NSMutableAttributedString(string: "Plain words then a link", attributes: [.font: font, .foregroundColor: NSColor.labelColor])
        let linkRange = (text.string as NSString).range(of: "a link")
        text.addAttribute(.link, value: payload, range: linkRange)
        view.update(LoomCoreTextBackend.Label(input: text), width: 280, lineLimit: 1)
        view.setFrameOrigin(NSPoint(x: 10, y: 20))
        let loom = try XCTUnwrap(view.subviews.first as? LoomView)
        XCTAssertNotEqual(loom.runtime.value(of: "content"), .list([]))
        XCTAssertGreaterThan(view.frame.width, 100)

        let plainWidth = NSAttributedString(string: "Plain words then ", attributes: [.font: font]).size().width
        let linkPoint = NSPoint(x: view.frame.minX + plainWidth + 10, y: view.frame.midY)
        let plainPoint = NSPoint(x: view.frame.minX + 8, y: view.frame.midY)
        XCTAssertNil(host.hitTest(linkPoint).flatMap { $0 === loom ? $0 : nil }, "no hits without a link handler")

        var opened: [Any] = []
        view.onLink = { opened.append($0) }
        XCTAssertTrue(host.hitTest(linkPoint) === loom)
        XCTAssertFalse(host.hitTest(plainPoint) === loom)

        loom.mouseDown(with: event(host, .leftMouseDown, linkPoint))
        loom.mouseUp(with: event(host, .leftMouseUp, linkPoint))
        XCTAssertEqual(opened.count, 1)
        XCTAssertTrue(opened.first as AnyObject === payload)

        view.update(LoomCoreTextBackend.Label(input: NSAttributedString(string: "No links", attributes: [.font: font, .foregroundColor: NSColor.labelColor])), width: 280, lineLimit: 1)
        XCTAssertNil(view.hitTest(linkPoint))
    }

    func testAttributedTextExposesItsLinksToAccessibilityOnlyWhenTheyCanBeOpened() throws {
        final class Payload: NSObject {}
        let payload = Payload()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 80), styleMask: [.borderless], backing: .buffered, defer: false)
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 80))
        window.contentView = host
        let view = LoomAttributedText(frame: .zero)
        host.addSubview(view)
        let font = NSFont.systemFont(ofSize: 13)
        let text = NSMutableAttributedString(string: "Subscribe to Premium to add effects", attributes: [.font: font, .foregroundColor: NSColor.labelColor])
        text.addAttribute(.link, value: payload, range: (text.string as NSString).range(of: "Premium"))
        XCTAssertNil(view.displayedText)
        view.update(LoomCoreTextBackend.Label(input: text), width: 280, lineLimit: 2)
        XCTAssertEqual(view.displayedText, text.string)
        let loom = try XCTUnwrap(view.subviews.first as? LoomView)
        XCTAssertFalse(view.isAccessibilityElement())
        XCTAssertTrue(Self.elements(of: loom).isEmpty)

        var opened: [Any] = []
        view.onLink = { opened.append($0) }
        let elements = Self.elements(of: loom)
        let link = try XCTUnwrap(elements.first { $0.accessibilityRole() == .link })
        XCTAssertEqual(link.accessibilityLabel(), "Premium")
        XCTAssertTrue(elements.contains { ($0.accessibilityLabel() ?? "").contains("Subscribe to Premium to add effects") })
        XCTAssertTrue(link.accessibilityPerformPress())
        XCTAssertEqual(opened.count, 1)
        XCTAssertTrue(opened.first as AnyObject === payload)

        view.update(LoomCoreTextBackend.Label(input: NSAttributedString(string: "No links", attributes: [.font: font, .foregroundColor: NSColor.labelColor])), width: 280, lineLimit: 1)
        XCTAssertTrue(Self.elements(of: loom).isEmpty)
    }

    private static func elements(of root: NSObject) -> [NSAccessibilityElement] {
        let children: [Any]
        if let view = root as? NSView {
            children = view.accessibilityChildren() ?? []
        } else if let element = root as? NSAccessibilityElement {
            children = element.accessibilityChildren() ?? []
        } else {
            children = []
        }
        let elements = children.compactMap { $0 as? NSAccessibilityElement }
        return elements + elements.flatMap { Self.elements(of: $0) }
    }
}
