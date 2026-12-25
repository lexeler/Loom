import Foundation
import LoomCore

public struct LoomScreenCost: Sendable, Equatable {
    public struct Contributor: Sendable, Equatable {
        public let file: String
        public let line: Int
        public let column: Int
        public let kind: String
        public let metric: String
        public let value: Int
        public let rowMultiplier: Int
        public let frameMultiplier: Int
        public let reason: String

        public var dictionary: [String: Any] {
            ["file": file, "line": line, "column": column, "kind": kind, "metric": metric,
             "value": value, "rowMultiplier": rowMultiplier, "frameMultiplier": frameMultiplier,
             "reason": reason]
        }

        public var text: String {
            let location = column > 0 ? "\(file):\(line):\(column)" : "\(file):\(line)"
            return "\(location) — \(kind) \(metric)=\(value); rowMultiplier=\(rowMultiplier); frameMultiplier=\(frameMultiplier); reason=\(reason)"
        }
    }

    public let views: Int
    public let layers: Int
    public let blurs: Int
    public let workPerRow: Int
    public let workPerFrame: Int
    public let top: [Contributor]

    public var metrics: KeyValuePairs<String, Int> {
        ["views": views, "layers": layers, "blurs": blurs, "workPerRow": workPerRow, "workPerFrame": workPerFrame]
    }

    public func dictionary(withTop: Bool) -> [String: Any] {
        var result: [String: Any] = Dictionary(uniqueKeysWithValues: metrics.map { ($0.key, $0.value) })
        if withTop { result["top"] = top.map(\.dictionary) }
        return result
    }

    public func regressions(over limits: [String: Double]) -> [String] {
        metrics.compactMap { name, value in
            guard let limit = limits[name], Double(value) > limit else { return nil }
            return "\(name) \(value) > \(limit.rounded() == limit ? String(format: "%.0f", limit) : String(limit))"
        }
    }

    public func text(file: String) -> String {
        "Cost \(file): " + metrics.map { "\($0.key)=\($0.value)" }.joined(separator: ", ")
    }

