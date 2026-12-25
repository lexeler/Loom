import Foundation

open class GlassSegmentedInput {
    public let model: MetalGlassSegmentedLens
    public private(set) var labels: [String]
    public private(set) var size: MetalGlassSegmentSize
    private var selection: GlassSegmentedSelection

    public init(layout: MetalGlassSegmentedLayout, selected: Int?) {
        model = MetalGlassSegmentedLens(layout: layout, selected: selected ?? 0)
        labels = layout.labels
        size = layout.size
        selection = GlassSegmentedSelection(selected)
    }

    open func receiptTime() -> Double { LoomHostClock.now }

    open func move(to index: Int, animated: Bool) {
        model.setSelected(index, animated: animated, time: receiptTime())
    }

    @discardableResult public func configure(labels: [String], size: MetalGlassSegmentSize, selected: Int?, layout: () -> MetalGlassSegmentedLayout) -> Bool {
        if labels != self.labels || size != self.size {
            self.labels = labels
            self.size = size
            model.setLayout(layout(), selected: selected ?? model.selected)
            selection = GlassSegmentedSelection(selected)
        }
        guard let selected, let next = selection.follow(selected, isPressed: model.pressing) else { return false }
        move(to: next.index, animated: next.animated)
        return true
    }

    public func press(at p: CGPoint) {
        model.mouseDown(x: Double(p.x), y: Double(p.y), time: receiptTime())
    }

    public func drag(to p: CGPoint) {
        model.mouseDragged(x: Double(p.x), y: Double(p.y), time: receiptTime())
    }

    public func release(at p: CGPoint) -> Int? {
        guard model.pressing else { return nil }
        model.mouseUp(x: Double(p.x), y: Double(p.y), time: receiptTime())
        let index = model.releasedSelection ?? model.selected
        selection.release(index)
        return index
    }

    public func hover(at p: CGPoint?) -> Bool {
        let time = receiptTime()
        return p.map { model.pointerMoved(x: Double($0.x), time: time) } ?? model.pointerExited(time: time)
    }

    public func select(_ index: Int, animated: Bool) {
        move(to: index, animated: animated)
        selection.forgetRelease()
    }

    public func cancel() {
        model.cancel(time: receiptTime())
    }
}
