#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
import LoomNavigation
@testable import LoomUI
import XCTest

final class NativeControlFactoryTests: XCTestCase {
    private final class Input: LoomSecretInput, LoomHostProvider, LoomFocusProvider {
        let field = LoomHostView(frame: .zero)
        var nativeHost: LoomHost { field }
        var focusTarget: LoomFocusTarget? { field }
        var onSubmit: ((String) -> Void)?
        let changed: (Value) -> Void
        let element: String
        var texts: [String] = []
        var themes: [Bool] = []
        var shakes: [Bool] = []
        var secretText = ""

        init(_ element: Element, _ changed: @escaping (Value) -> Void) { (self.element, self.changed) = (element.style.id, changed) }

        func update(_ element: Element, theme: LoomTheme, animated: Bool) {
            texts.append(element.style.text)
            themes.append(theme.isDark)
        }

        func shake() { shakes.append(false) }
        func shake(silent: Bool) { shakes.append(silent) }
        func setSecretText(_ text: String) { secretText = text }
        func submitSecretText() { onSubmit?(secretText) }
    }

    private let window = LoomViewWindow(size: CGSize(width: 300, height: 200))
    private var made: [Input] = []

    private func context(_ theme: LoomTheme = .light, _ kinds: Set<NodeKind> = [.textField]) -> LoomUIContext {
        LoomUIContext(theme: theme, localize: { $0 }, nativeControls: kinds, makeNativeControl: { [unowned self] element, changed in
            guard element.kind != .searchField else { return nil }
            let input = Input(element, changed)
            made.append(input)
            return input
        }, measureNativeControl: { element, _ in element.kind == .textField ? CGSize(width: 120, height: 33) : nil })
    }

    private func show(_ source: String, _ context: LoomUIContext, media: LoomNativeControlFactory? = nil) throws -> LoomView {
        let view = LoomView(document: try LoomCompiler.compile(source), context: context, frame: window.root.bounds, media: media, trust: .app)
        window.root.addSubview(view)
        view.updateNow()
        return view
    }

    private func value(_ view: LoomView, _ name: String) -> Value? { view.runtime.value(of: name) }

    private let form = """
    state name = "Ann"
    state sent = ""
    state focused = ""
    VStack(alignment: .leading, spacing: 0) {
        Rect().frame(width: 10, height: 20).id("above")
        TextField("Name", text: $name).padding(h: 10).onTap { sent = "sent " + name }.id("name")
        Toggle(value: false).id("toggle")
        SearchField("Find", text: $name).id("find")
    }
    """

    func testTheFactoryMakesTheControlsOfTheChosenKindsAndTheyFollowTheDocument() throws {
        let view = try show(form, context())
        let input = try XCTUnwrap(made.first), element = try XCTUnwrap(view.element(id: "name"))
        XCTAssertEqual(made.map(\.element), ["name"])
        XCTAssertTrue(input.field.superview === view)
        XCTAssertTrue(view.nativeView(for: element) === input.field)
        XCTAssertEqual(input.field.frame, view.rect(of: element))
        let above = view.rect(of: try XCTUnwrap(view.element(id: "above")))
        XCTAssertEqual([input.field.frame.minX, input.field.frame.minY - above.maxY, input.field.frame.height], [0, 0, 33])
        XCTAssertEqual(input.texts.last, "Ann")
        view.runtime.set("name", .string("Bob"))
        view.updateNow()
        XCTAssertEqual(input.texts.last, "Bob")
        XCTAssertEqual(made.count, 1)
    }

    func testAHostedViewStandsInsideThePaddingWhereTheMacTakesItOff() throws {
        let slot = LoomHostView(frame: .zero)
        let view = try show("""
        state name = ""
        state tab = 0
        state on = false
        VStack(spacing: 0) {
            Media("video").padding(h: 20).frame(width: 200, height: 40).id("video")
            Segments(titles: ["A", "B"], binding: $tab).padding(h: 20).frame(width: 200, height: 40).id("tabs")
            Toggle(value: on).padding(h: 20).frame(width: 200, height: 40).id("toggle")
            TextField("Name", text: $name).padding(h: 20).frame(width: 200, height: 40).id("name")
        }
        """, context(.light, [.segments, .toggle, .textField]), media: { _, _ in LoomViewSlot(slot) })
        let controls = Dictionary(uniqueKeysWithValues: made.map { ($0.element, $0.field) }).merging(["video": slot]) { $1 }
        for (id, inset) in [("video", 20.0), ("tabs", 20), ("toggle", 20), ("name", 0)] {
            let element = try XCTUnwrap(view.element(id: id)), field = try XCTUnwrap(controls[id]), whole = view.absoluteFrame(element)
            XCTAssertEqual(whole.width, 200, id)
            XCTAssertEqual(field.frame, whole.insetBy(dx: inset, dy: 0), id)
            XCTAssertEqual(view.rect(of: element), field.frame, id)
        }
    }

