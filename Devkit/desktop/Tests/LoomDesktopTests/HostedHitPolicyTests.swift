#if os(Linux) || os(Windows)
import LoomCompiler
import LoomCore
@testable import LoomDesktop
import LoomNavigation
@testable @_spi(LoomDesktop) import LoomUI
import XCTest

final class HostedHitPolicyTests: XCTestCase {
    private var stage: DesktopStage!
    private var window: LoomViewWindow!
    private var hosted: [String: LoomView] = [:]
    private var heard: [String] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        DesktopStage.install()
        window = LoomViewWindow(size: CGSize(width: 400, height: 300))
        stage = try DesktopStage(window, title: "Loom")
        stage.show()
    }

    override func tearDown() {
        (Desktop.layers, Desktop.screen, Desktop.back, Desktop.stage) = ([], nil, nil, nil)
        LoomView.makeSurface = nil
        (stage, window, hosted, heard) = (nil, nil, [:], [])
        super.tearDown()
    }

    private func slot(_ name: String, _ source: String, _ policy: LoomNativeHitPolicy) throws -> LoomViewSlot {
        let view = LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: .zero, trust: .app)
        view.onEmit = { [weak self] event, _ in self?.heard.append("\(name) \(event)") }
        hosted[name] = view
        let slot = LoomViewSlot(view)
        slot.hitPolicy = policy
        return slot
    }

    private static let photo = "Text(\"photo\").fillWidth().fillHeight().onTap { emit(\"tap\") }.onMenu { emit(\"menu\") }.onHover { emit(\"hover\") }"

    private func show(_ policy: LoomNativeHitPolicy, photo: String = photo, inner: LoomNativeHitPolicy = .view) throws {
        let photo = try slot("photo", photo, policy), nested = try slot("inner", Self.photo, inner)
        hosted["photo"]?.media = { _, _ in nested }
        _ = try showPage(photo)
    }

    private func showPage(_ slot: LoomViewSlot) throws -> LoomView {
        let page = LoomView(document: try LoomCompiler.compile("ScrollView { VStack(spacing: 0) { ZStack { Media(\"photo\").fillWidth().fillHeight() }.fillWidth().frame(height: 300).onTap { emit(\"tap\") }.onMenu { emit(\"menu\") }.onHover { emit(\"hover\") }; Rect().frame(height: 900) } }.fillWidth().fillHeight().id(\"page\")"), context: LoomUIContext(theme: .light, localize: { $0 }), frame: window.root.bounds, trust: .app)
        page.onEmit = { [weak self] event, _ in self?.heard.append("page \(event)") }
        page.media = { _, _ in slot }
        hosted["page"] = page
        window.root.addSubview(page)
        page.updateNow()
        draw(3)
        heard = []
        return page
    }

    private func draw(_ frames: Int = 1) {
        for _ in 0..<frames {
            _ = RunLoop.main.run(mode: .default, before: .distantPast)
            Desktop.ahead += 0.5
            frame(400, 300, 1, LoomHostClock.now)
        }
    }

    private func use(x: Float = 100, y: Float = 100) -> [String] {
        heard = []
        mouse(0, x, y, 0, 1, 0)
        draw()
        for button: UInt32 in [0, 1] {
            mouse(1, x, y, button, 1, 0)
            mouse(2, x, y, button, 1, 0)
            draw()
        }
        mouse(3, 0, 0, 0, 0, 0)
        draw()
        return Array(Set(heard)).sorted()
    }

    private let page = ["page hover", "page menu", "page tap"], photo = ["page hover", "photo hover", "photo menu", "photo tap"], inner = ["inner hover", "inner menu", "inner tap", "page hover"]

    func testAViewThatTakesNoHitsLeavesThePointerToTheDocument() throws {
        try show(.none)
        XCTAssertEqual(use(), page)
        scroll(100, 100, 0, -20, false)
        XCTAssertEqual(try XCTUnwrap(hosted["page"]?.element(id: "page")).scrollOffset.y, 20)
    }

    func testAViewKeepsThePointerByDefault() throws {
        try show(.view)
        XCTAssertEqual(use(), photo)
    }

    func testRegionsLeaveTheRestToTheDocument() throws {
        try show(.view)
        hosted["photo"]?.hitTestRegions = [CGRect(x: 0, y: 0, width: 200, height: 300)]
        XCTAssertEqual(use(), photo)
        XCTAssertEqual(use(x: 300), page)
        hosted["photo"]?.claimsUnhandledHit = { $0.y < 150 }
        XCTAssertEqual(use(x: 300), photo)
        XCTAssertEqual(use(x: 300, y: 200), page)
    }

    func testAViewIsAskedForEveryPoint() throws {
        try show(.view)
        hosted["photo"]?.allowsHitTest = { $0.x < 200 }
        XCTAssertEqual(use(), photo)
        XCTAssertEqual(use(x: 300), page)
    }

    func testAPolicyHoldsForTheViewsInside() throws {
        let around = "ZStack { Media(\"inner\").fillWidth().fillHeight() }.fillWidth().fillHeight()"
        try show(.view, photo: around)
        XCTAssertEqual(use(), inner)
        hosted["photo"]?.allowsHitTest = { $0.x < 200 }
        XCTAssertEqual(use(x: 300), page)
        hosted["page"]?.removeFromSuperview()
        try show(.none, photo: around)
        XCTAssertEqual(use(), page)
        hosted["page"]?.removeFromSuperview()
        try show(.subviews, photo: around)
        XCTAssertEqual(use(), inner)
        hosted["page"]?.removeFromSuperview()
        try show(.subviews, photo: around, inner: .none)
        XCTAssertEqual(use(), page)
    }

    func testAHolderKeepsThePointerFromTheViewsInside() throws {
        try show(.view, photo: "ZStack { Media(\"inner\").fillWidth().fillHeight() }.fillWidth().fillHeight()")
        let holder = try XCTUnwrap(hosted["photo"])
        holder.claimsHitBeforeSubviews = { $0.x < 200 }
        XCTAssertEqual(use(), ["page hover", "page menu"])
        XCTAssertEqual(use(x: 300), inner)
        (holder.claimsHitBeforeSubviews, holder.hostHitTest) = (nil, { $0.x < 200 ? nil : $1() })
        XCTAssertEqual(use(), page)
        XCTAssertEqual(use(x: 300), inner)
        (holder.hostHitTest, holder.passesThroughNonInteractive) = (nil, true)
        XCTAssertEqual(use(), page)
        (holder.passesThroughNonInteractive, holder.userInteractionEnabled) = (false, false)
        XCTAssertEqual(use(), page)
        holder.userInteractionEnabled = true
        XCTAssertEqual(use(), inner)
    }

    func testAViewThatRedirectsItsHitStillFollowsItsSlot() throws {
        let other = LoomHostView()
        for policy in [LoomNativeHitPolicy.view, .subviews, .none] {
            try show(policy)
            hosted["photo"]?.hostHitTest = { _, _ in other }
            XCTAssertEqual(use(), policy == .view ? photo : page)
            hosted["page"]?.removeFromSuperview()
        }
    }

    func testAnOpenMenuKeepsThePointerOfAViewThatTakesNoHits() throws {
        try show(.view, photo: "state draft = \"\"\nTextField(text: $draft).frame(width: 200, height: 40)")
        let screen = try XCTUnwrap(hosted["photo"]?.surface as? Screen)
        for kind: UInt32 in 0...2 { mouse(kind, 200, 150, 1, 1, 0) }
        XCTAssertNotNil(screen.openMenu)
        hosted["photo"]?.allowsHitTest = { _ in false }
        for kind: UInt32 in 0...2 { mouse(kind, 395, 5, 0, 1, 0) }
        XCTAssertNil(screen.openMenu)
        XCTAssertEqual(heard, ["page hover"])
        XCTAssertEqual(use(), page)
    }

    func testRaisedAndLiftedPartsFollowThePolicyOfTheirView() throws {
        let raised = "ZStack(alignment: .topLeading) { Media(\"inner\").fillWidth().fillHeight(); ZStack { \(Self.photo) }.frame(width: 100, height: 100).background(\"#ff0000\").aboveNatives() }.fillWidth().fillHeight()"
        let lifted = "ZStack(alignment: .topLeading) { ZStack { Rect() }.frame(width: 10, height: 10).belowNatives(); Media(\"inner\").fillWidth().fillHeight(); ZStack { \(Self.photo) }.frame(width: 100, height: 100).background(\"#ff0000\") }.fillWidth().fillHeight()"
        for (source, isLifted) in [(raised, false), (lifted, true)] {
            for policy in isLifted ? [LoomNativeHitPolicy.view, .none] : [.view, .subviews, .none] {
                try show(policy, photo: source)
                if isLifted { hosted["inner"]?.layer?.zPosition = -1 }
                draw(3)
                XCTAssertEqual(stage.screen.lifted.isEmpty, !isLifted)
                XCTAssertEqual(use(x: 50, y: 50), policy == .view ? photo : page)
                XCTAssertEqual(use(x: 300), policy == .none ? page : inner)
                hosted["photo"]?.hitTestRegions = [CGRect(x: 200, y: 0, width: 200, height: 300)]
                XCTAssertEqual(use(x: 50, y: 50), page)
                hosted["page"]?.removeFromSuperview()
            }
        }
    }

    func testAPresentedElementStaysWithItsOwnerUnderAnyPolicyOfItsHost() throws {
        for policy in [LoomNativeHitPolicy.view, .subviews, .none] {
            let owner = LoomView(document: try LoomCompiler.compile("ZStack(alignment: .topLeading) { ZStack { \(Self.photo) }.frame(width: 200, height: 200).background(\"#ff0000\").aboveNatives() }.frame(width: 200, height: 200).id(\"part\")"), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 0, y: 0, width: 200, height: 200), trust: .app)
            owner.onEmit = { [weak self] event, _ in self?.heard.append("photo \(event)") }
            window.root.addSubview(owner)
            owner.updateNow()
            let cover = try XCTUnwrap(slot("cover", Self.photo, .view).view as? LoomView)
            cover.frame = window.root.bounds
            window.root.addSubview(cover)
            let host = LoomPresentationHost(frame: .zero), slot = LoomViewSlot(host)
            slot.hitPolicy = policy
            let view = try showPage(slot)
            owner.setPresentationHosts([(try XCTUnwrap(owner.element(id: "part")), host)])
            draw(3)
            XCTAssertEqual(use(), photo.filter { $0 != "page hover" })
            view.hitTestRegions = [CGRect(x: 0, y: 0, width: 50, height: 300)]
            XCTAssertEqual(use(), ["cover hover", "cover menu", "cover tap"])
            for each in [view, cover, owner] { each.removeFromSuperview() }
            draw()
        }
    }

    func testAViewInsideAPresentedElementFollowsItsPolicy() throws {
        for policy in [LoomNativeHitPolicy.view, .none] {
            let slot = try slot("inner", Self.photo, policy), owner = try XCTUnwrap(self.slot("owner", "ZStack { Media(\"inner\").frame(width: 200, height: 200) }.frame(width: 200, height: 200).id(\"part\")", .view).view as? LoomView)
            owner.media = { _, _ in slot }
            owner.frame = CGRect(x: 0, y: 0, width: 200, height: 200)
            window.root.addSubview(owner)
            owner.updateNow()
            let cover = try XCTUnwrap(self.slot("cover", Self.photo, .view).view as? LoomView), host = LoomPresentationHost(frame: owner.frame)
            cover.frame = window.root.bounds
            window.root.addSubview(cover)
            window.root.addSubview(host)
            owner.setPresentationHosts([(try XCTUnwrap(owner.element(id: "part")), host)])
            draw(3)
            XCTAssertEqual(use(), policy == .view ? inner.filter { $0 != "page hover" } : ["cover hover", "cover menu", "cover tap"])
            for each in [host, cover, owner] { each.removeFromSuperview() }
            draw()
        }
    }

    func testAPressStaysWithTheViewThatTookIt() throws {
        try show(.view)
        hosted["photo"]?.hitTestRegions = [CGRect(x: 0, y: 0, width: 200, height: 300)]
        mouse(0, 199, 100, 0, 1, 0)
        mouse(1, 199, 100, 0, 1, 0)
        mouse(0, 201, 100, 1, 0, 0)
        mouse(2, 201, 100, 0, 1, 0)
        draw()
        XCTAssertFalse(heard.contains("page tap"))
        XCTAssertTrue(heard.contains("photo tap"))
    }
}
#endif
