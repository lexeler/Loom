import Foundation
import LoomCore
import LoomCoreAnimation
import LoomCoreAnimationCA

public final class LoomNavigationController<Screen: AnyObject> {
    public let stage: LoomNavigationStage
    private var state: ScreenNavigation<Screen>
    public var screens: [Screen] { state.stack.screens }
    public var displayed: Screen { state.displayed }
    public var previous: Screen? { state.previous }
    public var locked: Bool {
        get { state.isLocked }
        set { state.isLocked = newValue }
    }
    private let swipe = LoomSwipeBack()
    private var interaction: (active: LoomPage<LoomHost>, previous: LoomPage<LoomHost>)?
    public var onDisplay: ((Screen) -> Void)?

    private var focus = ScreenFocus<AnyObject>()

    public init(root: Screen) {
        state = ScreenNavigation(root: root)
        stage = LoomNavigationStage(frame: .zero)
    }

    public func setRoot(_ screen: Screen) {
        if let root = screens.first, root !== screen { remove(root) }
        insert(screen, at: 0)
    }

    public func insert(_ screen: Screen, at index: Int) {
        state.stack.insert(screen, at: index)
    }

    @discardableResult
    public func remove(_ screen: Screen) -> Bool {
        guard state.stack.remove(screen) else { return false }
        forgetFocus(for: screen)
        return true
    }

    @discardableResult
    public func truncate(to count: Int) -> [Screen] {
        let removed = state.stack.truncate(to: count)
        for screen in removed { forgetFocus(for: screen) }
        return removed
    }

    public func push(_ screen: Screen) {
        insert(screen, at: screens.count)
    }

    @discardableResult
    public func pop() -> Screen? {
        guard let screen = state.stack.pop() else { return nil }
        forgetFocus(for: screen)
        return screen
    }

    @discardableResult
    public func replace(with screen: Screen, above root: Screen) -> [Screen] {
        let removed = state.stack.replace(with: screen, above: root)
        for screen in removed { forgetFocus(for: screen) }
        return removed
    }

    @discardableResult
    public func popToRoot() -> [Screen] { truncate(to: 1) }

    public func beginSwipe<View: LoomHost>(active: LoomPage<View>, previous: LoomPage<View>, distanceThreshold: Bool) {
        locked = true
        stage.swipeBackUsesDistanceThreshold = distanceThreshold
        interaction = (active.hosted, previous.hosted)
        swipe.begin(on: stage, active: active, previous: previous)
    }

    public func trackSwipe(_ delta: CGFloat, geometry: LoomStageGeometry) -> CGFloat {
        guard let pair = interaction else { return 0 }
        return swipe.update(on: stage, delta: delta, geometry: geometry, active: pair.active.view, activeMetrics: pair.active.metrics,
                            previous: pair.previous.view, previousMetrics: pair.previous.metrics)
    }

    public func cancelSwipe(geometry: LoomStageGeometry, duration: CFTimeInterval, curve: CAMediaTimingFunctionName?, animated: Bool) {
        guard let pair = interaction else { return }
        interaction = nil
        locked = false
        let hidden = previous
        swipe.cancel(on: stage, geometry: geometry, active: pair.active.view, activeMetrics: pair.active.metrics,
                     previous: pair.previous.view, previousMetrics: pair.previous.metrics, duration: duration, curve: curve,
                     animated: animated, previousStillHidden: { [weak self, weak hidden] in self?.displayed !== hidden })
    }

    public var interactiveX: CGFloat? { interaction.map { stage.logicalX(of: $0.previous.view) } }

