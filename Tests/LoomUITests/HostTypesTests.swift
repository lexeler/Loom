import AppKit
import LoomCompiler
import LoomCore
import XCTest
@testable import LoomUI

private final class HostedBox: LoomHostProvider {
    let box = NSView(frame: NSRect(x: 0, y: 0, width: 20, height: 10))
    var nativeHost: LoomHost { box }
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

private final class HostedDot: LoomLayerProvider {
    let dot = CALayer()
    weak var attachedHost: LoomHost?
    var nativeContent: LoomHostLayer { dot }
    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {}
    func attached(to host: LoomHost?) { attachedHost = host }
}

private final class FocusController: LoomController {
    let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 80, height: 20))
    override func firstResponder() -> LoomFocusTarget? { field }
}

final class HostTypesTests: XCTestCase {
    func testPortableProvidersFillTheAppKitRequirements() {
        let box = HostedBox(), dot = HostedDot(), host = NSView()
        let control: LoomNativeControl = box, hosted: LoomHostedLayer = dot
        XCTAssertTrue(control.view === box.box)
        XCTAssertTrue(hosted.layer === dot.dot)
        XCTAssertTrue(control.mountHost === box.box)
        XCTAssertTrue(hosted.mountLayer === dot.dot)
        hosted.mount(in: host)
        XCTAssertTrue(dot.attachedHost === host)
        hosted.mount(in: nil)
        XCTAssertNil(dot.attachedHost)
        hosted.hosted(in: host)
        XCTAssertTrue(dot.attachedHost === host)
        hosted.hosted(in: nil)
        XCTAssertNil(dot.attachedHost)
    }

    func testAHostedLayerNamesItsHostAndTheLayerOfItsElement() throws {
        let source = "HStack(spacing: 0) { Rect().frame(width: 10, height: 10) Media(\"a\").frame(width: 20, height: 10).id(\"a\") }"
        let view = LoomView(document: try LoomCompiler.compile(source), frame: NSRect(x: 0, y: 0, width: 30, height: 10), trust: .app)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 40), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let dot = HostedDot(), loose = CALayer()
        view.hostedLayers = { _ in dot }
        window.contentView?.addSubview(view)
        view.updateNow()
        var media: Element?
        view.runtime.root.forEachDescendant { if $0.kind == .media { media = $0 } }
        let slot = try XCTUnwrap(view.layer(of: try XCTUnwrap(media)))
        XCTAssertTrue(dot.dot.superlayer === slot)
        XCTAssertEqual(slot.convert(dot.dot.bounds, from: dot.dot).size, CGSize(width: 20, height: 10))
        XCTAssertTrue(dot.dot.owningHost === view)
        XCTAssertNil(loose.owningHost)
    }

    func testWindowTakesAPortableFocusTarget() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 40), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let controller = FocusController()
        window.contentView?.addSubview(controller.field)
        XCTAssertFalse(window.hasTextResponder)
        XCTAssertTrue(window.makeFirstResponder(controller.firstResponder()))
        XCTAssertTrue(window.hasTextResponder)
    }

    func testAnEditableDocumentEditorCountsAsATextResponder() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 40), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let view = LoomView(document: Document(nodes: [Node(kind: .spacer)]), trust: .app)
        let editor = LoomTextKitEditor()
        window.contentView?.addSubview(view)
        window.makeFirstResponder(view)
        XCTAssertFalse(window.hasTextResponder)
        editor.attach(to: view)
        window.makeFirstResponder(view)
        XCTAssertTrue(window.hasTextResponder)
        editor.isEditable = false
        XCTAssertFalse(window.hasTextResponder)
    }

    func testNamedTransitions() {
        XCTAssertFalse(ContainedViewLayoutTransition.named("linear", duration: nil).isAnimated)
        for (name, curve) in ["easeInOut": CAMediaTimingFunctionName.easeInEaseOut, "linear": .linear, "spring": .spring, "other": .easeOut] {
            XCTAssertEqual(ContainedViewLayoutTransition.named(name, duration: 0.3).timingFunction, curve)
            XCTAssertEqual(ContainedViewLayoutTransition.named(name, duration: 0.3).duration, 0.3)
        }
    }
}
