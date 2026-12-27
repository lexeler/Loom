import LoomCore
@testable import LoomUI
import XCTest

final class MenuEventPolicyTests: XCTestCase {
    private final class Owner {}

    func testWindowDismissalRestorationPriority() {
        let eligible = LoomMenuWindowDismissalPolicy.Candidate(isSelf: false, isVisible: true, canBecomeMain: true)
        let isSelf = LoomMenuWindowDismissalPolicy.Candidate(isSelf: true, isVisible: true, canBecomeMain: true)
        let hidden = LoomMenuWindowDismissalPolicy.Candidate(isSelf: false, isVisible: false, canBecomeMain: true)
        let panel = LoomMenuWindowDismissalPolicy.Candidate(isSelf: false, isVisible: true, canBecomeMain: false)

        XCTAssertEqual(
            LoomMenuWindowDismissalPolicy.restoration(
                tookMain: false, appActive: true, currentMainIsSelf: true, currentMainVisible: true,
                previousMain: eligible, keyWindow: eligible
            ),
            .none
        )
        XCTAssertEqual(
            LoomMenuWindowDismissalPolicy.restoration(
                tookMain: true, appActive: false, currentMainIsSelf: true, currentMainVisible: true,
                previousMain: eligible, keyWindow: eligible
            ),
            .none
        )
        XCTAssertEqual(
            LoomMenuWindowDismissalPolicy.restoration(
                tookMain: true, appActive: true, currentMainIsSelf: false, currentMainVisible: true,
                previousMain: eligible, keyWindow: eligible
            ),
            .none
        )
        XCTAssertEqual(
            LoomMenuWindowDismissalPolicy.restoration(
                tookMain: true, appActive: true, currentMainIsSelf: true, currentMainVisible: true,
                previousMain: eligible, keyWindow: eligible
            ),
            .previousMain
        )
        XCTAssertEqual(
            LoomMenuWindowDismissalPolicy.restoration(
                tookMain: true, appActive: true, currentMainIsSelf: false, currentMainVisible: false,
                previousMain: hidden, keyWindow: eligible
            ),
            .keyWindow
        )
        XCTAssertEqual(
            LoomMenuWindowDismissalPolicy.restoration(
                tookMain: true, appActive: true, currentMainIsSelf: true, currentMainVisible: true,
                previousMain: isSelf, keyWindow: eligible
            ),
            .keyWindow
        )
        XCTAssertEqual(
            LoomMenuWindowDismissalPolicy.restoration(
                tookMain: true, appActive: true, currentMainIsSelf: true, currentMainVisible: true,
                previousMain: panel, keyWindow: panel
            ),
            .none
        )
        XCTAssertEqual(
            LoomMenuWindowDismissalPolicy.restoration(
                tookMain: true, appActive: true, currentMainIsSelf: false, currentMainVisible: false,
                previousMain: nil, keyWindow: isSelf
            ),
            .none
        )
    }

    func testKeepOpenTokenSelectsLastMatchConsumesOnceAndUsesWeakReference() {
        let first = Owner()
        let second = Owner()
        let third = Owner()
        var token = LoomMenuKeepOpenToken<Owner>()

        token.arm(from: [first, second, third]) { $0 !== third }
        XCTAssertFalse(token.consume(for: first))
        token.arm(from: [third]) { _ in false }
        XCTAssertTrue(token.consume(for: second))
        XCTAssertFalse(token.consume(for: second))

        weak var weakOwner: Owner?
        do {
            let ephemeral = Owner()
            weakOwner = ephemeral
            token.arm(from: [ephemeral]) { _ in true }
        }
        XCTAssertNil(weakOwner)
        XCTAssertFalse(token.consume(for: first))
    }