    public func display<View: LoomHost>(_ screen: Screen, page: LoomPage<View>, replacing outgoing: LoomPage<View>?, push: Bool,
                                        geometry: LoomStageGeometry, duration: CFTimeInterval, interactiveX: CGFloat?,
                                        updateHeaders: () -> Void, departed: @escaping () -> Void, arrived: @escaping () -> Void,
                                        cleanup: @escaping () -> Void) {
        let turn = state.begin(screen)
        let commit = {
            self.state.show(turn)
            self.onDisplay?(screen)
        }
        let finish = { [weak self] in
            defer { cleanup() }
            guard let self, self.state.isCurrent(turn) else { return }
            arrived()
            self.state.unlock(after: turn)
        }
        defer {
            if interaction != nil {
                interaction = nil
                swipe.removeUnderlays()
            }
        }
        guard let outgoing else {
            if let view = page.view.appKitView { stage.addSubview(view) }
            commit()
            departed()
            finish()
            updateHeaders()
            return
        }
        let plan = LoomTransitionPlan(isPush: push, geometry: geometry, incoming: page.metrics, outgoing: outgoing.metrics,
                                      outgoingX: stage.logicalX(of: outgoing.view), interactiveX: interactiveX)
        stage.transition(isPush: push, incoming: page, outgoing: outgoing, plan: plan, motion: geometry.motion(base: duration),
                         interactive: interactiveX != nil, commit: commit, updateHeaders: updateHeaders,
                         outgoingFinished: { [weak self] _ in
                             guard let self, self.state.hasLeft(turn) else { return }
                             departed()
                         }, incomingFinished: { _ in finish() })
    }

    public func rememberFocus(for screen: Screen, in page: LoomHost, window: LoomHostWindow) {
        focus.remember(window.focusedHost, for: screen, page: page) { ($0 as? LoomFocusHost)?.isInside(page) == true }
    }

    public func forgetFocus(for screen: Screen) {
        focus.forget(screen)
    }

    @discardableResult
    public func restoreFocus(for screen: Screen, in page: LoomHost, window: LoomHostWindow) -> Bool {
        let view = focus.take(for: screen) {
            guard let view = $0 as? LoomFocusHost else { return false }
            return view.frameWindow === window && !view.isHiddenOrHasHiddenAncestor && view.isInside(page)
        }
        return (view as? LoomFocusHost).map(window.focus) ?? false
    }
}

extension LoomNavigationController {
    public func push(contentsOf pages: [Screen], display: (Screen) -> Void = { _ in }) {
        guard let last = pages.last else { return }
        for page in pages { push(page) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        display(last)
        CATransaction.commit()
    }
}

public struct LoomSectionMotion: Equatable {
    public var duration: CFTimeInterval
    public var timing: CAMediaTimingFunction
    public var shift: CGFloat?

    public init(duration: CFTimeInterval, timing: CAMediaTimingFunction, shift: CGFloat? = nil) {
        self.duration = max(0, duration)
        self.timing = timing
        self.shift = shift.map { max(0, $0) }
    }
}

public final class LoomNavigationStage: LoomStageView {
    private static let positionKey = "position"
    private static let opacityKey = "opacity"
    public static var standardHeaderMotion: LoomSectionMotion { LoomSectionMotion(duration: NavigationLayout.metrics.dimension("header"), timing: CAMediaTimingFunction(name: .init(rawValue: NavigationLayout.metrics.layoutName("headerCurve")))) }
    public static var headerMotion = standardHeaderMotion

    private final class AnimationCompletion: NSObject, CAAnimationDelegate {
        var completion: ((Bool) -> Void)?

        init(_ completion: @escaping (Bool) -> Void) {
            self.completion = completion
        }

        func animationDidStop(_ anim: CAAnimation, finished flag: Bool) {
            completion?(flag)
        }
    }

    public var swipeBackUsesDistanceThreshold = false

    public func prepareTransition(to incoming: LoomHost, from outgoing: LoomHost, isPush: Bool, updateHeaders: () -> Void) -> () -> Void {
        guard let incoming = incoming.appKitView else { return {} }
        let outgoing = outgoing.appKitView
        let layer = incoming.layer
        let detached = layer?.superlayer == nil
        let opacity = layer?.opacity ?? 1
        if detached { layer?.opacity = 0 }
        addSubview(incoming, positioned: isPush ? .above : .below, relativeTo: outgoing?.superview === self ? outgoing : nil)
        updateHeaders()
        if detached { CATransaction.flush() }
        return {
            if detached { layer?.opacity = opacity }
        }
    }

    public struct Header<View> {
        public let view: View
        public let height: CGFloat
        public let realHeight: CGFloat

        public init(view: View, height: CGFloat, realHeight: CGFloat) {
            self.view = view
            self.height = height
            self.realHeight = realHeight
        }
    }

