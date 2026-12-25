#if LOOM_CAPTURE
import Foundation
import LoomCore
import LoomRenderer

final class PictureFlashes: CheckKind {
    static let name = "flashes"

    private struct Sample {
        let source: String?
        let line: Int
        let bounds: CGRect
        let pixels: [SIMD4<UInt8>]
        let blank: Bool
    }

    private var previous: [String: Sample] = [:]
    private var missing: [String: Sample] = [:]
    private var index: Int?
    private var step = ""

    func see(_ frame: CheckFrame) -> [CheckFinding] {
        let continuous = frame.index > 0 && index == frame.index - 1 && step == frame.step
        index = frame.index
        step = frame.step
        if !continuous || frame.changed.rows || frame.changed.resized || !frame.changed.scrolled.isEmpty {
            previous.removeAll()
            missing.removeAll()
        }
        let current = samples(frame)
        var waiting: [String: Sample] = [:]
        var findings: [CheckFinding] = []
        for (name, sample) in current {
            if sample.blank {
                if let before = previous[name], !before.blank, before.source == sample.source,
                   Self.different(before.pixels, sample.pixels[0]),
                   before.line == sample.line, before.bounds == sample.bounds {
                    waiting[name] = before
                }
            } else if let before = missing[name], before.source == sample.source,
                      before.line == sample.line, before.bounds == sample.bounds, before.pixels == sample.pixels {
                findings.append(CheckFinding(kind: Self.name, line: sample.line, element: name, data: frame.data,
                                             step: frame.step, frame: frame.index - 1,
                                             message: "\(sample.source == nil ? "row" : "picture") goes blank for one frame and returns unchanged",
                                             values: ["width": Double(sample.bounds.width), "height": Double(sample.bounds.height)]))
            }
        }
        previous = current
        missing = waiting
        return findings.sorted { ($0.line, $0.element) < ($1.line, $1.element) }
    }

    private static func different(_ pixels: [SIMD4<UInt8>], _ background: SIMD4<UInt8>) -> Bool {
        pixels.filter { pixel in
            (0..<4).contains { abs(Int(pixel[$0]) - Int(background[$0])) >= 48 }
        }.count >= 5
    }

    private func samples(_ frame: CheckFrame) -> [String: Sample] {
        guard !frame.changed.animating, frame.changed.scrolled.isEmpty, !frame.changed.resized else { return [:] }
        let view = CGRect(origin: .zero, size: frame.screen.size)
        let visible = frame.items.filter { item in
            let image = item.element.kind == .image && !item.element.style.image.isEmpty
            return (image || item.element.layoutParent?.kind == .list) && !item.name.isEmpty &&
                !item.element.style.hidden && item.size.width >= 8 && item.size.height >= 8 &&
                view.contains(CGRect(origin: item.origin, size: item.size))
        }
        guard !visible.isEmpty, let picture = frame.picture() else { return [:] }
        var result: [String: Sample] = [:]
        var seen = Set<String>()
        for item in visible {
            guard seen.insert(item.name).inserted else {
                result[item.name] = nil
                continue
            }
            let bounds = CGRect(origin: item.origin, size: item.size)
            var pixels: [SIMD4<UInt8>] = []
            let image = item.element.kind == .image
            let columns = image ? 3 : 24, rows = image ? 3 : 9
            for row in 1...rows {
                for column in 1...columns {
                    let x = Int(bounds.minX + CGFloat(column) * bounds.width / CGFloat(columns + 1))
                    let y = Int(bounds.minY + CGFloat(row) * bounds.height / CGFloat(rows + 1))
                    if x >= 0, x < picture.width, y >= 0, y < picture.height {
                        pixels.append(picture.pixels[y * picture.width + x])
                    }
                }
            }
            guard pixels.count == columns * rows, let first = pixels.first else { continue }
            let neutral = max(first.x, first.y, first.z) - min(first.x, first.y, first.z) <= 8
            let blank = pixels.allSatisfy { $0 == first } && (first.w == 0 || neutral)
            result[item.name] = Sample(source: image ? item.element.style.image : nil, line: item.line, bounds: bounds, pixels: pixels, blank: blank)
        }
        return result
    }
}
#endif
