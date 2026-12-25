#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
@testable import LoomNavigation
@_spi(LoomTools) @testable import LoomUI
import XCTest

final class ProfileMembersTests: XCTestCase {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    private final class Pictures: LoomViewSurface {
        let session: LoomLayoutSession
        var inputCaptureHint: String?
        var textFieldInset: CGFloat = 8
        var dragThreshold: CGFloat = 3
        var secretTexts: [String: String] = [:]
        var asked: [String] = []

        init(_ request: LoomViewSurfaceRequest) {
            session = LoomLayoutSession(document: request.document, state: request.state, measurer: Measurer(), environment: request.environment,
                                        libraries: request.context.libraries, trust: request.trust)
        }

        func wear(_ theme: LoomTheme) {}
        func setSecretText(_ text: String?, for name: String) {}
        func snapshot(scale: CGFloat) -> LoomPixelImage? { nil }

        func picture(of element: Element, scale: CGFloat) -> LoomPixelImage? {
            asked.append("\(element.style.id) \(scale)")
            let width = Int(element.frame.width * scale), height = Int(element.frame.height * scale)
            return LoomBitmap.image([UInt8](repeating: 200, count: width * height * 4), width: width, height: height, bytesPerRow: width * 4, space: LoomRasterSpace.sRGB)
        }
    }

    private let window = LoomViewWindow(size: CGSize(width: 200, height: 200))

    override func tearDown() { LoomView.makeSurface = nil }

    private func page() throws -> (view: LoomView, surface: Pictures) {
        LoomView.makeSurface = { Pictures($0) }
        let source = "VStack(alignment: .leading, spacing: 0) { Rect().frame(width: 100, height: 20).id(\"header\"); Rect().frame(width: 100, height: 30).id(\"body\") }"
        let view = LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 10, y: 10, width: 100, height: 60), trust: .app)
        window.root.addSubview(view)
        return (view, view.surface as! Pictures)
    }

    func testAViewBecomesLayerBackedWhenItWantsALayer() throws {
        XCTAssertTrue(try page().view.wantsLayer)
        let view = LoomHostView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        XCTAssertFalse(view.wantsLayer)
        view.wantsLayer = true
        XCTAssertTrue(view.wantsLayer)
        XCTAssertIdentical(view.layer, view.layer)
        let other = LoomHostView(frame: .zero)
        _ = other.layer
        XCTAssertTrue(other.wantsLayer)
    }

    func testAllFourCornersAreMaskedUntilTheLayerSaysOtherwise() {
        let view = LoomHostView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        XCTAssertEqual(view.layer?.maskedCorners, .all)
        XCTAssertEqual(SimpleLayer().maskedCorners, .all)
        view.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        XCTAssertEqual(view.maskedCorners, [.layerMinXMinYCorner, .layerMaxXMinYCorner])
        view.maskedCorners = .layerMaxXMaxYCorner
        XCTAssertEqual(view.layer?.maskedCorners, .layerMaxXMaxYCorner)
        let radii = CACornerMask([.layerMinXMinYCorner, .layerMaxXMaxYCorner]).radii(6)
        XCTAssertEqual([radii.topLeft, radii.topRight, radii.bottomRight, radii.bottomLeft], [6, 0, 6, 0])
        XCTAssertEqual(CACornerMask(rawValue: 15), .all)
        let copy = SimpleLayer(layer: view.layer as Any)
        XCTAssertEqual(copy.maskedCorners, .layerMaxXMaxYCorner)
    }

    func testAViewKeepsTheRoleItWasGiven() {
        let view = LoomHostView(frame: .zero)
        XCTAssertNil(view.accessibilityRole())
        view.setAccessibilityRole(.group)
        XCTAssertEqual(view.accessibilityRole(), .group)
        view.setAccessibilityRole(.image)
        XCTAssertEqual(view.accessibilityRole(), .image)
        view.setAccessibilityRole(nil)
        XCTAssertNil(view.accessibilityRole())
    }

    func testARegionOfAHostKeepsItsViewItsRectAndItsHooks() {
        let host = LoomHostView(frame: CGRect(x: 0, y: 0, width: 100, height: 100)), landing = SimpleLayer()
        var holds: [Bool] = []
        let region = LoomDocumentModal.Region(host: host, rect: CGRect(x: 4, y: 5, width: 30, height: 30), cornerRadius: 15, onHold: { holds.append($0) }, landing: { landing })
        XCTAssertIdentical(region.view, host)
        XCTAssertEqual(region.rect, CGRect(x: 4, y: 5, width: 30, height: 30))
        XCTAssertEqual(region.cornerRadius, 15)
        region.onHold?(true)
        XCTAssertEqual(holds, [true])
        XCTAssertIdentical(region.landingLayer?(), landing)
        let plain = LoomDocumentModal.Region(host: host, rect: .zero)
        XCTAssertEqual(plain.cornerRadius, 0)
        XCTAssertNil(plain.onHold)
        XCTAssertNil(plain.landingLayer)
    }

    func testAnInteractionViewShowsThePictureOfItsElement() throws {
        let (view, surface) = try page()
        let proxy = try XCTUnwrap(view.interactionView(id: "body") as? LoomInteractionView)
        XCTAssertEqual(proxy.frame.size, CGSize(width: 100, height: 30))
        XCTAssertEqual(proxy.frame, view.renderedFrame(try XCTUnwrap(view.element(id: "body"))))
        let image = try XCTUnwrap(proxy.elementSnapshot)
        XCTAssertEqual([image.width, image.height], [100, 30])
        XCTAssertEqual(surface.asked, ["body 1.0"])
        XCTAssertIdentical(view.interactionView(id: "body"), proxy)
        XCTAssertNil((view.interactionView(id: "missing") as? LoomInteractionView)?.elementSnapshot)
    }

    func testAnInteractionViewMadeWithoutASnapshotShowsNone() throws {
        let (view, surface) = try page()
        let proxy = try XCTUnwrap(view.interactionView(id: "header", capturesSnapshot: false) as? LoomInteractionView)
        XCTAssertNil(proxy.elementSnapshot)
        XCTAssertTrue(surface.asked.isEmpty)
        _ = view.interactionView(id: "header")
        XCTAssertNotNil(proxy.elementSnapshot)
    }
}
#endif