    @discardableResult
    public func layoutHeaders<View: LoomHost>(_ headers: [Header<View>], x: CGFloat, width: CGFloat, place: (View, CGRect) -> Void) -> CGFloat {
        var rows = LoomHeaderRows()
        for header in headers {
            let top = rows.add(height: header.height, realHeight: header.realHeight)
            let view = header.view.appKitView
            let dismissal = view?.layer?.animation(forKey: Self.positionKey)?.delegate as? AnimationCompletion
            dismissal?.completion = nil
            if let view, view.superview !== self {
                addSubview(view)
            }
            place(header.view, CGRect(x: x, y: top, width: width, height: header.realHeight))
            if let dismissal, view?.layer?.animation(forKey: Self.positionKey)?.delegate === dismissal {
                view?.layer?.removeAnimation(forKey: Self.positionKey)
            }
        }
        return rows.overflow
    }

    public static func dismissHeader(_ view: LoomHost, height: CGFloat, animated: Bool) {
        let motion = headerMotion
        guard animated, motion.duration > 0, let layer = view.hostLayer,
              let travel = LoomHeaderRows.dismissal(top: view.frame.minY, height: height) else {
            view.removeFromSuperview()
            return
        }
        let from = layer.position
        let to = CGPoint(x: from.x, y: from.y - travel)
        let animation = CABasicAnimation(keyPath: "position")
        animation.fromValue = NSValue(point: from)
        animation.toValue = NSValue(point: to)
        animation.duration = motion.duration
        animation.timingFunction = motion.timing
        animation.fillMode = .forwards
        animation.isRemovedOnCompletion = false
        animation.delegate = AnimationCompletion { [weak view] _ in
            view?.removeFromSuperview()
        }
        layer.add(animation, forKey: Self.positionKey)
    }

    public func raiseHeaders<View: LoomHost>(_ headers: [Header<View>]) {
        for header in headers {
            if let view = header.view.appKitView { addSubview(view, positioned: .above, relativeTo: nil) }
        }
    }

    public func setPageFrame(_ frame: CGRect, for page: LoomHost, animated: Bool) {
        guard let page = page.appKitView else { return }
        let layer = page.layer
        switch LoomPageFrameChange.step(from: page.frame, to: frame, animated: animated, hasLayer: layer != nil) {
        case .keep:
            return
        case .place:
            layer?.removeAnimation(forKey: "loom.header.position")
            layer?.removeAnimation(forKey: "loom.header.bounds")
            page.frame = frame
        case .animate:
            guard let layer else { return }
            let presentation = layer.presentation() ?? layer
            let y = presentation.position.y
            let bounds = presentation.bounds
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            page.frame = frame
            let change = LoomPageFrameChange(shownY: y, shownBounds: bounds, placedY: layer.position.y, placedBounds: layer.bounds)
            if let y = change.slidesFrom {
                Self.animate(layer, key: "loom.header.position", keyPath: "position.y", from: y, to: layer.position.y, duration: Self.headerMotion.duration, curve: nil, timing: Self.headerMotion.timing)
            }
            if let bounds = change.growsFrom {
                Self.animate(layer, key: "loom.header.bounds", keyPath: "bounds", from: NSValue(rect: bounds), to: NSValue(rect: layer.bounds), duration: Self.headerMotion.duration, curve: nil, timing: Self.headerMotion.timing)
            }
            CATransaction.commit()
        }
    }

    public static var directionDidChange: Notification.Name { LoomInterfaceDirection.didChange }

    public static var rightToLeft: Bool {
        get { LoomInterfaceDirection.isRightToLeft }
        set { LoomInterfaceDirection.isRightToLeft = newValue }
    }

    public static func pageX(_ x: CGFloat, width: CGFloat, in containerWidth: CGFloat) -> CGFloat {
        NavigationLayout.pageX(x, width: width, in: containerWidth, rightToLeft: rightToLeft)
    }

    public static var sectionMotion: LoomSectionMotion?

    public static func retreat(width: CGFloat, fullSlide: Bool) -> CGFloat {
        NavigationLayout.retreat(width: width, fullSlide: fullSlide, shift: sectionMotion?.shift)
    }

