#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
@testable import LoomNavigation
@testable import LoomUI
import XCTest

final class PortableLayerOwnersTests: XCTestCase {
    private class Sticker: LoomLayerProvider {
        var content = SimpleLayer()
        var plays: [Bool] = [], hosts = 0
        var nativeContent: LoomHostLayer { content }
        var playsMedia: Bool { true }
        func attached(to host: LoomHost?) { hosts += host == nil ? -1 : 1 }
        func setPlayable(_ playable: Bool) { plays.append(playable) }
        func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {}
    }

    private final class MovingSticker: Sticker, LoomHostedMotionLayer {
        var shown: [Bool] = []
        func resize(to size: CGSize, curve: LoomCurve?) {}
        func setShown(_ value: Bool) { shown.append(value) }
    }

    private static let grid = """
    state shows = true
    state width = 20
    HStack(spacing: 0) { Rect().frame(width: 10, height: 20) if shows { Media("a").frame(width: width, height: 20).id("a") } Media("b").frame(width: 20, height: 20).id("b") }
    """
    private let window = LoomViewWindow(size: CGSize(width: 300, height: 300))
    private var made: [String: Sticker] = [:]

    private func grid(at origin: CGPoint = CGPoint(x: 40, y: 60)) throws -> LoomView {
        let view = LoomView(document: try LoomCompiler.compile(Self.grid), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(origin: origin, size: CGSize(width: 50, height: 20)), trust: .app)
        view.hostedLayers = { [weak self] element in
            let sticker = Sticker()
            self?.made[element.style.image] = sticker
            return sticker
        }
        return view
    }

    func testAMountedLayerLiesInTheLayerOfItsElement() throws {
        let view = try grid()
        window.root.addSubview(view)
        let element = try XCTUnwrap(view.element(id: "a")), layer = try XCTUnwrap(made["a"]).content
        let slot = try XCTUnwrap(view.layer(of: element))
        XCTAssertTrue(layer.superlayer === slot)
        XCTAssertEqual(slot.bounds.size, CGSize(width: 20, height: 20))
        XCTAssertFalse(view.layer(of: try XCTUnwrap(view.element(id: "b"))) === slot)
        view.runtime.set("width", .int(16))
        view.updateNow()
        XCTAssertTrue(view.layer(of: element) === slot)
        XCTAssertEqual([slot.bounds.size, layer.bounds.size], [CGSize(width: 16, height: 20), CGSize(width: 16, height: 20)])
        view.runtime.set("shows", .bool(false))
        view.updateNow()
        XCTAssertNil(view.layer(of: element))
        XCTAssertNil(layer.superlayer)
    }

    func testALayerNamesTheHostItIsIn() throws {
        let view = try grid(), plain = LoomHostView(frame: view.bounds), child = SimpleLayer(), loose = SimpleLayer()
        view.updateNow()
        let layer = try XCTUnwrap(made["a"]).content
        XCTAssertTrue(layer.owningHost === view, "also before the view is in a window")
        window.root.addSubview(view)
        XCTAssertTrue(layer.owningHost === view)
        XCTAssertTrue(layer.hostView?.superview === view)
        try XCTUnwrap(plain.layer).addSublayer(child)
        XCTAssertTrue(child.owningHost === plain)
        XCTAssertNil(loose.owningHost)
        view.runtime.set("shows", .bool(false))
        view.updateNow()
        XCTAssertNil(layer.owningHost)
    }

    func testALayerInADocumentLayerNamesTheOuterHost() throws {
        let sticker = Sticker(), page = LoomHostView(frame: CGRect(x: 100, y: 0, width: 80, height: 80))
        let document = LoomLayerHost(document: try LoomCompiler.compile("Media(\"a\").frame(width: 20, height: 20)"), size: CGSize(width: 20, height: 20), layers: { _ in sticker }, trust: .app)
        XCTAssertNil(sticker.content.owningHost)
        document.layer.frame.origin = CGPoint(x: 5, y: 6)
        try XCTUnwrap(page.layer).addSublayer(document.layer)
        window.root.addSubview(page)
        XCTAssertTrue(sticker.content.owningHost === page)
        XCTAssertEqual(sticker.content.convert(CGRect(x: 1, y: 1, width: 2, height: 2), to: window.root.layer), CGRect(x: 106, y: 7, width: 2, height: 2))
    }

