import Foundation
import LoomCore

private struct LineKey: Hashable {
    let bytes: [UInt8]
    let font: FontSpec
    let width: CGFloat
    let limit: Int?
}

private enum LineFrames {
    private static let lock = NSLock()
    private static var revision = 0
    private static var frames = LoomTextMeasure.MeasureCache<LineKey, [CGRect]>(limit: 256)

    static func value(for key: LineKey, revision wanted: Int) -> [CGRect]? {
        lock.lock()
        defer { lock.unlock() }
        return revision == wanted ? frames[key] : nil
    }

    static func insert(_ value: [CGRect], for key: LineKey, revision current: Int) {
        lock.lock()
        defer { lock.unlock() }
        guard current >= revision else { return }
        if current > revision {
            frames = .init(limit: 256)
            revision = current
        }
        frames.insert(value, for: key)
    }
}

extension LoomTextMetrics {
    public static func containerSize(_ text: String, font spec: FontSpec, width: CGFloat = .greatestFiniteMagnitude) -> CGSize {
        LoomTextMeasure.containerSize(text, font: font(spec), width: width)
    }

    public static func singleLineHeight(_ spec: FontSpec) -> CGFloat {
        TextSystem.singleLineHeight(for: font(spec))
    }

    public static func lineFrames(_ text: String, font spec: FontSpec, width: CGFloat, lineLimit: Int? = nil) -> [CGRect] {
        func measure() -> [CGRect] {
            lineFrames(LoomRichText(string: text, runs: []), font: spec, width: width, lineLimit: lineLimit)
        }
        guard text.utf8.count <= 256, width.isFinite else { return measure() }
        let key = LineKey(bytes: Array(text.utf8), font: spec, width: width, limit: lineLimit)
        let epoch = fontsRevision
        if let cached = LineFrames.value(for: key, revision: epoch) { return cached }
        let result = measure()
        if fontsRevision == epoch { LineFrames.insert(result, for: key, revision: epoch) }
        return result
    }
}