    public static func swipePosition(delta: CGFloat, width: CGFloat, activeX: CGFloat, previousX: CGFloat, fullSlide: Bool) -> (position: CGFloat, previous: CGFloat, opacity: Float) {
        NavigationLayout.swipePosition(delta: delta, width: width, activeX: activeX, previousX: previousX, fullSlide: fullSlide)
    }

    public static func move(_ host: LoomHost, to x: CGFloat, duration: CFTimeInterval, animated: Bool = true, curve: CAMediaTimingFunctionName? = nil, timing: CAMediaTimingFunction? = nil, completion: ((Bool) -> Void)? = nil) {
        guard x.isFinite, let view = host.appKitView else {
            completion?(false)
            return
        }
        let origin = view.frame.origin
        let target = CGPoint(x: x, y: origin.y)
        guard let layer = view.layer else {
            view.setFrameOrigin(target)
            completion?(true)
            return
        }
        let change = LoomStageChange(from: Double(origin.x), to: Double(x), running: layer.animation(forKey: positionKey) != nil,
                                     shown: layer.presentation().map { Double($0.frame.minX) }, duration: duration, animated: animated)
        if case .stop = change { layer.removeAnimation(forKey: positionKey) }
        view.setFrameOrigin(target)
        guard case let .run(plan) = change else {
            completion?(true)
            return
        }
        let offset = CGPoint(x: CGFloat(plan.from - plan.to), y: 0)
        animate(layer, key: positionKey, from: NSValue(point: offset), to: NSValue(point: .zero), duration: plan.duration, curve: curve, timing: timing, additive: true, completion: completion)
    }

    public static func fade(_ view: LoomHost, to value: Float, duration: CFTimeInterval, animated: Bool = true, curve: CAMediaTimingFunctionName? = nil, timing: CAMediaTimingFunction? = nil) {
        guard value.isFinite, let layer = view.hostLayer else { return }
        let target = min(1, max(0, value))
        switch LoomStageChange(from: Double(layer.opacity), to: Double(target), running: layer.animation(forKey: opacityKey) != nil,
                               shown: layer.presentation().map { Double($0.opacity) }, duration: duration, animated: animated) {
        case let .run(plan):
            animate(layer, key: opacityKey, from: Float(plan.from), to: Float(plan.to), duration: plan.duration, curve: curve, timing: timing)
        case .stop:
            layer.removeAnimation(forKey: opacityKey)
        case .keep:
            break
        }
        layer.opacity = target
    }

    private static func animate(_ layer: CALayer, key: String, keyPath: String? = nil, from: Any, to: Any, duration: CFTimeInterval, curve: CAMediaTimingFunctionName?, timing: CAMediaTimingFunction? = nil, additive: Bool = false, completion: ((Bool) -> Void)? = nil) {
        let animation: CABasicAnimation
        if let timing = timing ?? curve.map(CAMediaTimingFunction.init(name:)) {
            animation = CABasicAnimation(keyPath: keyPath ?? key)
            animation.duration = duration
            animation.timingFunction = timing
        } else {
            animation = CASpringAnimation.navigation(keyPath: keyPath ?? key, duration: duration)
        }
        animation.fromValue = from
        animation.toValue = to
        animation.fillMode = .forwards
        animation.delegate = completion.map(AnimationCompletion.init)
        animation.isAdditive = additive
        layer.add(animation, forKey: key)
    }
}

extension LoomSwipeTracker {
    public init?(_ event: LoomInputEvent, inverted: Bool) {
        guard let scroll = Scroll(event) else { return nil }
        self.init(scroll, inverted: inverted, rightToLeft: LoomNavigationStage.rightToLeft)
    }

    public func advanced(by event: LoomInputEvent?, inverted: Bool, width: CGFloat, flings: Bool) -> Self? {
        advanced(by: event.flatMap(Scroll.init), inverted: inverted, rightToLeft: LoomNavigationStage.rightToLeft, width: width, flings: flings)
    }
}

extension LoomSwipeTracker.Scroll {
    init?(_ event: LoomInputEvent) {
        guard event.eventKind == .scroll else { return nil }
        self.init(phase: event.eventPhase, deltaX: event.scrollingDeltaX, deltaY: event.scrollingDeltaY, time: event.timestamp)
    }
}

public extension LoomNavigationStage {
    static func installLayoutTokens(_ tokens: [String: Int]) {
        NavigationLayout.install(tokens)
    }
}

public struct LoomPageMotion {
    public var duration: CFTimeInterval
    public var timing: CAMediaTimingFunction?

