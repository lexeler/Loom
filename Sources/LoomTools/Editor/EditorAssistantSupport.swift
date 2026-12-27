import Foundation
import LoomCompiler
@_spi(LoomTools) import LoomUI
@_spi(LoomTools) import LoomCore

public struct LoomEditorDiagnostic: Equatable {
    public let line: Int
    public let column: Int
    public let message: String
    public let isError: Bool
}

extension LoomEditorView {
    public var compileDiagnostics: [LoomEditorDiagnostic] {
        let failed = compilation.map { $0.source != source } ?? true
        let isError = lastCompileFailed
        return diagnostics.map { LoomEditorDiagnostic(line: $0.line, column: $0.column, message: $0.message, isError: isError && failed) }
    }

    public var statusText: String {
        statusLineText
    }

    public func replaceSource(in range: NSRange, with text: String, reveal: Bool = true) {
        let length = (codeView.string as NSString).length
        let clamped = NSRange(location: min(max(0, range.location), length), length: max(0, min(range.length, length - min(max(0, range.location), length))))
        codeView.hidePopovers()
        codeView.insertText(text, replacementRange: clamped)
        if reveal {
            let end = clamped.location + (text as NSString).length
            codeView.setSelectedRange(NSRange(location: end, length: 0))
            codeView.scrollRangeToVisible(NSRange(location: end, length: 0))
        }
    }

    public func setSource(_ text: String) {
        guard text != source else { return }
        replaceSource(in: NSRange(location: 0, length: (source as NSString).length), with: text, reveal: false)
    }

    func applyPlainStatus(_ text: String) {
        pendingCompile = nil
        lastCompileFailed = false
        statusLineText = "✓ \((text as NSString).length) characters"
        diagnostics = []
        _ = syncDiagnosticMarks(in: text, isError: false)
        syncChromeBars()
    }
}
