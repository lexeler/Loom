#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomGeometry
import LoomNavigation

public final class LoomMagnifyView: LoomHostView {
    private var interaction: LoomMagnifyInteraction!
    public private(set) var contentView: LoomHostView = LoomHostView(frame: .zero)
    public var onLayout: (() -> Void)?
    public var onRelease: ((LoomInputEvent) -> Void)?
    private var glide: LoomFrameGlide?

    public var onMagnify: ((CGFloat) -> Void)? {
        get { interaction.onMagnify }
        set { interaction.onMagnify = newValue }
    }
    public var onSmartSize: ((CGSize) -> Void)? {
        get { interaction.onSmartSize }
        set { interaction.onSmartSize = newValue }
    }

    public var magnify: CGFloat { interaction.model.magnify }

    public var maxMagnify: CGFloat {
        get { interaction.model.maximum }
        set { interaction.model.maximum = newValue }
    }

    public var minMagnify: CGFloat {
        get { interaction.model.minimum }
        set { interaction.model.minimum = newValue }
    }

    public var contentSize: CGSize {
        get { interaction.model.contentSize }
        set { if interaction.model.resize(to: newValue) { place(interaction.model.centered(in: canvas), animated: false) } }
    }

    public convenience init(_ contentView: LoomHostView, contentSize: CGSize) {
        self.init(frame: .zero)
        interaction = LoomMagnifyInteraction(contentSize: contentSize)
        self.contentView = contentView
        contentView.setFrameSize(contentSize)
        addSubview(contentView)
    }

    required public init(frame: CGRect) {
        super.init(frame: frame)
        interaction = LoomMagnifyInteraction(contentSize: frame.size)
    }

    private var goal: CGRect { glide?.to ?? contentView.frame }

    public var contentFrame: CGRect { interaction.model.unmagnified(goal) }

    public var mouseInContent: Bool {
        guard let window else { return false }
        return contentView.frame.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

    private var canvas: LoomMagnifyModel.Canvas {
        LoomMagnifyModel.Canvas(size: frame.size, scale: window?.backingScaleFactor ?? System.backingScale)
    }

    public func swapView(_ newView: LoomHostView) {
        contentView.removeFromSuperview()
        newView.removeFromSuperview()
        contentView = newView
        addSubview(newView)
        resetMagnify()
    }

    public func resetMagnify() { place(interaction.reset(in: canvas), animated: false) }

    public func zoomIn() { zoomAroundCenter(by: LoomMagnifyModel.step) }

    public func zoomOut() { zoomAroundCenter(by: -LoomMagnifyModel.step) }

    private func zoomAroundCenter(by delta: CGFloat) {
        interaction.zoomAroundCenter(by: delta, from: goal, in: canvas, place: place)
    }

    public override func frameSizeDidChange(from previous: CGSize) {
        super.frameSizeDidChange(from: previous)
        updateLayout(size: frame.size, animated: false)
        onLayout?()
    }

    public func updateLayout(size: CGSize, animated: Bool) {
        if let target = interaction.model.layout(size, content: goal.size) { place(target, animated: animated) }
    }

    private func place(_ target: CGRect, animated: Bool) {
        glide.map(LoomHostMotion.stop)
        glide = nil
        guard animated else {
            contentView.frame = target
            return
        }
        let next = LoomFrameGlide(contentView, to: target) { [weak self] in self?.glide = nil }
        glide = next
        LoomHostMotion.play(next)
    }

    public func addSmart(for location: CGPoint) {
        add(magnify: interaction.model.smartStep(in: canvas), for: location, animated: true)
    }

    public func add(magnify delta: CGFloat, for location: CGPoint, animated: Bool = false) {
        if let target = interaction.model.zoom(by: delta, at: location, from: goal, in: canvas) { place(target, animated: animated) }
    }

    private func settle() {
        guard let glide else { return }
        LoomHostMotion.stop(glide)
        self.glide = nil
        contentView.frame = glide.to
    }

    private func move(to origin: CGPoint) {
        if origin != contentView.frame.origin { contentView.setFrameOrigin(origin) }
    }

    func takesPointer(_ event: LoomInputEvent) -> Bool {
        let location = convert(event.locationInWindow, from: nil)
        switch event.eventKind {
        case .primaryDown:
            settle()
            interaction.model.press(at: location, content: contentView.frame.origin)
        case .primaryDragged:
            move(to: interaction.model.dragged(contentView.frame.origin, to: location, in: canvas))
        case .primaryUp:
            interaction.model.release()
            onRelease?(event)
        case .magnify:
            add(magnify: event.magnification, for: location)
            interaction.pinch(event.eventPhase, scale: canvas.scale)
        case .smartMagnify:
            addSmart(for: location)
            interaction.smartMagnify(scale: canvas.scale)
        case .scroll:
            return scroll(event, at: location)
        default:
            return false
        }
        return true
    }

    private func scroll(_ event: LoomInputEvent, at location: CGPoint) -> Bool {
        switch interaction.model.wheel(event) {
        case .ignore:
            return true
        case let .zoom(delta):
            add(magnify: delta, for: location)
            interaction.reportMagnify()
            return true
        case let .scroll(forwards, pans):
            if pans { settle() }
            if forwards { superview?.scrollWheel(with: event) }
            if pans { move(to: interaction.model.scrolled(contentView.frame.origin, by: event, in: canvas)) }
            return true
        }
    }

    public override func viewWillMove(toWindow window: LoomViewWindow?) {
        super.viewWillMove(toWindow: window)
        if window == nil { interaction.detach() }
    }
}

private final class LoomFrameGlide: LoomHostMotionPlayer {
    private static let duration = 0.25
    private weak var view: LoomHostView?
    var movesIn: LoomHostWindow? { view?.window }
    private let from: CGRect
    let to: CGRect
    private let done: () -> Void
    private let start = LoomHostMotion.now()
    private let eased = LoomCurve.timed(.named("easeInEaseOut"), duration: LoomFrameGlide.duration, delay: 0)

    init(_ view: LoomHostView, to: CGRect, done: @escaping () -> Void) {
        (self.view, from, self.to, self.done) = (view, view.frame, to, done)
    }

    func advance(to time: TimeInterval) -> Bool {
        guard let view else { return false }
        let elapsed = LoomHostMotion.now() - start, part = elapsed / Self.duration
        let k = CGFloat(eased.progress(at: elapsed))
        let origin = CGPoint(x: from.minX + (to.minX - from.minX) * k, y: from.minY + (to.minY - from.minY) * k)
        let size = CGSize(width: from.width + (to.width - from.width) * k, height: from.height + (to.height - from.height) * k)
        view.frame = part < 1 ? CGRect(origin: origin, size: size) : to
        if part >= 1 { done() }
        return part < 1
    }
}
#endif