    public init(duration: CFTimeInterval, timing: CAMediaTimingFunction?) {
        self.duration = duration
        self.timing = timing
    }
}

extension LoomStageGeometry {
    public func motion(base: CFTimeInterval) -> LoomPageMotion {
        if let section = LoomNavigationStage.sectionMotion {
            return LoomPageMotion(duration: section.duration, timing: section.timing)
        }
        return LoomPageMotion(duration: scaled(base), timing: nil)
    }
}

extension LoomTransitionPlan {
    public init(isPush: Bool, geometry: LoomStageGeometry, incoming: LoomPageMetrics, outgoing: LoomPageMetrics, outgoingX: CGFloat, interactiveX: CGFloat?) {
        self.init(isPush: isPush, geometry: geometry, incoming: incoming, outgoing: outgoing, outgoingX: outgoingX,
                  interactiveX: interactiveX, shift: LoomNavigationStage.sectionMotion?.shift)
    }
}

extension LoomNavigationStage {
    public func logicalX(of page: LoomHost) -> CGFloat {
        Self.pageX(page.frame.minX, width: page.frame.width, in: frame.width)
    }

    func place(_ page: LoomHost, at x: CGFloat) {
        page.appKitView?.setFrameOrigin(CGPoint(x: Self.pageX(x, width: page.frame.width, in: frame.width), y: page.frame.minY))
    }

    func slide(_ page: LoomHost, to x: CGFloat, duration: CFTimeInterval, animated: Bool = true, curve: CAMediaTimingFunctionName? = nil, timing: CAMediaTimingFunction? = nil, completion: ((Bool) -> Void)? = nil) {
        Self.move(page, to: Self.pageX(x, width: page.frame.width, in: frame.width), duration: duration, animated: animated, curve: curve, timing: timing, completion: completion)
    }

    func underlay(in page: LoomHost) -> CALayer? {
        guard let host = page.hostLayer else { return nil }
        let underlay = CALayer()
        underlay.frame = CGRect(x: frame.minX, y: -page.frame.minY, width: frame.width, height: frame.height)
        host.insertSublayer(underlay, at: 0)
        return underlay
    }

    public func transition<View: LoomHost>(isPush: Bool, incoming: LoomPage<View>, outgoing: LoomPage<View>, plan: LoomTransitionPlan, motion: LoomPageMotion, interactive: Bool, commit: () -> Void, updateHeaders: () -> Void, outgoingFinished: @escaping (Bool) -> Void, incomingFinished: @escaping (Bool) -> Void) {
        let staging = LoomTransitionStaging(isPush: isPush, interactive: interactive, duration: motion.duration)
        if let opacity = staging.incomingBackdrop { incoming.backdrop.hostLayer?.opacity = opacity }
        if let opacity = staging.outgoingBackdrop { outgoing.backdrop.hostLayer?.opacity = opacity }
        commit()

        let incomingUnderlay = incoming.opaque ? nil : underlay(in: incoming.view)
        let outgoingUnderlay = outgoing.opaque ? nil : underlay(in: outgoing.view)

        let parksBeforeAttach = staging.parksBeforeAttach(isAttached: incoming.view.isPlaced)
        if parksBeforeAttach {
            place(incoming.view, at: plan.incomingFrom)
        }
        let reveal = prepareTransition(to: incoming.view, from: outgoing.view, isPush: isPush, updateHeaders: updateHeaders)

        CATransaction.begin()
        defer {
            reveal()
            CATransaction.commit()
        }
        place(outgoing.view, at: plan.outgoingFrom)
        if !parksBeforeAttach {
            place(incoming.view, at: plan.incomingFrom)
        }

        let fade = staging.fade
        if fade.page == .incoming {
            Self.fade(incoming.backdrop, to: fade.opacity, duration: fade.duration, animated: true, curve: nil, timing: motion.timing)
        }
        slide(outgoing.view, to: plan.outgoingTo, duration: motion.duration, timing: motion.timing, completion: { [weak outgoingUnderlay] finished in
            outgoingUnderlay?.removeFromSuperlayer()
            outgoingFinished(finished)
        })
        slide(incoming.view, to: plan.incomingTo, duration: motion.duration, timing: motion.timing, completion: { [weak incomingUnderlay] finished in
            incomingUnderlay?.removeFromSuperlayer()
            incomingFinished(finished)
        })
        if fade.page == .outgoing {
            Self.fade(outgoing.backdrop, to: fade.opacity, duration: fade.duration, animated: true, curve: nil, timing: motion.timing)
        }
    }
}

public final class LoomSwipeBack {
    private final class Underlay {
        weak var layer: CALayer?

