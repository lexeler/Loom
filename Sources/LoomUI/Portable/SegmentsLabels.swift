import Foundation
import LoomCore

struct LoomSegmentsLabels: Equatable {
    let titles: [String]
    let icons: [[String]]
    let compact: Bool
    let compactStyle: LoomCompactSegmentStyle?

    init(_ element: Element, themed: LoomCompactSegmentStyle?) {
        let style = element.style
        let options = LoomSegmentOption.read(style.steps)
        titles = options.map(\.title)
        icons = options.map(\.icons)
        compact = style.compact
        let takesThemedStyle = style.compact && !style.overlapping && style.backdrop == .null && options.allSatisfy(\.icons.isEmpty)
        compactStyle = takesThemedStyle ? themed : nil
    }

    func font(_ base: FontSpec) -> FontSpec { LoomSegmentsGeometry.titleFont(base, compact: compact, style: compactStyle) }
}
