import Foundation
import LoomCore
import LoomUI
import XCTest

final class ScrollIndicatorStyleTests: XCTestCase {
    private var style: LoomScrollIndicator.Style {
        .init(width: 8, radius: 2, inset: 4, day: .loomSRGB(red: 1, green: 0, blue: 0, alpha: 1),
              night: .loomSRGB(red: 0, green: 0, blue: 1, alpha: 0.75), top: 6, bottom: 7, hoverWidth: 11, hold: 1.5, fade: 0.25)
    }

    func testStyleIsSharedByTheUIAndCore() {
        let saved = LoomUI.LoomScrollIndicator.style
        defer { LoomUI.LoomScrollIndicator.style = saved }
        LoomUI.LoomScrollIndicator.style = style
        XCTAssertEqual(LoomCore.LoomScrollIndicator.style, style)
        XCTAssertEqual(LoomScrollIndicator.color(dark: false, style: style)?.components, [1, 0, 0, 1])
        XCTAssertEqual(LoomScrollIndicator.color(dark: true, style: style)?.components, [0, 0, 1, 0.75])
        LoomCore.LoomScrollIndicator.style = nil
        XCTAssertNil(LoomUI.LoomScrollIndicator.style)
        XCTAssertNil(LoomScrollIndicator.color(dark: false, style: nil))
    }

    func testSkinGapsRespectBothScrollerAndChromeInsets() {
        let scroller: (CGFloat, CGFloat) = (10, 40), chrome: (CGFloat, CGFloat) = (30, 20)
        let plain = LoomScrollIndicator.trackInsets(scroller: scroller, chrome: chrome, style: nil)
        XCTAssertEqual(plain.top, 10)
        XCTAssertEqual(plain.bottom, 40)
        let styled = LoomScrollIndicator.trackInsets(scroller: scroller, chrome: chrome, style: style)
        XCTAssertEqual(styled.top, 36)
        XCTAssertEqual(styled.bottom, 47)
        var half = style
        half.top = nil
        let optional = LoomScrollIndicator.trackInsets(scroller: scroller, chrome: chrome, style: half)
        XCTAssertEqual(optional.top, 10)
        XCTAssertEqual(optional.bottom, 47)
    }

    func testTheSkinChoosesTheKnobWidthRadiusAndInset() {
        XCTAssertEqual(LoomScrollIndicator.width(expanded: false, style: nil), LoomScroller.width)
        XCTAssertEqual(LoomScrollIndicator.width(expanded: true, style: nil), LoomScroller.hoverWidth)
        XCTAssertEqual(LoomScrollIndicator.inset(style: nil), LoomScroller.inset)
        XCTAssertEqual(LoomScrollIndicator.width(expanded: false, style: style), 8)
        XCTAssertEqual(LoomScrollIndicator.width(expanded: true, style: style), 11)
        XCTAssertEqual(LoomScrollIndicator.inset(style: style), 4)
        XCTAssertEqual(LoomScrollIndicator.radius(width: 8, expanded: false, style: style), 2)
        XCTAssertEqual(LoomScrollIndicator.radius(width: 11, expanded: true, style: style), 5.5)
        XCTAssertEqual(LoomScrollIndicator.radius(width: 3, expanded: false, style: nil), 1.5)
        var withoutHover = style
        withoutHover.hoverWidth = nil
        XCTAssertEqual(LoomScrollIndicator.width(expanded: true, style: withoutHover), 8)
        withoutHover.width = 3
        XCTAssertEqual(LoomScrollIndicator.width(expanded: true, style: withoutHover), LoomScroller.hoverWidth)
        withoutHover.radius = 5
        XCTAssertEqual(LoomScrollIndicator.radius(width: 3, expanded: false, style: withoutHover), 1.5)
    }

    func testTheSkinControlsTheSharedFadeWithDefaultsWhenUnset() {
        XCTAssertEqual(LoomScrollIndicator.holdTime(style: style), 1.5)
        XCTAssertEqual(LoomScrollIndicator.fadeTime(style: style), 0.25)
        XCTAssertEqual(LoomScrollIndicator.strength(age: 1, style: style), 1)
        XCTAssertEqual(LoomScrollIndicator.strength(age: 1.625, style: style), 0.5)
        XCTAssertEqual(LoomScrollIndicator.strength(age: 1.75, style: style), 0)
        XCTAssertEqual(LoomScrollIndicator.strength(age: 1.15, style: nil), LoomScroller.strength(after: 1.15))
        var defaults = style
        defaults.hold = nil
        defaults.fade = nil
        XCTAssertEqual(LoomScrollIndicator.holdTime(style: defaults), LoomScroller.hold)
        XCTAssertEqual(LoomScrollIndicator.fadeTime(style: defaults), LoomScroller.fade)
        defaults.fade = 0
        XCTAssertEqual(LoomScrollIndicator.strength(age: 0.5, style: defaults), 1)
        XCTAssertEqual(LoomScrollIndicator.strength(age: LoomScroller.hold, style: defaults), 0)
    }
}