        init(_ layer: CALayer) {
            self.layer = layer
        }
    }

    private var underlays: [Underlay] = []

    public init() {}

    public func removeUnderlays() {
        let views = underlays
        underlays.removeAll()
        for underlay in views {
            underlay.layer?.removeFromSuperlayer()
        }
    }

    public func begin<View: LoomHost>(on stage: LoomNavigationStage, active: LoomPage<View>, previous: LoomPage<View>) {
        if let view = previous.view.appKitView { stage.addSubview(view, positioned: .below, relativeTo: active.view.appKitView) }
        removeUnderlays()
        if !previous.opaque, let underlay = stage.underlay(in: previous.view) {
            underlays.append(Underlay(underlay))
        }
        if !active.opaque, let underlay = stage.underlay(in: active.view) {
            underlays.append(Underlay(underlay))
        }
    }

    public func update(on stage: LoomNavigationStage, delta: CGFloat, geometry: LoomStageGeometry, active: LoomHost, activeMetrics: LoomPageMetrics, previous: LoomHost, previousMetrics: LoomPageMetrics) -> CGFloat {
        let plan = LoomSwipeBackPlan(geometry: geometry, active: activeMetrics, previous: previousMetrics, shift: LoomNavigationStage.sectionMotion?.shift)
        let frame = plan.frame(at: delta)
        stage.place(active, at: frame.activeX)
        stage.place(previous, at: frame.previousX)
        active.hostLayer?.opacity = frame.activeOpacity
        return frame.travelled
    }

    public func cancel(on stage: LoomNavigationStage, geometry: LoomStageGeometry, active: LoomHost, activeMetrics: LoomPageMetrics, previous: LoomHost, previousMetrics: LoomPageMetrics, duration: CFTimeInterval, curve: CAMediaTimingFunctionName?, animated: Bool, previousStillHidden: @escaping () -> Bool) {
        let plan = LoomSwipeBackPlan(geometry: geometry, active: activeMetrics, previous: previousMetrics, shift: LoomNavigationStage.sectionMotion?.shift)
        let motion = geometry.motion(base: duration)
        stage.slide(active, to: plan.activeRestX, duration: motion.duration, animated: animated, curve: curve, timing: motion.timing)
        LoomNavigationStage.fade(active, to: 1, duration: motion.duration / 2, animated: animated, curve: .easeOut, timing: motion.timing)
        stage.slide(previous, to: plan.previousRestX, duration: motion.duration, animated: animated, curve: curve, timing: motion.timing, completion: { [weak self, weak previous] completed in
            if completed {
                self?.removeUnderlays()
            }
            if completed, plan.coversPrevious, previousStillHidden() {
                previous?.removeFromSuperview()
            }
        })
    }
}

extension CASpringAnimation {
    static func navigation(keyPath: String, duration: TimeInterval) -> CASpringAnimation {
        let plan = NavigationLayout.spring(duration: duration)
        let spring = CASpringAnimation(keyPath: keyPath)
        spring.mass = 3
        spring.stiffness = plan.stiffness
        spring.damping = plan.damping
        spring.initialVelocity = 0
        spring.duration = plan.duration
        spring.speed = plan.speed
        spring.timingFunction = CAMediaTimingFunction(name: .init(rawValue: plan.curve))
        return spring
    }
}

extension LoomModalTransition {
    public struct Settings {
        let reduceMotion: () -> Bool
        let durationScale: () -> Double
        let snapshot: (LoomHost) -> CGImage?
        let configureMask: (CAShapeLayer) -> Void
        let prepareViews: ([LoomHost], () -> Void) -> () -> Void
        let makeDelegate: (@escaping (Bool) -> Void) -> CAAnimationDelegate

