import Foundation

public protocol LoomFlowLine {
    var flowWidth: CGFloat { get }
    var flowsRightToLeft: Bool { get }
}

public protocol LoomFlowBreaking {
    associatedtype Line: LoomFlowLine
    var length: Int { get }
    func suggestedCount(at start: Int, width: CGFloat) -> Int
    func count(at start: Int, width: CGFloat) -> Int
    func line(at start: Int, count: Int) -> Line
    func rest(at start: Int) -> Line
}

extension LoomFlowBreaking {
    public func balancedWidth(_ width: CGFloat) -> CGFloat {
        func lines(_ width: CGFloat, stopAfter limit: Int) -> Int {
            var start = 0, count = 0
            while start < length && count <= limit {
                start += self.count(at: start, width: width)
                count += 1
            }
            return count
        }
        let target = lines(width, stopAfter: .max)
        guard target > 1, width < .greatestFiniteMagnitude else { return width }
        var low: CGFloat = 1
        var high = width
        while high - low > 1 {
            let middle = floor((low + high) / 2)
            guard middle > low else { break }
            if lines(middle, stopAfter: target) > target { low = middle } else { high = middle }
        }
        return high
    }
}

public struct LoomLineGrid: Equatable {
    public let lineHeight: CGFloat
    public let spacing: CGFloat
    private let lift: CGFloat
    private let fixedBaseline: CGFloat?

    public init(font: LoomFont, height: CGFloat, spacing: CGFloat, fixedHeight: CGFloat?) {
        if let fixedHeight {
            self.init(ascent: font.lineAscent, descent: font.lineDescent, fixedHeight: fixedHeight)
        } else {
            self.init(height: height, spacing: spacing, lift: LoomTextBaseline.lift(font, lineHeight: height, spacing: spacing))
        }
    }

    public init(height: CGFloat, spacing: CGFloat, lift: CGFloat = 0) {
        lineHeight = height
        self.spacing = spacing
        self.lift = lift
        fixedBaseline = nil
    }

    public init(ascent: CGFloat, descent: CGFloat, fixedHeight: CGFloat) {
        lineHeight = fixedHeight
        spacing = 0
        lift = 0
        fixedBaseline = (fixedHeight - (ascent + descent)) / 2 + ascent
    }

    public init(_ line: LoomFieldLine) {
        lineHeight = line.advance
        spacing = 0
        lift = 0
        fixedBaseline = line.baseline
    }

    public var advance: CGFloat { lineHeight + spacing }

    public func baseline(_ line: Int) -> CGFloat {
        if let fixedBaseline { return ((CGFloat(line) * lineHeight + fixedBaseline) * 2).rounded() / 2 }
        let before = line == 0 ? 0 : CGFloat(line) * lineHeight + CGFloat(line - 1) * spacing
        return floor(before + lineHeight - spacing * 2) + (line > 0 ? spacing : 0) + lift
    }
}

public struct LoomFirstLineIndent: Equatable {
    public let width: CGFloat
    private let right: CGFloat

    public init(_ points: CGFloat = 0, in room: CGFloat = .infinity, fromRight: Bool = false) {
        width = min(points, max(0, room - 1))
        right = fromRight ? width : 0
    }

    public var left: CGFloat { width - right }

    public func free(_ line: Int, _ width: CGFloat) -> CGFloat { line == 0 ? width - right : width }
}

public struct LoomTextFlow<Line: LoomFlowLine> {
    public private(set) var lines: [Line] = []
    public private(set) var origins: [CGPoint] = []
    public private(set) var widths: [CGFloat] = []
    public private(set) var truncated = false
    public private(set) var truncationSource: Line?
    public private(set) var start = 0
    private let grid: LoomLineGrid
    private let width: CGFloat
    private let indent: LoomFirstLineIndent
    private var widest: CGFloat = 0
    private var height: CGFloat = 0

    public init(grid: LoomLineGrid, width: CGFloat, indent: LoomFirstLineIndent = LoomFirstLineIndent()) {
        self.grid = grid
        self.width = width
        self.indent = indent
    }

    public var size: CGSize {
        CGSize(width: ceil(widest), height: lines.isEmpty ? grid.advance : height)
    }

    public mutating func reuse(_ known: ArraySlice<Line>, widths: [CGFloat], next: Int) {
        for line in known.indices { append(known[line], lineWidth: widths[line], isIndented: false) }
        start = next
    }

    public mutating func wrap<Breaker: LoomFlowBreaking>(_ breaker: Breaker, breakWidth: CGFloat, limit: Int = .max, clips: Bool = false,
                                                         fit: (_ start: Int, _ count: Int, _ width: CGFloat) -> (line: Line, source: Line)) where Breaker.Line == Line {
        while start < breaker.length {
            let isIndented = lines.isEmpty
            let lineWidth = isIndented ? breakWidth - indent.width : breakWidth
            let count = breaker.count(at: start, width: lineWidth)
            let isLast = lines.count + 1 == limit && start + count < breaker.length
            if isLast { truncated = true }
            if isLast, !clips {
                let fitted = fit(start, count, lineWidth)
                truncationSource = fitted.source
                append(fitted.line, isIndented: isIndented)
            } else {
                append(breaker.line(at: start, count: count), isIndented: isIndented)
            }
            start += count
            if lines.count >= limit { break }
        }
    }

    public mutating func align(_ align: Align, natural: Bool = false) {
        origins = Self.aligned(lines, origins, width: size.width, indent: indent, align, natural: natural)
    }

    public static func aligned(_ lines: [Line], _ origins: [CGPoint], width: CGFloat, indent: LoomFirstLineIndent = LoomFirstLineIndent(), _ align: Align, natural: Bool) -> [CGPoint] {
        guard align != .start || natural else { return origins }
        return zip(lines, origins).enumerated().map { index, placed in
            let (line, origin) = placed
            guard !natural || line.flowsRightToLeft else { return origin }
            let free = indent.free(index, width - line.flowWidth - origin.x)
            return CGPoint(x: origin.x + (align == .center ? free / 2 : free), y: origin.y)
        }
    }

    private mutating func append(_ line: Line, isIndented: Bool) {
        append(line, lineWidth: line.flowWidth, isIndented: isIndented)
    }

    private mutating func append(_ line: Line, lineWidth: CGFloat, isIndented: Bool) {
        widest = max(widest, min(width, min(width, lineWidth) + (isIndented ? indent.width : 0)))
        widths.append(lineWidth)
        origins.append(CGPoint(x: isIndented ? indent.left : 0, y: grid.baseline(lines.count)))
        lines.append(line)
        height += grid.advance
    }
}

extension LoomClusterLine: LoomFlowLine {
    public var flowWidth: CGFloat { metrics.inkWidth }
    public var flowsRightToLeft: Bool { containsRightToLeft }
}

extension LoomClusterBreaker: LoomFlowBreaking {
    public func count(at start: Int, width: CGFloat) -> Int {
        let count = suggestedCount(at: start, width: width)
        return count > 0 ? count : clusterEnd(at: start, width: width) - start + 1
    }

    public func line(at start: Int, count: Int) -> LoomClusterLine { line(at: start, count: count, offset: nil) }
    public func rest(at start: Int) -> LoomClusterLine { rest(at: start, offset: nil) }
}
