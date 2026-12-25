import LoomCompiler
import LoomCore
@testable import LoomUI
import XCTest

final class DocumentModalViewPolicyTests: XCTestCase {
    func testChromeOverridesRoutingAndResize() {
        let store = LoomDocumentModalImageStore<String>()
        store.base = { $0 }
        store.images["icon"] = "custom"
        XCTAssertEqual(store.image(named: "icon"), "custom")
        XCTAssertEqual(store.image(named: "other"), "other")
        typealias Policy = LoomDocumentModalViewPolicy
        XCTAssertTrue(Policy.passesThrough(redirectsMouse: true, hitsChrome: true))
        XCTAssertFalse(Policy.passesThrough(redirectsMouse: true, hitsChrome: false))
        XCTAssertFalse(Policy.blocksScroll(redirectsMouse: true))
        XCTAssertTrue(Policy.blocksScroll(redirectsMouse: false))
        let values = Policy.resizeStateValues(size: CGSize(width: 41.5, height: 23))
        XCTAssertEqual(values.map { $0.0 }, ["bw", "bh"])
        XCTAssertEqual(values.map { $0.1 }, [.double(41.5), .double(23)])
    }

    func testSharedDocumentModalAnchorContainerAndSurfaceHostBehavior() throws {
        let doc = try LoomCompiler.compile("""
        state bw = 300
        state bh = 200
        ZStack {
            Media("modal:content").frame(width: 160, height: 80).id("modal.content")
            Media("modal:footer").frame(width: 160, height: 20)
        }.frame(width: 200, height: 120).id("modal.container")
        """)
        let footer = LoomPlatformView(frame: CGRect(x: 0, y: 0, width: 160, height: 20))
        let chrome = LoomDocumentModal.Chrome(document: doc, state: [:], context: LoomUIContext(theme: .light, localize: { $0 }), footerView: footer)
        let root = LoomDocumentModalView(frame: CGRect(x: 0, y: 0, width: 300, height: 200), chrome: chrome)
        XCTAssertTrue(root.loomView.nativesFollowPaintOrder)
        XCTAssertEqual(root.loomView.backgroundToken, "clear")
        XCTAssertFalse(root.loomView.acceptsFocus)
        XCTAssertTrue(root.containerHost.followsElementFrame)
        XCTAssertNotNil(root.loomView.usesWindowPointerForPressTarget)
        XCTAssertFalse(root.passesThrough(hit: root.view))
        root.redirectsMouse = true
        XCTAssertTrue(root.passesThrough(hit: root.view))
        XCTAssertTrue(root.passesThrough(hit: root.loomView))
        XCTAssertFalse(root.passesThrough(hit: root.contentView))
        let unrelated = LoomPlatformView(frame: .zero)
        root.containerHost.removeFromSuperview()
        root.reattachContainer(unrelated)
        XCTAssertNil(root.containerHost.superview)
        root.reattachContainer(root.containerHost)
        XCTAssertTrue(root.containerHost.superview === root.loomView)

        let parent = LoomPlatformView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        let first = LoomPlatformView(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
        let second = LoomPlatformView(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
        let third = LoomPlatformView(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
        let parentSurface = ModalViewSurface.of(parent)
        parentSurface.insert(.of(first), below: nil)
        parentSurface.insert(.of(second), below: .of(first))
        parentSurface.insert(.of(third), above: .of(second))
        XCTAssertEqual(parentSurface.children.compactMap(\.view).map(ObjectIdentifier.init), [second, third, first].map(ObjectIdentifier.init))
        XCTAssertTrue(ModalViewSurface.of(first).parent === parentSurface)

        let anchor = InteractionContentAnchor(host: parent)
        XCTAssertFalse(anchor.isAttached)
        XCTAssertNotNil(anchor.child(0))
        XCTAssertNil(anchor.child(9))
        let region = LoomDocumentModal.Region(host: parent, rect: CGRect(x: 1, y: 2, width: 10, height: 10))
        XCTAssertTrue(region.view === parent)
        LoomModalMorphContext.withSource({ parent }) {
            XCTAssertTrue(LoomModalMorphContext.current?() === parent)
        }

        let control = LoomDocumentModalView.HostedControl(view: first)
        let wrapped = LoomNativeContainer.wrapping(control)
        XCTAssertTrue(wrapped.control === control)
        XCTAssertTrue(wrapped.mountHost.appKitView === wrapped.view)
        XCTAssertEqual(wrapped.frame(for: CGRect(x: 2, y: 3, width: 40, height: 50)), CGRect(x: 2, y: 3, width: 40, height: 50))
    }
}