    func testAViewAboveNativesTakesThePressFromAHostedControl() throws {
        for (cover, wins) in [("", false), (".aboveNatives()", true)] {
            made = []
            let view = try show("""
            state name = ""
            state taps = 0
            ZStack {
                TextField("Name", text: $name).frame(width: 300, height: 200).id("name")
                Button("Send") { taps = taps + 1 }.frame(width: 100, height: 40)\(cover)
            }
            """, context())
            let field = try XCTUnwrap(made.first).field, middle = CGPoint(x: 150, y: 100)
            XCTAssertTrue(view.hitTest(middle) === (wins ? view : field), cover)
            XCTAssertTrue(view.hitTest(CGPoint(x: 5, y: 5)) === field, cover)
        }
    }

    func testTypingWritesTheBindingAndSubmittingRunsTheAction() throws {
        let view = try show(form, context())
        let input = try XCTUnwrap(made.first)
        input.changed(.string("Eve"))
        XCTAssertEqual(value(view, "name"), .string("Eve"))
        input.changed(.record(["text": .string("Kim"), "caret": .int(3)]))
        XCTAssertEqual(value(view, "name"), .string("Kim"))
        input.onSubmit?("Kim")
        XCTAssertEqual(value(view, "sent"), .string("sent Kim"))
    }

    func testACodeWritesItsDigitsAndARemovedTokenRunsItsAction() throws {
        let view = try show("""
        state code = ""
        state query = "Al"
        state gone = 0
        VStack {
            CodeField(count: 4, code: $code).id("code")
            TokenField("Find", text: $query, tokens: [["id": 7, "title": "Ann"]]).onRemove { gone = id }.id("tokens")
        }
        """, context(.light, [.codeField]))
        let controls = Dictionary(uniqueKeysWithValues: made.map { ($0.element, $0) })
        try XCTUnwrap(controls["code"]).changed(.record(["code": .string("12"), "kind": .string("type")]))
        XCTAssertEqual(value(view, "code"), .string("12"))
        let tokens = try XCTUnwrap(controls["tokens"])
        tokens.changed(.record(["removed": .int(7)]))
        XCTAssertEqual(value(view, "gone"), .int(7))
        XCTAssertEqual(value(view, "query"), .string("Al"))
        tokens.changed(.string("Bo"))
        XCTAssertEqual(value(view, "query"), .string("Bo"))
    }

    func testAPressOfAControlRunsItsOwnTapOrTheOneOfItsParent() throws {
        let view = try show("""
        state log = []
        VStack {
            Toggle(value: false).onTap { log = log + ["toggle"] }.id("own")
            HStack { Toggle(value: false).id("inner") }.onTap { log = log + ["row"] }
        }
        """, context(.light, [.toggle]))
        let controls = Dictionary(uniqueKeysWithValues: made.map { ($0.element, $0) })
        try XCTUnwrap(controls["own"]).changed(.bool(true))
        try XCTUnwrap(controls["inner"]).changed(.bool(true))
        XCTAssertEqual(value(view, "log"), .list([.string("toggle"), .string("row")]))
    }

    func testCompactSegmentsOfTheThemeAreNotMeasuredByTheHost() throws {
        var theme = LoomTheme.light
        let source = "Segments(titles: [\"A\", \"B\"], selected: 0, compact: true)", view = try show(source, context()), segments = try XCTUnwrap(view.elements(where: { $0.kind == .segments }, limit: 1).first)
        XCTAssertTrue(LoomNativeControlChange.isMeasuredByHost(segments, theme: theme))
        theme.compactSegmentStyle = LoomCompactSegmentStyle(height: 28, fontSize: 12, minimumSlotWidth: 50, titleInset: 5, selectionInset: 2, springDuration: 0.2,
                                                            track: .token("card"), selection: .token("accent"), inactiveText: .token("text"))
        XCTAssertFalse(LoomNativeControlChange.isMeasuredByHost(segments, theme: theme))
    }