    func testHandsOffTopPanelInputMatrix() {
        XCTAssertFalse(LoomMenuEventPolicy.handsOffTopPanelInput(
            blocksParentInput: false, hasExpandedTopPanel: true, inExpandedTopPanel: true, fromParent: true, event: .leftMouseDown
        ))
        XCTAssertFalse(LoomMenuEventPolicy.handsOffTopPanelInput(
            blocksParentInput: true, hasExpandedTopPanel: false, inExpandedTopPanel: true, fromParent: true, event: .leftMouseDown
        ))
        for event: LoomMenuEventPolicy.EventKind in [.leftMouseDown, .mouseMoved, .scrollWheel, .keyDown(0), .otherMouseDown, .other] {
            XCTAssertTrue(LoomMenuEventPolicy.handsOffTopPanelInput(
                blocksParentInput: true, hasExpandedTopPanel: true, inExpandedTopPanel: true, fromParent: false, event: event
            ))
        }
        XCTAssertFalse(LoomMenuEventPolicy.handsOffTopPanelInput(
            blocksParentInput: true, hasExpandedTopPanel: true, inExpandedTopPanel: false, fromParent: false, event: .leftMouseDown
        ))
        for event: LoomMenuEventPolicy.EventKind in [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .keyDown(53)] {
            XCTAssertTrue(LoomMenuEventPolicy.handsOffTopPanelInput(
                blocksParentInput: true, hasExpandedTopPanel: true, inExpandedTopPanel: false, fromParent: true, event: event
            ))
        }
        for event: LoomMenuEventPolicy.EventKind in [.keyDown(36), .otherMouseDown, .mouseMoved, .mouseEntered, .mouseExited, .scrollWheel, .other] {
            XCTAssertFalse(LoomMenuEventPolicy.handsOffTopPanelInput(
                blocksParentInput: true, hasExpandedTopPanel: true, inExpandedTopPanel: false, fromParent: true, event: event
            ))
        }
    }

    func testRouteClickAndHoverMouseDownAndKeyDown() {
        var interacted = false
        let sidePanel = LoomMenuEventPolicy.Context(appearMode: .click, consumeOutsideClick: true, isSidePanel: true)
        XCTAssertEqual(LoomMenuEventPolicy.route(.leftMouseDown, context: sidePanel, interacted: &interacted), .passThrough)
        XCTAssertFalse(interacted)

        let expandedParent = LoomMenuEventPolicy.Context(
            appearMode: .click, blocksParentInput: true, isParentEvent: true, hasExpandedTopPanel: true
        )
        XCTAssertEqual(LoomMenuEventPolicy.route(.keyDown(53), context: expandedParent, interacted: &interacted), .passThrough)
        XCTAssertEqual(LoomMenuEventPolicy.route(.keyDown(36), context: expandedParent, interacted: &interacted), .handleKeyDown(swallowIfUnhandled: true))

        let windowRouted = LoomMenuEventPolicy.Context(appearMode: .click, usesWindowKeyboardRouting: true, isParentEvent: true)
        XCTAssertEqual(LoomMenuEventPolicy.route(.keyDown(53), context: windowRouted, interacted: &interacted), .passThrough)

        let menuKey = LoomMenuEventPolicy.Context(appearMode: .click, usesWindowKeyboardRouting: true, inMenu: true)
        XCTAssertEqual(LoomMenuEventPolicy.route(.keyDown(53), context: menuKey, interacted: &interacted), .handleKeyDown(swallowIfUnhandled: false))

        let inMenuConsume = LoomMenuEventPolicy.Context(appearMode: .click, consumeOutsideClick: true, inMenu: true)
        XCTAssertEqual(LoomMenuEventPolicy.route(.leftMouseDown, context: inMenuConsume, interacted: &interacted), .passThrough)
        XCTAssertFalse(interacted)

        let outsideConsume = LoomMenuEventPolicy.Context(appearMode: .click, consumeOutsideClick: true, isParentEvent: true)
        XCTAssertEqual(LoomMenuEventPolicy.route(.leftMouseDown, context: outsideConsume, interacted: &interacted), .consumeOutsideDrag)
        XCTAssertFalse(interacted)

        let clickParent = LoomMenuEventPolicy.Context(appearMode: .click, isParentEvent: true)
        XCTAssertEqual(LoomMenuEventPolicy.route(.rightMouseDown, context: clickParent, interacted: &interacted), .closeUnanimated(swallow: false))
        XCTAssertFalse(interacted)
        XCTAssertEqual(LoomMenuEventPolicy.route(.otherMouseDown, context: clickParent, interacted: &interacted), .closeUnanimated(swallow: false))
        XCTAssertFalse(interacted)

        let blockedParent = LoomMenuEventPolicy.Context(appearMode: .click, blocksParentInput: true, isParentEvent: true)
        XCTAssertEqual(LoomMenuEventPolicy.route(.otherMouseDown, context: blockedParent, interacted: &interacted), .closeUnanimated(swallow: true))
        XCTAssertFalse(interacted)
        XCTAssertEqual(LoomMenuEventPolicy.route(.rightMouseDown, context: blockedParent, interacted: &interacted), .swallow)
        XCTAssertTrue(interacted)

        interacted = false
        XCTAssertEqual(LoomMenuEventPolicy.route(.leftMouseDown, context: clickParent, interacted: &interacted), .passThrough)
        XCTAssertTrue(interacted)

        interacted = false
        let hoverBlocked = LoomMenuEventPolicy.Context(appearMode: .hover, blocksParentInput: true, isParentEvent: true)
        XCTAssertEqual(LoomMenuEventPolicy.route(.leftMouseDown, context: hoverBlocked, interacted: &interacted), .closeAll(swallow: true))
        XCTAssertFalse(interacted)
    }

