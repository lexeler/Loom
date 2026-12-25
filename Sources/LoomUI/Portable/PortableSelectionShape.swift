#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomGeometry

public struct LoomShapePath: Equatable {
    public enum Element: Equatable {
        case move(CGPoint)
        case line(CGPoint)
        case curve(CGPoint, CGPoint, CGPoint)
        case close
    }

    public internal(set) var elements: [Element] = [] { didSet { rounded = nil } }
    var rounded: Rounded?

    struct Rounded: Equatable {
        let rect: CGRect
        let corners: LoomCornerGeometry
    }

    public var isEmpty: Bool { elements.isEmpty }

    public var boundingBoxOfPath: CGRect {
        elements.reduce(CGRect.null) { box, element in
            switch element {
            case let .move(point), let .line(point), let .curve(_, _, point): return box.union(CGRect(origin: point, size: .zero))
            case .close: return box
            }
        }
    }
}

public extension LoomSelectionShape {
    static func path(_ rects: [CGRect], radius: CGFloat) -> LoomShapePath {
        var path = LoomShapePath()
        for group in groups(rects) { append(outline(group), outerRadius: radius, innerRadius: radius, to: &path) }
        return path
    }

    static func svg(_ path: LoomShapePath, offset: CGPoint = .zero) -> String {
        func number(_ value: CGFloat) -> String {
            let rounded = (value * 100).rounded() / 100
            return rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%.2f", Double(rounded))
        }
        func text(_ point: CGPoint) -> String { number(point.x + offset.x) + " " + number(point.y + offset.y) }
        return path.elements.map { element in
            switch element {
            case let .move(point): return "M" + text(point)
            case let .line(point): return "L" + text(point)
            case let .curve(first, second, end): return "C" + [first, second, end].map(text).joined(separator: " ")
            case .close: return "Z"
            }
        }.joined(separator: " ")
    }

    static func blockImage(_ rects: [CGRect], color: LoomColor, scale: CGFloat, space: LoomColorSpace, outerRadius: CGFloat, innerRadius: CGFloat, flipped: Bool) -> (origin: CGPoint, image: LoomPixelImage)? {
        let frame = rects.reduce(CGRect.null) { $0.union($1) }
        guard !frame.isEmpty, scale > 0, outerRadius.isFinite, innerRadius.isFinite, let parts = LoomTheme.srgbComponents(color)?.map({ CGFloat($0) }) else { return nil }
        let width = Int((frame.width * scale).rounded(.up)), height = Int((frame.height * scale).rounded(.up))
        guard width > 0, height > 0, max(width, height) <= 8192 else { return nil }
        var coverage = [CGFloat](repeating: 0, count: width * height)
        for rect in rects {
            let box = CGRect(x: (rect.minX - frame.minX) * scale, y: (rect.minY - frame.minY) * scale, width: rect.width * scale, height: rect.height * scale)
            for row in max(0, Int(box.minY)) ..< min(height, Int(box.maxY.rounded(.up))) {
                let tall = min(box.maxY, CGFloat(row + 1)) - max(box.minY, CGFloat(row))
                for column in max(0, Int(box.minX)) ..< min(width, Int(box.maxX.rounded(.up))) {
                    let wide = min(box.maxX, CGFloat(column + 1)) - max(box.minX, CGFloat(column))
                    coverage[row * width + column] = min(1, coverage[row * width + column] + max(0, tall) * max(0, wide))
                }
            }
        }
        let corners = LoomBlockCorner.all(rects, outerRadius: outerRadius, innerRadius: innerRadius)
        for corner in corners {
            let box = corner.square.offsetBy(dx: -frame.minX, dy: -frame.minY)
            for row in max(0, Int(box.minY * scale)) ..< max(max(0, Int(box.minY * scale)), min(height, Int((box.maxY * scale).rounded(.up)))) {
                for column in max(0, Int(box.minX * scale)) ..< max(max(0, Int(box.minX * scale)), min(width, Int((box.maxX * scale).rounded(.up)))) {
                    coverage[row * width + column] = sampled(row, column, rects, corners, frame.origin, scale)
                }
            }
        }
        var pixels: [UInt8] = []
        pixels.reserveCapacity(width * height * 4)
        for row in 0 ..< height {
            for column in 0 ..< width {
                let alpha = coverage[(flipped ? row : height - 1 - row) * width + column] * parts[3]
                for part in [parts[2], parts[1], parts[0], 1] { pixels.append(UInt8((max(0, min(1, part * alpha)) * 255).rounded())) }
            }
        }
        return LoomBitmap.image(pixels, width: width, height: height, bytesPerRow: width * 4, space: space).map { (frame.origin, $0) }
    }

    private static func sampled(_ row: Int, _ column: Int, _ rects: [CGRect], _ corners: [LoomBlockCorner], _ origin: CGPoint, _ scale: CGFloat) -> CGFloat {
        let steps = 4
        var hits = 0
        for y in 0 ..< steps {
            for x in 0 ..< steps {
                let point = CGPoint(x: origin.x + (CGFloat(column) + (CGFloat(x) + 0.5) / CGFloat(steps)) / scale, y: origin.y + (CGFloat(row) + (CGFloat(y) + 0.5) / CGFloat(steps)) / scale)
                var inside = rects.contains { $0.contains(point) }
                for corner in corners {
                    if corner.square.contains(point) { inside = corner.isInner }
                    if hypot(point.x - corner.center.x, point.y - corner.center.y) < corner.radius { inside = !corner.isInner }
                }
                if inside { hits += 1 }
            }
        }
        return CGFloat(hits) / CGFloat(steps * steps)
    }

    private static func append(_ points: [CGPoint], outerRadius: CGFloat, innerRadius: CGFloat, to path: inout LoomShapePath) {
        let reach: CGFloat = 0.5522847498
        var pen = CGPoint.zero
        func toward(_ point: CGPoint, from corner: CGPoint, by distance: CGFloat) -> CGPoint {
            let length = hypot(point.x - corner.x, point.y - corner.y)
            guard length > 0 else { return corner }
            return CGPoint(x: corner.x + (point.x - corner.x) / length * distance, y: corner.y + (point.y - corner.y) / length * distance)
        }
        for segment in LoomSelectionShapeModel.segments(points, outerRadius: outerRadius, innerRadius: innerRadius) {
            switch segment {
            case let .move(point):
                path.elements.append(.move(point))
                pen = point
            case let .line(point):
                path.elements.append(.line(point))
                pen = point
            case let .arc(corner, next, radius):
                let start = toward(pen, from: corner, by: radius), end = toward(next, from: corner, by: radius)
                if start != pen { path.elements.append(.line(start)) }
                path.elements.append(.curve(toward(corner, from: start, by: radius * reach), toward(corner, from: end, by: radius * reach), end))
                pen = end
            case .close: path.elements.append(.close)
            }
        }
    }
}
#endif
