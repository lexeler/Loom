import Foundation
import LoomCore

extension CALayer: InspectionOutlineLayer {}

extension LoomView {
    @_spi(LoomTools) public static func withSoftwareSnapshot<T>(_ body: () throws -> T) rethrows -> T {
        let glassTemplates = LoomGlassTemplates.available
        let glassCache = LoomGlassTemplates.cache
        let segmentsLens = LoomSegmentsLens.enabled
        let pieReduceMotion = PieChartLayer.reduceMotion
        let samples = LoomSampledKeyframes.enabled
        let metalStills = LoomMetalGlass.stills
        LoomMetalGlass.stills = true
        LoomSampledKeyframes.enabled = false
        LoomGlassTemplates.available = false
        LoomGlassTemplates.cache = [:]
        LoomSegmentsLens.enabled = { false }
        PieChartLayer.reduceMotion = { true }
        defer {
            LoomGlassTemplates.available = glassTemplates
            LoomGlassTemplates.cache = glassCache
            LoomSegmentsLens.enabled = segmentsLens
            PieChartLayer.reduceMotion = pieReduceMotion
            LoomSampledKeyframes.enabled = samples
            LoomMetalGlass.stills = metalStills
        }
        return try body()
    }

    @_spi(LoomTools) @discardableResult public func glassSegmentsPointer(id: String, phase: Int, x: CGFloat, y: CGFloat) -> Int? {
        guard let l = LoomElementLookup.findElement(in: runtime.root, id: id)?.renderObject as? SegmentsLayer, let native = l.native else { return nil }
        let cs = native.layout.controlSize
        let p = AutomationActionPolicy.pointerPoint(x: x, y: y, bounds: l.bounds.size, control: cs)
        switch AutomationActionPolicy.pointerPhase(phase) {
        case .press: l.press(at: p)
        case .drag: l.drag(to: p)
        case .hover: l.hover(at: p)
        case .endHover: l.hover(at: nil)
        case .release: return l.release(at: p)?.index
        }
        return nil
    }

    @_spi(LoomTools) @discardableResult public func glassSegmentsSelect(id: String, index: Int, animated: Bool) -> Bool {
        guard let l = LoomElementLookup.findElement(in: runtime.root, id: id)?.renderObject as? SegmentsLayer, let native = l.native else { return false }
        native.select(index, animated: animated)
        return true
    }

    @_spi(LoomTools) public func metalGlassFrame(force: Bool = true) -> (seconds: Double, drawn: Int) {
        if force {
            for g in renderer.metalGlass.groups.values { g.dirty = true }
            for c in renderer.metalGlass.controls.values { c.dirty = true }
        }
        let t = CACurrentMediaTime()
        let drawn = renderer.drawMetalGlass(still: false)
        return (CACurrentMediaTime() - t, drawn)
    }

    @_spi(LoomTools) public var metalGlassStats: [String: Double] {
        let b = renderer.metalGlass
        let capture = b.groups.values.map(\.lastCaptureSeconds)
        let gpu = b.groups.values.map(\.lastGPUSeconds) + b.controls.values.map(\.lastGPUSeconds)
        let copied = b.groups.values.map(\.lastCopiedLayers)
        return AutomationActionPolicy.metalGlassStats(groupCount: b.groups.count, sharedCount: b.groups.values.filter { $0.contentKey != nil }.count,
                                                      controlCount: b.controls.count, captureSeconds: capture, gpuSeconds: gpu,
                                                      copiedLayers: copied, passes: b.passes, watching: b.stopFrames != nil,
                                                      busy: b.busy, idleFrames: b.idleFrames)
    }

    func drawInspectionOutlines(_ groups: [RenderedInspection.Group]) {
        let host = content.sublayers?.first { $0.name == "loom.inspect" } ?? CALayer()
        if host.superlayer == nil {
            host.name = "loom.inspect"
            host.zPosition = 2000
            content.addSublayer(host)
        }
        LoomLayerTransaction.still {
            host.frame = content.bounds
            RenderedInspection.outline(groups, layers: host.sublayers ?? [], frame: renderedFrame) {
                let layer = CALayer()
                layer.borderWidth = 1
                host.addSublayer(layer)
                return layer
            }
        }
    }
}


extension LoomView {
    @_spi(LoomTools) public func automationSelect(_ element: Element, index: Int) -> Bool {
        guard AutomationActionPolicy.canSelect(isSegments: element.kind == .segments, disabled: element.style.disabled, busy: isBusy(element)) else { return false }
        let count = LoomSegmentOption.read(element.style.steps).count
        pickSegment(element, index, changed: index != LoomSegmentSelection.index(of: element.style.value, count: count, overlapping: element.style.overlapping))
        return true
    }

    @_spi(LoomTools) public func automationMove(_ element: Element, to index: Int) -> String? {
        let row = reorderItem(containing: element)
        let from = row.flatMap { reorderIndex($0.forEach, $0.group) }
        let range: ClosedRange<Int>? = if let row, let from { moveRange(row.forEach, around: from) } else { nil }
        switch AutomationActionPolicy.moveDecision(reordering: reorder != nil, busy: isBusy(element), hasRow: row != nil, from: from, range: range, index: index) {
        case let .failure(message): return message
        case .noChange: return nil
        case .proceed: break
        }
        guard let row, let from else { return nil }
        let forEach = row.forEach
        guard runtime.moveRow(forEach, from: from, to: index) else { return "the loop refused the move" }
        updateForReorder(animation: 0, curve: nil)
        runtime.performMove(forEach, from: from, to: index)
        return nil
    }

    @_spi(LoomTools) public func automationPinShift(_ element: Element) -> CGFloat {
        var shifts: [CGFloat] = []
        var child = element
        var parent = element.parent
        while let x = parent {
            if let shift = x.pinnedShift(of: child) { shifts.append(shift) }
            child = x
            parent = x.parent
        }
        return AutomationActionPolicy.pinShift(shifts)
    }

    @_spi(LoomTools) public func developerTapTarget(at point: CGPoint) -> Element? {
        hit(runtime.root, point) { !($0.style.id.isEmpty || $0.style.secure) && self.isInteractive($0) }?.0
    }

    @_spi(LoomTools) public func automationLayerCounts() -> (layers: Int, flat: Int) {
        func count(_ layer: CALayer) -> (Int, Int) {
            (layer.sublayers ?? []).reduce((1, layer is FlatLayer ? 1 : 0)) { sum, layer in
                let child = count(layer)
                return (sum.0 + child.0, sum.1 + child.1)
            }
        }
        return count(content)
    }
}
