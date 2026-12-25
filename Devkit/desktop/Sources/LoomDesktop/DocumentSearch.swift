#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
import LoomNavigation
import LoomRenderer
import LoomUI

final class DocumentSearch {
    static let height: CGFloat = 50
    static let field = "navigation.search"
    private static let editingKeys: Set<String> = ["delete", "forwardDelete", "left", "right", "home", "end", "tab", "escape"]
    private static let chrome = Result { try LoomCompiler.compile(source) }
    private static let source = #"""
    meta background = "clear"
    state query = ""
    state prompt = ""
    state cancel = ""

    on fieldKey(name, id, send, modifiers) { emit("key", name, modifiers) }

    ZStack(alignment: .bottomLeading) {
        Rect().fill(.background).fillWidth().fillHeight().pressOpacity(1).accessibility(role: "none").onTap {}
        HStack(spacing: 3, alignment: .center) {
            SearchField(prompt, text: $query).frame(height: 30).fillWidth().onChange { emit("query", newValue) }.id("navigation.search")
            ZStack(alignment: .center) {
                Path("M0 0L11 11M11 0L0 11").frame(width: 11, height: 11).border(.grayIcon, width: 1.6).lineCap("round")
            }.frame(width: 30, height: 30).cornerRadius(15).hoverColor(.highlight).onTap { emit("cancel") }.accessibility(cancel, role: "button").id("navigation.search.cancel")
        }.padding(leading: 10, trailing: 2).fillWidth().fillHeight()
        Divider()
    }.fillWidth().fillHeight().id("navigation.search.band")
    """#

    let view: LoomView
    private let band = LoomHostView(frame: .zero)
    private weak var page: DocumentPage?
    private(set) var isShown = false
    private var query = ""
    private var wasIdle = false
    private var content: Screen? { page?.screen }
    private var field: Screen? { view.screen }

    init?(_ page: DocumentPage) {
        let words = page.screen.environment.strings
        let state: [String: Value] = ["prompt": .string(words["SearchField.Search"] ?? "Search"), "cancel": .string(words["VoiceOver.Common.Close"] ?? "Close")]
        guard let view = try? LoomView.chrome(Self.chrome.get(), for: page.screen, state: state) else { return nil }
        (self.view, self.page) = (view, page)
        view.acceptsFocus = true
        view.screen?.hasKeyboard = { [weak page] in page?.screen.hasKeyboard() == true }
        view.screen?.returned = { [weak page] in _ = page?.takesReturn() }
        view.screen?.emitted = { [weak self] name, arguments in
            guard let self else { return false }
            switch name {
            case "query": find(arguments.first?.asString ?? "")
            case "cancel": self.page?.endSearch()
            default: if !takesKey(arguments) { field?.passEvent() }
            }
            return true
        }
        band.masksToBounds = true
        band.isHidden = true
        view.frame = CGRect(x: 0, y: -Self.height, width: 0, height: Self.height)
        band.addSubview(view)
        page.room.addSubview(band)
    }

    func place(in width: CGFloat) {
        band.frame = CGRect(x: 0, y: DocumentBar.height, width: width, height: Self.height)
        view.frame.size = band.frame.size
        followKeyboard()
    }

    func show(_ shown: Bool, animated: Bool) {
        guard shown != isShown else { return }
        isShown = shown
        wasIdle = false
        let moves = animated && content?.reducesMotion != true && !PressFades.areInstant
        if shown {
            query = ""
            field?.show(["query": .string("")])
            band.isHidden = false
            takeKeyboard()
        } else {
            field?.unfocus()
            find("")
        }
        let y = shown ? 0 : -Self.height, from = view.slid.map { view.frame.minY + $0.y } ?? view.frame.minY
        view.frame.origin.y = y
        guard moves else { return band.isHidden = !shown }
        view.slide(from: CGPoint(x: 0, y: from - y), OpenedDocument.glide) { [weak self] ended in
            if ended, self?.isShown == false { self?.band.isHidden = true }
        }
    }

    func takesEscape() -> Bool { isShown && takesKey([.string("escape"), .list([])]) }

    func clear() {
        query = ""
        content?.send("search", [.string("")])
    }

    private func find(_ text: String) {
        guard text != query else { return }
        query = text
        content?.send("search", [.string(text)])
    }

    private func takeKeyboard() {
        view.window?.makeFirstResponder(view)
        field?.wantFocus(Self.field, selectAll: false)
    }

    private func followKeyboard() {
        guard isShown, let content, let field else { return }
        let isIdle = content.hasKeyboard() && !field.holdsKeyboard && !content.holdsKeyboard && !field.showsMenu && !content.showsMenu && content.selectedText == nil && field.selectedText == nil
        defer { wasIdle = isIdle }
        if isIdle, !wasIdle { takeKeyboard() }
    }

    private func takesKey(_ arguments: [Value]) -> Bool {
        guard let content, let name = arguments.first?.asString, let modifiers = arguments.last else { return false }
        if !Self.editingKeys.contains(name) || content.document.functions.contains("ui.pass"), content.offers("key", [.string(name), modifiers, .bool(false)]) { return true }
        switch name {
        case "escape": return page?.endSearch() == true
        case "tab":
            field?.unfocus()
            if let page { page.document.window?.makeFirstResponder(page.document) }
            content.key(name, modifiers: modifiers.asList?.contains(.string("shift")) == true ? 1 : 0)
        default: return false
        }
        return true
    }
}
#endif
