#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
@testable import LoomNavigation
@_spi(LoomDesktop) @testable import LoomUI
import XCTest

final class DocumentModalViewPortableTests: XCTestCase {
    private func modalDocument(fade: String? = nil) throws -> Document {
        let modifier = fade.map { ".mask([\"verticalFade\": \($0)])" } ?? ""
        return try LoomCompiler.compile("""
        state shown = true
        state bw = 500
        state bh = 400
        state requested = [200, 120]
        ZStack(alignment: .topLeading) {
            if shown {
                VStack {
                    Media("modal:content").fillWidth().fillHeight()\(modifier).id("modal.content")
                }.frame(width: requested[0], height: requested[1]).id("modal.container")
            }
        }.fillWidth().fillHeight()
        """)
    }

    func testReattachContainerGuardsTargetAndReloadRefreshesContentSlot() throws {
        let document = try modalDocument()
        let chrome = LoomDocumentModal.Chrome(document: document, state: [:], context: LoomUIContext(theme: .light, localize: { $0 }))
        let modalView = LoomDocumentModalView(frame: CGRect(x: 0, y: 0, width: 500, height: 400), chrome: chrome)

        let container = try XCTUnwrap(modalView.containerElement)
        XCTAssertTrue(modalView.containerHost.superview === modalView.loomView)
        XCTAssertEqual(modalView.containerHost.frame, modalView.containerFrame)
        XCTAssertEqual(modalView.loomView.presentedElements.map(ObjectIdentifier.init), [ObjectIdentifier(container)])
        XCTAssertTrue(modalView.contentView.isDescendant(of: modalView.containerHost))

        let unrelated = LoomHostView(frame: .zero)
        modalView.containerHost.removeFromSuperview()
        modalView.reattachContainer(unrelated)
        XCTAssertNil(modalView.containerHost.superview)
        modalView.reattachContainer(modalView.containerHost)
        XCTAssertTrue(modalView.containerHost.superview === modalView.loomView)
        XCTAssertEqual(modalView.containerHost.frame, modalView.containerFrame)

        modalView.set(["shown": .bool(false)])
        XCTAssertNil(modalView.containerElement)
        XCTAssertNil(modalView.containerHost.superview)
        XCTAssertTrue(modalView.loomView.presentedElements.isEmpty)

        modalView.set(["shown": .bool(true)])
        XCTAssertTrue(modalView.containerHost.superview === modalView.loomView)

        var resized: [CGSize] = []
        modalView.onParentResize = { resized.append($0) }
        modalView.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
        XCTAssertEqual(resized, [CGSize(width: 640, height: 480)])
        XCTAssertEqual(modalView.value("bw"), .double(640))
        XCTAssertEqual(modalView.value("bh"), .double(480))
        XCTAssertEqual(modalView.loomView.frame, modalView.bounds)

        let child = LoomHostView(frame: CGRect(x: 0, y: 0, width: 200, height: 120))
        modalView.contentView.addSubview(child)
        XCTAssertNil(child.madeLayer?.mask)

        modalView.reload(try modalDocument(fade: "[0.1, 0.9]"))
        XCTAssertNotNil(child.madeLayer?.mask)

        modalView.update(context: LoomUIContext(theme: .dark, localize: { $0 }))
        XCTAssertNotNil(child.madeLayer?.mask)
    }
}
#endif
