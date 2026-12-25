#if LOOM_PORTABLE && !canImport(CoreText)
import Foundation
import LoomCore

extension LoomCoreTextBackend.Label {
    public var richText: LoomRichText {
        var runs: [LoomRun] = []
        let base = firstFont
        bridged.enumerateAttributes(in: NSRange(location: 0, length: length)) { fields, range, _ in
            var run = LoomRun(location: range.location, length: range.length)
            if let font = LoomFont.attribute(fields[.font]) {
                run.size = Double(font.pointSize)
                run.weight = font.face.weight.name
                run.italic = font.face.isItalic
                run.mono = font.face.isMonospaced
            } else {
                run.size = base.map { Double($0.pointSize) }
            }
            if let parts = LoomColor.attribute(fields[.foregroundColor]).flatMap({ LoomTheme.srgbComponents($0) }) {
                run.color = .rgba(parts.reduce(0) { $0 << 8 | UInt32((max(0, min(1, $1)) * 255).rounded()) })
            }
            runs.append(run)
        }
        return LoomRichText(string: string, runs: runs)
    }
}
#endif
