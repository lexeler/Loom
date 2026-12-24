#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
import LoomGeometry
@testable import LoomNavigation
@testable import LoomUI
import XCTest

final class PortableHostMembersTests: XCTestCase {
    private final class Artwork: LoomHostedArtwork {
        var played: [Bool] = []
        override func playbackChanged() { played.append(isPlayable) }
    }

    private let window = LoomViewWindow(size: CGSize(width: 200, height: 200))

    private func view(_ source: String, layers: LoomHostedLayerFactory? = nil) throws -> LoomView {
        let view = LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 0, y: 0, width: 100, height: 100), layers: layers, trust: .app)
        window.root.addSubview(view)
        return view
    }

    func testAViewHearsWhenItsWindowIsBeingResized() throws {
        let view = try view("Rect()")
        var heard: [LoomLiveResizeEvent] = []
        view.onLiveResize = { heard.append($0) }
        window.inLiveResize = true
        window.inLiveResize = true
        window.inLiveResize = false
        XCTAssertEqual(heard, [.began, .ended])
    }

    func testScrollersKeepTheInsetsOfTheHostUnlessTheDocumentHasItsOwn() throws {
        let view = try view("VStack { ScrollView { Rect().frame(width: 10, height: 500) }.frame(height: 40).id(\"plain\") ScrollView { Rect().frame(width: 10, height: 500) }.scrollerInsets(top: 3, bottom: 4).frame(height: 40).id(\"own\") }")
        view.scrollerInsets = NSEdgeInsets(top: 7, left: 0, bottom: 9, right: 0)
        view.updateNow()
        let plain = try XCTUnwrap(view.element(id: "plain")), own = try XCTUnwrap(view.element(id: "own"))
        XCTAssertEqual([plain.shownScrollerInsets.top, plain.shownScrollerInsets.bottom], [7, 9])
        XCTAssertEqual([own.shownScrollerInsets.top, own.shownScrollerInsets.bottom], [3, 4])
        view.scrollerInsets = NSEdgeInsets()
        XCTAssertEqual([plain.shownScrollerInsets.top, plain.shownScrollerInsets.bottom], [0, 0])
    }

    func testHostedMediaRestsInAWindowThatIsNotKey() throws {
        let inside = Artwork(), outside = Artwork()
        let view = try view("VStack { VStack { Media(\"inside\").frame(width: 10, height: 10) }.id(\"calm\") Media(\"outside\").frame(width: 10, height: 10) }") { $0.style.image == "inside" ? inside : outside }
        view.updateNow()
        XCTAssertEqual([inside.isPlayable, outside.isPlayable], [true, true])
        view.pausesWhenInactive = true
        view.inactivePauseRootId = "calm"
        window.isKeyWindow = false
        XCTAssertEqual([inside.isPlayable, outside.isPlayable], [false, true])
        view.inactivePauseRootId = nil
        XCTAssertEqual([inside.isPlayable, outside.isPlayable], [false, false])
        window.isKeyWindow = true
        XCTAssertEqual([inside.isPlayable, outside.isPlayable], [true, true])
    }

    func testATransformedLayerIsShownMovedAndScaled() {
        let layer = SimpleLayer(frame: CGRect(x: 10, y: 20, width: 40, height: 60))
        layer.setAffineTransform(LoomTransform(a: 0.5, b: 0, c: 0, d: 0.5, tx: 4, ty: 6))
        XCTAssertEqual(layer.shownFrame, CGRect(x: 24, y: 41, width: 20, height: 30))
        XCTAssertEqual(layer.shownScale, CGSize(width: 0.5, height: 0.5))
        XCTAssertEqual(layer.presentation()?.frame, layer.shownFrame)
        layer.setAffineTransform(.identity)
        XCTAssertEqual(layer.shownFrame, layer.frame)
    }

    func testAMovedViewFollowsTheMiddleOfItsTransform() throws {
        let host = LoomHostView(frame: CGRect(x: 10, y: 10, width: 100, height: 40))
        let shrunk = LoomTransform(a: 0.5, b: 0, c: 0, d: 0.5, tx: 25, ty: 10 + 8)
        host.layer?.setAffineTransform(shrunk)
        XCTAssertEqual(host.shownFrame, CGRect(x: 10, y: 18, width: 100, height: 40))
        XCTAssertEqual(host.shownOpacity, 1)
        host.layer?.setAffineTransform(.identity)
        XCTAssertEqual(host.shownFrame, host.frame)
    }

    func testARaisedLayerOrViewIsPaintedLast() {
        let root = SimpleLayer(), layers = (0 ..< 3).map { _ in SimpleLayer() }
        layers.forEach(root.addSublayer)
        layers[0].zPosition = 2
        XCTAssertEqual(root.paintedSublayers.map(ObjectIdentifier.init), [layers[1], layers[2], layers[0]].map(ObjectIdentifier.init))
        let host = LoomHostView(frame: .zero), views = (0 ..< 3).map { _ in LoomHostView(frame: .zero) }
        views.forEach(host.addSubview)
        views[1].layer?.zPosition = 1
        XCTAssertEqual(host.paintedSubviews.map(ObjectIdentifier.init), [views[0], views[2], views[1]].map(ObjectIdentifier.init))
    }

    func testAnImageLoadShowsTheLastRequestOnly() throws {
        let load = LoomImageLoad(), pictures = try (1 ... 2).map { try XCTUnwrap(LoomBitmap.image([UInt8](repeating: 255, count: $0 * 4), width: $0, height: 1, bytesPerRow: $0 * 4, space: LoomRasterSpace.sRGB)) }
        var updates: [(LoomPixelImage?, Bool) -> Void] = [], shown: [Int] = []
        load.didDisplay = { shown.append($0.width) }
        load.load { updates.append($0); return nil }
        load.load { updates.append($0); return nil }
        updates[0](pictures[0], false)
        updates[1](pictures[1], true)
        XCTAssertEqual(shown, [2])
        XCTAssertTrue(load.layer.picture === pictures[1])
        load.clear()
        XCTAssertNil(load.image)
    }

    func testSpoilerDustFillsItsWord() {
        let dust = SpoilerDust.make()
        SpoilerDust.update(dust, rect: CGRect(x: 1, y: 2, width: 40, height: 12), color: .white)
        XCTAssertEqual(dust.frame, CGRect(x: 1, y: 2, width: 40, height: 12))
        let first = dust.picture
        XCTAssertNotNil(first)
        SpoilerDust.update(dust, rect: CGRect(x: 1, y: 2, width: 40, height: 12), color: LoomColor(red: 1, green: 0, blue: 0, alpha: 1))
        XCTAssertTrue(dust.picture === first)
        XCTAssertEqual(dust.contentsTint, LoomColor(red: 1, green: 0, blue: 0, alpha: 1))
    }

    func testAnEventGoesOnToTheResponderTheHostChose() throws {
        let lower = try view("Rect()"), upper = try view("Rect()")
        var heard: [String] = []
        lower.onHostScrollWheel = { _ in heard.append("lower"); return true }
        upper.onHostScrollWheel = { _ in heard.append("upper"); return false }
        let wheel = HostEvent(.scroll, in: window, at: CGPoint(x: 5, y: 5))
        XCTAssertFalse(window.send(wheel))
        XCTAssertTrue(upper.nextResponder === window.root)
        upper.nextResponder = lower
        XCTAssertTrue(window.send(wheel))
        XCTAssertEqual(heard, ["upper", "upper", "lower"])
        upper.nextResponder = upper.superview
        XCTAssertNil(upper.chosenResponder)
    }

    func testAnAnimatedRemovalFadesFirst() {
        let root = SimpleLayer(), layer = SimpleLayer()
        root.addSublayer(layer)
        performSublayerRemoval(layer, animated: true, duration: 0.2)
        XCTAssertTrue(layer.superlayer === root)
        performSublayerRemoval(layer, animated: false)
        XCTAssertNil(layer.superlayer)
    }
}
#endif