    func testRouteMouseUpTopPanelKeepOpenHoverAndMonitor() {
        let owner = Owner()
        var token = LoomMenuKeepOpenToken<Owner>()
        token.arm(from: [owner]) { _ in true }
        var interacted = false

        let topPanel = LoomMenuEventPolicy.Context(appearMode: .click, inMenu: true, isTopPanel: true)
        XCTAssertEqual(
            LoomMenuEventPolicy.route(.leftMouseUp, context: topPanel, interacted: &interacted) { token.consume(for: owner) },
            .passThrough
        )
        XCTAssertEqual(
            LoomMenuEventPolicy.route(.leftMouseUp, context: topPanel, interacted: &interacted) { token.consume(for: owner) },
            .closeAllAsync
        )
        XCTAssertFalse(interacted)

        token.arm(from: [owner]) { _ in true }
        let clickOutside = LoomMenuEventPolicy.Context(appearMode: .click, isParentEvent: true)
        XCTAssertEqual(
            LoomMenuEventPolicy.route(.rightMouseUp, context: clickOutside, interacted: &interacted) { token.consume(for: owner) },
            .passThrough
        )
        XCTAssertTrue(interacted)
        XCTAssertTrue(token.consume(for: owner))

        token.arm(from: [owner]) { _ in true }
        XCTAssertEqual(
            LoomMenuEventPolicy.route(.leftMouseUp, context: clickOutside, interacted: &interacted) { token.consume(for: owner) },
            .closeAll(swallow: false)
        )
        XCTAssertFalse(token.consume(for: owner))

        let hoverParent = LoomMenuEventPolicy.Context(appearMode: .hover, blocksParentInput: true, isParentEvent: true)
        XCTAssertEqual(LoomMenuEventPolicy.route(.leftMouseUp, context: hoverParent, interacted: &interacted), .swallow)
        XCTAssertEqual(LoomMenuEventPolicy.route(.mouseMoved, context: hoverParent, interacted: &interacted), .checkHover(swallow: true))
        XCTAssertEqual(LoomMenuEventPolicy.route(.mouseMoved, context: LoomMenuEventPolicy.Context(appearMode: .hover, inMenu: true), interacted: &interacted), .passThrough)
        XCTAssertEqual(LoomMenuEventPolicy.route(.mouseMoved, context: clickOutside, interacted: &interacted), .passThrough)
        XCTAssertEqual(LoomMenuEventPolicy.route(.scrollWheel, context: hoverParent, interacted: &interacted), .swallow)
        XCTAssertEqual(LoomMenuEventPolicy.route(.mouseEntered, context: hoverParent, interacted: &interacted), .swallow)
        XCTAssertEqual(LoomMenuEventPolicy.route(.mouseExited, context: clickOutside, interacted: &interacted), .passThrough)
        XCTAssertEqual(LoomMenuEventPolicy.route(.scrollWheel, context: clickOutside, interacted: &interacted), .swallow)
        XCTAssertEqual(LoomMenuEventPolicy.route(.other, context: hoverParent, interacted: &interacted), .passThrough)

        XCTAssertEqual(LoomMenuEventPolicy.outsideClickMonitor(sameButton: false, isDrag: true, isUp: false), .init(swallows: false, removesMonitor: false))
        XCTAssertEqual(LoomMenuEventPolicy.outsideClickMonitor(sameButton: true, isDrag: true, isUp: false), .init(swallows: true, removesMonitor: false))
        XCTAssertEqual(LoomMenuEventPolicy.outsideClickMonitor(sameButton: true, isDrag: false, isUp: true), .init(swallows: true, removesMonitor: true))
        XCTAssertEqual(LoomMenuEventPolicy.outsideClickMonitor(sameButton: true, isDrag: false, isUp: false), .init(swallows: false, removesMonitor: true))
    }
}