        public init(reduceMotion: @escaping () -> Bool, durationScale: @escaping () -> Double,
                    snapshot: @escaping (LoomHost) -> CGImage?, configureMask: @escaping (CAShapeLayer) -> Void,
                    prepareViews: @escaping ([LoomHost], () -> Void) -> () -> Void,
                    makeDelegate: @escaping (@escaping (Bool) -> Void) -> CAAnimationDelegate) {
            self.reduceMotion = reduceMotion
            self.durationScale = durationScale
            self.snapshot = snapshot
            self.configureMask = configureMask
            self.prepareViews = prepareViews
            self.makeDelegate = makeDelegate
        }
    }

    @discardableResult
    public static func open(host: LoomHost, realView: LoomHost?, liveContent: LoomHost?, restoreLiveContent: ((LoomHost) -> Void)? = nil, controlImage: CGImage?, modalImage: CGImage?, backgroundColor: CGColor?, borderWidth: CGFloat = 0, borderColor: CGColor? = nil, cornerRadius: CGFloat, controlCornerRadius: CGFloat, controlCorners: CACornerMask = LoomModalTransition.allCorners, from controlRect: CGRect, to modalRect: CGRect, settings: Settings, completion: @escaping () -> Void) -> LoomModalTransition? {
        run(host: host, realView: realView, liveContent: liveContent, restoreLiveContent: restoreLiveContent, controlImage: controlImage, modalImage: modalImage, backgroundColor: backgroundColor, borderWidth: borderWidth, borderColor: borderColor, cornerRadius: cornerRadius, controlCornerRadius: controlCornerRadius, controlCorners: controlCorners, control: controlRect, modal: modalRect, opening: true, settings: settings, completion: completion)
    }

    @discardableResult
    public static func close(host: LoomHost, realView: LoomHost?, liveContent: LoomHost?, restoreLiveContent: ((LoomHost) -> Void)? = nil, controlImage: CGImage?, modalImage: CGImage?, backgroundColor: CGColor?, borderWidth: CGFloat = 0, borderColor: CGColor? = nil, cornerRadius: CGFloat, controlCornerRadius: CGFloat, controlCorners: CACornerMask = LoomModalTransition.allCorners, to controlRect: CGRect, from modalRect: CGRect, liveControl: (layer: CALayer, host: LoomHost)? = nil, startingFrame: CGRect? = nil, settings: Settings, completion: @escaping () -> Void) -> LoomModalTransition? {
        run(host: host, realView: realView, liveContent: liveContent, restoreLiveContent: restoreLiveContent, controlImage: controlImage, modalImage: modalImage, backgroundColor: backgroundColor, borderWidth: borderWidth, borderColor: borderColor, cornerRadius: cornerRadius, controlCornerRadius: controlCornerRadius, controlCorners: controlCorners, control: controlRect, modal: modalRect, opening: false, liveControl: liveControl, startingFrame: startingFrame, settings: settings, completion: completion)
    }

    private static func run(host: LoomHost, realView: LoomHost?, liveContent: LoomHost?, restoreLiveContent: ((LoomHost) -> Void)?, controlImage: CGImage?, modalImage: CGImage?, backgroundColor: CGColor?, borderWidth: CGFloat, borderColor: CGColor?, cornerRadius: CGFloat, controlCornerRadius: CGFloat, controlCorners: CACornerMask, control: CGRect, modal: CGRect, opening: Bool, liveControl: (layer: CALayer, host: LoomHost)? = nil, startingFrame: CGRect? = nil, settings: Settings, completion: @escaping () -> Void) -> LoomModalTransition? {
        let content = liveContent.flatMap { ModalMorphRun.movesContent(of: $0.frame.size) ? $0 : nil }
        let image = content == nil ? modalImage ?? realView.flatMap(settings.snapshot) : nil
        guard ModalMorphRun.canStart(reducesMotion: settings.reduceMotion(), hasContent: content != nil || image != nil, control: control, modal: modal),
              let views = ModalMorphViews(host: host, modal: modal, realView: realView, content: content, restore: restoreLiveContent, landing: liveControl?.host) else {
            completion()
            return nil
        }
        let skin = Skin(contents: image, controlImage: controlImage, backgroundColor: backgroundColor, borderWidth: borderWidth, borderColor: borderColor, cornerRadius: cornerRadius, controlCornerRadius: controlCornerRadius, controlCorners: controlCorners)
        let transition = LoomModalTransition(views, skin: skin, control: control, opening: opening, landingLayer: liveControl?.layer, settings: settings, completion: completion)
        transition.start(to: modal, from: startingFrame)
        return transition
    }