    func testMediaIsNeverAskedOfTheControlFactory() throws {
        let slot = LoomHostView(frame: .zero)
        let view = try show("""
        state name = ""
        VStack { Media("video").frame(width: 40, height: 30); TextField("Name", text: $name).id("name") }
        """, context(.light, [.textField, .media]), media: { _, _ in LoomViewSlot(slot) })
        XCTAssertEqual(made.map(\.element), ["name"])
        XCTAssertTrue(slot.superview === view)
    }

    func testAContextWithoutTheFactoryTakesTheControlsAway() throws {
        let view = try show(form, context()), field = try XCTUnwrap(made.first).field
        var flat = context()
        flat.makeNativeControl = nil
        view.update(context: flat)
        XCTAssertNil(field.superview)
        XCTAssertNil(view.element(id: "name").flatMap(view.nativeView))
        XCTAssertEqual(view.element(id: "name")?.frame.height, 28)
        view.update(context: context())
        XCTAssertEqual(made.count, 2)
        XCTAssertTrue(made[1].field.superview === view)
        XCTAssertEqual(view.element(id: "name")?.frame.height, 33)
    }

    func testANewContextMakesTheControlsAnewAndKeepsTheFocus() throws {
        let slot = LoomHostView(frame: .zero)
        var slots = 0
        let view = try show(form.replacingOccurrences(of: "Rect()", with: "Media(\"video\")"), context(), media: { _, _ in
            slots += 1
            return LoomViewSlot(slot)
        })
        XCTAssertTrue(view.focusField(id: "name"))
        XCTAssertTrue(window.focusTarget === made[0].field)
        view.update(context: context(.dark))
        XCTAssertEqual(made.count, 2)
        XCTAssertNil(made[0].field.superview)
        XCTAssertEqual(made[1].themes.last, true)
        XCTAssertTrue(window.focusTarget === made[1].field)
        XCTAssertEqual(slots, 1)
        XCTAssertTrue(slot.superview === view)
    }

    func testTheDocumentNamesTheControlThatHasTheFocus() throws {
        let view = try show("""
        state name = ""
        state city = ""
        VStack { Text(focusedField); TextField("Name", text: $name).id("name"); TextField("City", text: $city).id("city") }
        """, context())
        XCTAssertTrue(view.firstTextInputResponder() === made[0].field)
        XCTAssertTrue(view.textInputResponder(id: "city") === made[1].field)
        window.makeFirstResponder(made[1].field)
        XCTAssertEqual(view.focusedFieldId, "city")
        XCTAssertEqual(value(view, "$focusedField"), .string("city"))
        window.makeFirstResponder(nil)
        XCTAssertEqual(value(view, "$focusedField"), .string(""))
    }

    func testAShakeReachesTheControl() throws {
        let view = try show(form, context())
        view.shake(id: "name")
        view.shake(id: "name", silent: true)
        XCTAssertEqual(made[0].shakes, [false, true])
    }

    func testASecretStaysOutOfTheDocument() throws {
        let view = try show("""
        state log = []
        TextField("Password").secretField("password").onChange { log = log + [newValue] }.onTap { log = log + ["sent"] }.id("password")
        """, context())
        let input = try XCTUnwrap(made.first), secret = view.secretField("password")
        var sent: [String] = []
        secret.onSubmit = { sent.append($0) }
        input.secretText = "hunter2"
        input.changed(.string("hunter2"))
        XCTAssertEqual(secret.text, "hunter2")
        XCTAssertTrue(secret.focus())
        XCTAssertTrue(window.focusTarget === input.field)
        secret.submit()
        XCTAssertEqual(sent, ["hunter2"])
        XCTAssertEqual(value(view, "log"), .list([LoomSecretEdit.report("hunter2"), .string("sent")]))
    }

    func testTheDocumentTakesPressesOnlyWhereNoControlStands() throws {
        var kept = context(.light, [.segments])
        kept.makeNativeControl = nil
        let source = "state tab = 0\nSegments(titles: [\"A\", \"B\"], binding: $tab).id(\"tabs\")"
        let own = try show(source, kept), hosted = try show(source, context(.light, [.segments]))
        XCTAssertTrue(own.isInteractive(try XCTUnwrap(own.element(id: "tabs"))))
        XCTAssertFalse(hosted.isInteractive(try XCTUnwrap(hosted.element(id: "tabs"))))
    }
}
#endif
