import Foundation
import LoomCompiler
import LoomCore
@testable import LoomUI
import XCTest

final class NativeContainerCornersTests: XCTestCase {
    private final class Library: LoomHostProvider {
        let nativeHost: LoomHost = LoomPlatformView(frame: .zero)
        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    func testOnlyTheCornersWithARadiusAreRound() throws {
        let container = LoomNativeContainer.wrapping(Library())
        let view = LoomView(document: try LoomCompiler.compile("""
        state corners = [6, 9, 0, 0]
        if corners == nil { Media("video").frame(width: 80, height: 60).cornerRadius(5).id("video") }
        else { Media("video").frame(width: 80, height: 60).cornerRadius(topLeading: corners[0], topTrailing: corners[1], bottomLeading: corners[2], bottomTrailing: corners[3]).id("video") }
        """), frame: CGRect(x: 0, y: 0, width: 80, height: 60), media: { _, _ in container }, trust: .app)
        let cases: [([Int]?, LoomPlatformCorners, CGFloat)] = [
            ([6, 9, 0, 0], [.layerMinXMinYCorner, .layerMaxXMinYCorner], 9), ([0, 0, 4, 0], .layerMinXMaxYCorner, 4), ([0, 0, 0, 3], .layerMaxXMaxYCorner, 3),
            ([1, 2, 3, 4], LoomPlatformCorners(rawValue: 15), 4), ([0, 0, 0, 0], [], 0), (nil, LoomPlatformCorners(rawValue: 15), 5),
        ]
        for (radii, corners, radius) in cases {
            view.publish("corners", radii.map { .list($0.map { .int($0) }) } ?? .null)
            view.updateNow()
            let layer = try XCTUnwrap(container.view.layer)
            XCTAssertEqual(layer.maskedCorners, corners, "\(radii ?? [])")
            XCTAssertEqual(layer.cornerRadius, radius)
        }
    }
}