    public static func displayedBounds(_ view: LoomHost) -> CGRect {
        let bounds = view.bounds
        guard let layer = view.hostLayer else {
            return bounds
        }
        let transform = (layer.presentation() ?? layer).transform
        guard CATransform3DIsAffine(transform) else {
            return bounds
        }
        return ModalMotion.displayedBounds(bounds, layerSize: layer.bounds.size, anchor: layer.anchorPoint, transform: CATransform3DGetAffineTransform(transform))
    }
}

final class ModalMorphViews {
    private struct Home {
        let parent: LoomHost?
        var frame: CGRect
        let unpin: () -> Void
    }

    let bubble: CALayer
    let shadow: CALayer
    let scale: CGFloat
    private let host: LoomHost
    private let bubbleView: LoomHost
    private let shadowView: LoomHost
    private weak var realView: LoomHost?
    private var content: LoomHost?
    private var restore: ((LoomHost) -> Void)?
    private let landing: LoomHost?
    private var home: Home?

    init?(host: LoomHost, modal: CGRect, realView: LoomHost?, content: LoomHost?, restore: ((LoomHost) -> Void)?, landing: LoomHost?) {
        guard let bubble = LoomLayerHost.make(frame: modal), let shadow = LoomLayerHost.make(frame: modal) else { return nil }
        (bubbleView, self.bubble) = bubble
        (shadowView, self.shadow) = shadow
        self.shadow.shadowColor = CGColor(gray: 0, alpha: 1)
        self.host = host
        self.realView = realView
        self.content = content
        self.restore = restore
        self.landing = landing
        scale = host.owningWindow?.backingScaleFactor ?? 2
    }

    var hostLayer: CALayer? { host.hostLayer }
    var contentLayer: CALayer? { content?.hostLayer }
    var contentSize: CGSize? { content?.frame.size }

    func attach(_ control: CALayer, prepare: (([LoomHost], () -> Void) -> () -> Void)?) -> () -> Void {
        let attach = {
            self.host.addHost(self.shadowView)
            self.host.addHost(self.bubbleView)
            self.bubble.addSublayer(control)
        }
        if let prepare { return prepare([shadowView, bubbleView], attach) }
        attach()
        return {}
    }

    func holdContent(_ size: CGSize) {
        guard let content else { return }
        home = Home(parent: content.parentHost, frame: content.frame, unpin: content.pinSize())
        content.frame = CGRect(origin: .zero, size: size)
        bubbleView.addHost(content)
    }

    func resize(to modal: CGRect, contentSize: CGSize) {
        bubbleView.frame = modal
        shadowView.frame = modal
        guard let content else { return }
        content.frame = CGRect(origin: .zero, size: contentSize)
        home?.frame.size = contentSize
        content.layoutNow()
    }

    func returnContent() {
        guard let content, let home else { return }
        home.unpin()
        content.frame = home.frame
        if let restore { restore(content) } else { home.parent?.addHost(content) }
        self.content = nil
        self.home = nil
        restore = nil
    }

    func landing(of control: CGRect) -> ModalMorphLanding? {
        landing.map { ModalMorphLanding(frame: $0.rect(control, from: host), viewport: $0.visibleBounds) }
    }

    func landingPoint(_ center: CGPoint) -> CGPoint { landing?.point(center, from: host) ?? center }

    func hideModal() { realView?.isHidden = true }

    func showModal() { realView?.isHidden = false }

    func remove() {
        bubbleView.removeFromSuperview()
        shadowView.removeFromSuperview()
    }
}