    func testARectGoesFromOneViewToTheLayerOfAnElementInAnother() throws {
        let view = try grid(), other = LoomHostView(frame: CGRect(x: 200, y: 100, width: 50, height: 50)), badge = SimpleLayer(frame: CGRect(x: 3, y: 4, width: 10, height: 10))
        window.root.addSubview(view)
        window.root.addSubview(other)
        try XCTUnwrap(other.layer).addSublayer(badge)
        let slot = try XCTUnwrap(view.layer(of: try XCTUnwrap(view.element(id: "a"))))
        let rect = CGRect(x: 12, y: 2, width: 8, height: 6)
        XCTAssertEqual(slot.convert(rect, from: view.layer), CGRect(x: 2, y: 2, width: 8, height: 6))
        XCTAssertEqual(slot.convert(rect, to: view.layer), CGRect(x: 22, y: 2, width: 8, height: 6))
        XCTAssertEqual(slot.convert(badge.bounds, from: badge), CGRect(x: 153, y: 44, width: 10, height: 10))
        XCTAssertEqual(badge.convert(CGRect(x: 153, y: 44, width: 10, height: 10), from: slot), badge.bounds)
        XCTAssertEqual(slot.convert(CGPoint.zero, to: badge), CGPoint(x: -153, y: -44))
        let flipped = SimpleLayer(frame: CGRect(x: 0, y: 0, width: 50, height: 50)), low = SimpleLayer(frame: CGRect(x: 0, y: 0, width: 50, height: 10))
        flipped.isGeometryFlipped = true
        flipped.addSublayer(low)
        XCTAssertEqual(low.convert(CGRect(x: 0, y: 0, width: 5, height: 2), to: flipped).size, CGSize(width: 5, height: 2))
    }

    func testAReplacementTakesThePlaceOfTheOldLayer() throws {
        let parent = SimpleLayer(), layers = (0 ..< 3).map { _ in SimpleLayer() }, next = SimpleLayer(), elsewhere = SimpleLayer()
        var log: [String] = []
        layers.forEach(parent.addSublayer)
        elsewhere.addSublayer(next)
        window.root.addSubview(LoomLayerView(parent))
        layers[1].didExitHierarchy = { log.append("out") }
        next.didEnterHierarchy = { log.append("in") }
        parent.replaceSublayer(layers[1], with: next)
        XCTAssertEqual(parent.sublayers?.map(ObjectIdentifier.init), [layers[0], next, layers[2]].map(ObjectIdentifier.init))
        XCTAssertEqual(log.sorted(), ["in", "out"])
        XCTAssertNil(layers[1].superlayer)
        XCTAssertEqual(elsewhere.sublayers?.count, 0)
        parent.replaceSublayer(layers[2], with: layers[0])
        XCTAssertEqual(parent.sublayers?.map(ObjectIdentifier.init), [next, layers[0]].map(ObjectIdentifier.init))
        parent.replaceSublayer(layers[1], with: SimpleLayer())
        next.replaceSublayer(layers[0], with: SimpleLayer())
        XCTAssertEqual(parent.sublayers?.count, 2, "a layer that isn't there is not replaced")
        let inner = SimpleLayer()
        next.addSublayer(inner)
        next.replaceSublayer(inner, with: parent)
        XCTAssertTrue(inner.superlayer === next, "a layer can't go into itself")
    }

    func testAProviderSwapsItsLayerWhileItIsMounted() throws {
        let view = try grid()
        window.root.addSubview(view)
        let sticker = try XCTUnwrap(made["a"]), old = sticker.content, next = SimpleLayer()
        sticker.content = next
        old.superlayer?.replaceSublayer(old, with: next)
        view.runtime.set("width", .int(18))
        view.updateNow()
        XCTAssertTrue(made["a"] === sticker, "the element keeps its provider")
        XCTAssertEqual(next.bounds.size, CGSize(width: 18, height: 20))
        XCTAssertTrue(next.isInHierarchy)
        XCTAssertFalse(old.isInHierarchy)
        view.runtime.set("shows", .bool(false))
        view.updateNow()
        XCTAssertFalse(next.isInHierarchy)
        XCTAssertEqual(sticker.hosts, 0)
    }

    func testALayerTakenByAnotherViewStaysThere() throws {
        let first = try grid(), second = try grid(at: CGPoint(x: 40, y: 120))
        window.root.addSubview(first)
        window.root.addSubview(second)
        let sticker = MovingSticker()
        first.hostedLayers = { $0.style.image == "a" ? sticker : nil }
        sticker.content.removeFromSuperlayer()
        second.hostedLayers = { $0.style.image == "a" ? sticker : nil }
        let plays = sticker.plays.last
        first.runtime.set("shows", .bool(false))
        first.updateNow()
        XCTAssertTrue(sticker.content.owningHost === second)
        XCTAssertEqual(sticker.plays.last, plays)
        XCTAssertEqual(sticker.shown.last, true, "the view that lost the layer doesn't hide it")
        XCTAssertEqual(first.subviews.count, 0)
    }

    func testAHiddenLayerDoesNotPlay() throws {
        let view = try grid()
        window.root.addSubview(view)
        view.updateNow()
        let sticker = try XCTUnwrap(made["a"])
        XCTAssertEqual(sticker.plays.last, true)
        sticker.content.isHidden = true
        view.syncHostedPlayback()
        XCTAssertEqual(sticker.plays.last, false)
        sticker.content.isHidden = false
        view.syncHostedPlayback()
        XCTAssertEqual(sticker.plays.last, true)
    }
}
#endif
