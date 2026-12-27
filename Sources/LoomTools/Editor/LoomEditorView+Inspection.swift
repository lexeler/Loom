import Foundation
import LoomCompiler
@_spi(LoomTools) import LoomCore
@_spi(LoomTools) import LoomUI

extension LoomEditorView {
    public var selectedCode: String { (codeView.string as NSString).substring(with: codeView.selectedRange()) }
    public var signatureHelp: LoomSignatureHelp? { codeView.signaturePopover.isVisible ? codeView.signaturePopover.currentHelp : LoomCompletion.signatureHelp(codeView.string, cursor: codeView.selectedRange().location, data: config.completion) }
    public var errorText: String? { lastCompileFailed ? statusLineText : nil }
    public var outlinedNodes: Set<Int32> { caretNodes }
    public var treeRows: [String] { tree.rows }

    public func showSignatureHelp() {
        window?.makeFirstResponder(codeView)
        codeView.popup.hide()
        codeView.refreshSignatureHelp(forceShow: true)
    }

    @discardableResult
    public func hoverCode(at offset: Int) -> LoomDocEntry? {
        codeView.popup.hide()
        return codeView.showHoverDoc(at: offset)
    }

    @discardableResult
    public func hoverCode(symbol: String) -> LoomDocEntry? {
        let range = (codeView.string as NSString).range(of: symbol)
        guard range.location != NSNotFound else { return nil }
        return hoverCode(at: range.location + max(0, range.length - 1))
    }

    @discardableResult
    public func jumpToDefinition(at offset: Int) -> Bool {
        codeView.jumpAt(offset: offset)
    }

    @discardableResult
    public func jumpToDefinition(symbol: String) -> Bool {
        let range = (codeView.string as NSString).range(of: symbol)
        guard range.location != NSNotFound else { return false }
        return jumpToDefinition(at: range.location + max(0, range.length - 1))
    }

    public func type(_ text: String) {
        window?.makeFirstResponder(codeView)
        codeView.type(text)
        if pendingCompile != nil { compile(immediately: true) }
    }

    public func acceptCompletion() {
        codeView.pressReturn()
        if pendingCompile != nil { compile(immediately: true) }
    }

    public func select(_ range: NSRange) {
        window?.makeFirstResponder(codeView)
        codeView.setSelectedRange(range)
    }

    public func setInspecting(_ on: Bool) {
        inspecting = on
        canvas.stage.inspecting = on
        if !on { hover(nil) }
        refreshOutlines()
        syncChromeBars()
    }

    public func pick(previewPoint: CGPoint) {
        guard let e = element(atPreviewPoint: previewPoint) else { return }
        pickElement(e)
    }

    public func hover(previewPoint: CGPoint) {
        guard let e = element(atPreviewPoint: previewPoint) else {
            hoverNode = nil
            canvas.stage.note = nil
            refreshOutlines()
            return
        }
        hoverNode = e
        refreshOutlines()
        canvas.stage.note = preview.map { PreviewStageState.Note(label: EditorTreeModel.label(e), target: $0.renderedFrame(e)) }
    }

    public func selectTheme(_ index: Int) {
        guard config.themes.indices.contains(index) else { return }
        selectedThemeIndex = index
        context.theme = config.themes[index].theme
        if editedScenario != nil {
            editedScenario?.theme = nil
            rebuildScenario()
        } else {
            journal.diagnostics.withRecording { preview?.update(context: context) }
        }
        canvas.layer?.backgroundColor = nil
        codeView.refreshInlineImagePreviews()
        syncChromeBars()
    }
}