    public static func estimate(_ document: Document, nodeSites suppliedSites: [Int32: LoomSourceSite]? = nil) -> LoomScreenCost {
        let nodeSites = suppliedSites ?? document.symbols?.nodeSites ?? [:]
        let layerKinds: Set<NodeKind> = [.image, .media, .svg, .scene3D, .particles, .chart, .chartPreview, .glassWave]
        let rowKinds: Set<NodeKind> = [.list, .grid, .hlist, .forEach]
        var views = 0
        var layers = 0
        var blurs = 0
        var workPerRow = 0
        var workPerFrame = 0
        var top: [Contributor] = []
        let exprHasFrame = document.exprs.map { expr in
            expr.code.contains { if case .frame = $0 { return true }; return false }
        }
        var visited = [Bool](repeating: false, count: document.nodes.count)

        func better(_ lhs: Contributor, _ rhs: Contributor) -> Bool {
            if lhs.value != rhs.value { return lhs.value > rhs.value }
            if lhs.file != rhs.file { return lhs.file < rhs.file }
            if lhs.line != rhs.line { return lhs.line < rhs.line }
            if lhs.column != rhs.column { return lhs.column < rhs.column }
            if lhs.metric != rhs.metric { return lhs.metric < rhs.metric }
            return lhs.kind < rhs.kind
        }

        func add(_ index: Int32, _ node: Node, metric: String, value: Int, rowMultiplier: Int, frameMultiplier: Int, reason: String) {
            guard value > 0 else { return }
            if top.count == 12, let worst = top.last, value < worst.value { return }
            let site = nodeSites[index]
            let candidate = Contributor(file: site?.file ?? document.title, line: site?.line ?? 0, column: site?.column ?? 0,
                                        kind: String(describing: node.kind), metric: metric, value: value,
                                        rowMultiplier: rowMultiplier, frameMultiplier: frameMultiplier, reason: reason)
            var position = top.count
            for (offset, existing) in top.enumerated() where better(candidate, existing) {
                position = offset
                break
            }
            top.insert(candidate, at: position)
            if top.count > 12 { top.removeLast() }
        }

        func visit(_ index: Int32, rowDepth: Int, frameDepth: Int) {
            guard index >= 0, Int(index) < document.nodes.count, !visited[Int(index)] else { return }
            visited[Int(index)] = true
            let node = document.nodes[Int(index)]
            let repeats = rowKinds.contains(node.kind)
            let nextRowDepth = rowDepth + (repeats ? 1 : 0)
            var effectCount = 0
            var blurCount = 0
            var expressionCount = 0
            var frameProperty = false
            for prop in node.props {
                switch prop.key {
                case .shadow, .shadowStyle, .blur, .backdrop, .shader, .glassGroup, .glassWave:
                    effectCount += 1
                    blurCount += 1
                case .opacity, .clip, .mask, .maskContent, .transform, .rotation3D, .blend, .gradient, .rasterize,
                     .contentTransition, .cornerRadius, .borderWidth, .borderColor:
                    effectCount += 1
                case .animation, .keyframes, .timeOffset, .beginTime, .scrub, .onScroll, .colorAnimation, .physics, .onDrag, .onMove,
                     .onMagnify, .onRotate:
                    frameProperty = true
                default:
                    break
                }
                switch prop.value {
                case let .expr(expr), let .binding(expr), let .action(expr):
                    expressionCount += 1
                    if expr >= 0, Int(expr) < exprHasFrame.count, exprHasFrame[Int(expr)] {
                        frameProperty = true
                    }
                case .constant:
                    break
                }
            }
            let materialized = !node.kind.isTransparent
            if materialized { views += 1 }
            if materialized && (effectCount > 0 || layerKinds.contains(node.kind)) {
                let amount = max(1, effectCount)
                layers += amount
                add(index, node, metric: "layers", value: amount, rowMultiplier: max(1, nextRowDepth),
                    frameMultiplier: max(1, frameDepth), reason: effectCount > 0 ? "renderer-affecting modifier" : "materialized renderer surface")
            }
            if blurCount > 0 {
                blurs += blurCount
                add(index, node, metric: "blurs", value: blurCount, rowMultiplier: max(1, nextRowDepth),
                    frameMultiplier: max(1, frameDepth), reason: "blur, backdrop, glass, shadow, or shader work")
            }
            let rowCost = materialized ? 1 + effectCount + expressionCount : effectCount + expressionCount
            if nextRowDepth > 0, rowCost > 0 {
                let amount = rowCost * nextRowDepth
                workPerRow += amount
                add(index, node, metric: "workPerRow", value: amount, rowMultiplier: nextRowDepth,
                    frameMultiplier: max(1, frameDepth), reason: "repeated row body work")
            }
            let nodeFrame = frameProperty || node.kind == .fireTimer || node.kind == .infiniteProgress || node.kind.isScroll
            let nextFrameDepth = frameDepth + (nodeFrame ? 1 : 0)
            if nodeFrame {
                let amount = max(1, expressionCount + effectCount + 1) * nextFrameDepth
                workPerFrame += amount
                add(index, node, metric: "workPerFrame", value: amount, rowMultiplier: max(1, nextRowDepth),
                    frameMultiplier: nextFrameDepth, reason: "frame-driven or animated work")
            }
            for child in node.children { visit(child, rowDepth: nextRowDepth, frameDepth: nextFrameDepth) }
        }

        visit(document.root, rowDepth: 0, frameDepth: 0)
        for index in 0..<document.nodes.count where !visited[index] {
            visit(Int32(index), rowDepth: 0, frameDepth: 0)
        }
        return LoomScreenCost(views: views, layers: layers, blurs: blurs, workPerRow: workPerRow, workPerFrame: workPerFrame, top: top)
    }
}
