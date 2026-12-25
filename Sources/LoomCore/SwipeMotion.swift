import LoomGeometry
import Foundation

public enum LoomSwipeStart {
    public static func isSideways(dx: Double, dy: Double) -> Bool { dy == 0 && dx != 0 }
}

public struct LoomSwipeSpring {
    public var value: Double = 0
    public var velocity: Double = 0
    public var target: Double = 0
    public var response: Double = 0.5
    public var damping: Double = 1

    public var isAtRest: Bool { abs(value - target) < 0.001 && abs(velocity) < 0.01 }

    public mutating func snap(to value: Double) {
        self.value = value
        target = value
        velocity = 0
    }

    public mutating func advance(by dt: Double) {
        guard dt > 0, dt.isFinite else { return }
        if isAtRest { snap(to: target); return }
        let w = 2 * Double.pi / max(0.01, response)
        let z = max(0.01, damping)
        let y = value - target, v = velocity
        if abs(z - 1) < 0.00001 {
            let e = exp(-w * dt), k = v + w * y
            value = target + (y + k * dt) * e
            velocity = (v - w * k * dt) * e
        } else if z < 1 {
            let a = w * z, b = w * sqrt(1 - z * z)
            let e = exp(-a * dt), c = cos(b * dt), s = sin(b * dt)
            value = target + e * (y * c + (v + a * y) / b * s)
            velocity = e * (v * c - (a * v + w * w * y) / b * s)
        } else {
            let q = sqrt(z * z - 1), r1 = -w * (z - q), r2 = -w * (z + q)
            let a = (v - r2 * y) / (r1 - r2), b = y - a
            let e1 = exp(r1 * dt), e2 = exp(r2 * dt)
            value = target + a * e1 + b * e2
            velocity = a * r1 * e1 + b * r2 * e2
        }
    }
}

public struct LoomSwipeParameters {
    public var width: Double = 0
    public var buttonWidth: Double = 50
    public var spacing: Double = 10
    public var edgeInset: Double = 10
    public var sideInset: Double = 0
    public var count: Int = 0
    public var isDestructive = false
    public var displayScale: Double = 2

    public init(width: Double = 0, buttonWidth: Double = 50, spacing: Double = 10, edgeInset: Double = 10, sideInset: Double = 0, count: Int = 0, isDestructive: Bool = false, displayScale: Double = 2) {
        (self.width, self.buttonWidth, self.spacing, self.edgeInset) = (width, buttonWidth, spacing, edgeInset)
        (self.sideInset, self.count, self.isDestructive, self.displayScale) = (sideInset, count, isDestructive, displayScale)
    }

    public var openDistance: Double {
        count == 0 ? 0 : sideInset + 2 * edgeInset + Double(count) * buttonWidth + Double(count - 1) * spacing
    }

    public var confirmationDistance: Double {
        let distance = isDestructive ? max(openDistance, width - 29) : min(width, max(openDistance + 20, width * 0.525))
        let scale = max(1, displayScale)
        return (distance * scale).rounded() / scale
    }

    public var armedDistance: Double { isDestructive ? confirmationDistance : max(confirmationDistance, width * 0.75) }

    public var edgeZone: Double { width >= 414 ? 90 : (width == 375 ? 75 : 50) }

    public func edgeFraction(velocity: Double) -> Double {
        min(width >= 414 ? 0.75 : 0.8, max(width >= 414 ? 0.5 : 0.66, abs(velocity) / 2500))
    }

    public func resisted(_ distance: Double, inverse: Bool = false) -> Double {
        let exponent = inverse ? 1 / 0.7 : 0.7
        if distance < 0 { return -pow(-distance, exponent) }
        if distance > confirmationDistance { return confirmationDistance + pow(distance - confirmationDistance, exponent) }
        return distance
    }
}

public struct LoomSwipeGeometry {
    public var center: Double
    public var width: Double
    public var scale: Double
    public var opacity: Double

    public static func calculate(reveal: Double, expansion: Double, parameters p: LoomSwipeParameters) -> [LoomSwipeGeometry] {
        (0..<p.count).map { at($0, reveal: reveal, expansion: expansion, parameters: p) }
    }

    public static func at(_ index: Int, reveal: Double, expansion: Double, parameters p: LoomSwipeParameters) -> LoomSwipeGeometry {
        let distance = max(0, reveal)
        let consolidation = p.isDestructive ? 0 : min(1, max(0, expansion))
        do {
            let outside = p.sideInset + p.edgeInset + Double(index) * (p.buttonWidth + p.spacing)
            let end = outside + p.buttonWidth + p.edgeInset
            let start = end - p.buttonWidth + 2 * p.spacing
            var scale = min(1, max(0, (distance - start) / max(1, end - start)))
            var opacity = scale
            var width = p.buttonWidth
            var center = outside + width / 2
            if index == 0 {
                let stretchedWidth = width + max(0, distance - p.openDistance)
                let expandedWidth = max(width, distance - p.sideInset - 2 * p.edgeInset)
                width = stretchedWidth + (expandedWidth - stretchedWidth) * consolidation
                center = p.sideInset + p.edgeInset + width / 2
            }
            if distance > p.openDistance + 0.001 {
                if index == 0 {
                    scale = 1
                    opacity = 1
                } else {
                    center += distance - p.openDistance
                    scale = 1 - consolidation
                    opacity = (1 - min(1, distance / max(1, p.confirmationDistance)) * 0.7) * (1 - consolidation)
                }
            }
            return LoomSwipeGeometry(center: center, width: width, scale: scale, opacity: opacity < 0.01 ? 0 : opacity)
        }
    }
}

public struct LoomSwipeMotion {
    public enum State: Equatable {
        case closed
        case dragging
        case settling(open: Bool)
        case open
        case filling
    }

    public var parameters = LoomSwipeParameters()
    public private(set) var state: State = .closed
    public private(set) var isArmed = false
    public private(set) var body = LoomSwipeSpring()
    public private(set) var surface = LoomSwipeSpring(response: 0.66, damping: 0.95)
    public private(set) var surfaceOpacity = LoomSwipeSpring(response: 0.66, damping: 0.95)
    public private(set) var expansion = LoomSwipeSpring()
    public private(set) var scales: [LoomSwipeSpring] = []
    public private(set) var opacities: [LoomSwipeSpring] = []
    private var initial = 0.0
    private var confirmationAdjustment = 0.0
    private var gestureOriginAdjustment = 0.0
    private var continuingSpring = false
    private var lastFingerTarget: Double?

    public init() {}

    public var isAtRest: Bool {
        body.isAtRest && surface.isAtRest && surfaceOpacity.isAtRest && expansion.isAtRest && scales.allSatisfy(\.isAtRest) && opacities.allSatisfy(\.isAtRest)
    }
    public var wantsOpen: Bool { state == .dragging || body.target > 0 }
    public var isExpanded: Bool { isArmed || state == .filling }

    public mutating func configure(_ parameters: LoomSwipeParameters) {
        self.parameters = parameters
        if scales.count != parameters.count {
            scales = Array(repeating: LoomSwipeSpring(response: 0.5, damping: 0.7), count: parameters.count)
            opacities = Array(repeating: LoomSwipeSpring(), count: parameters.count)
        }
        retargetButtons()
    }

    public mutating func begin(highlightAlpha: Double = 0) {
        let settling: Bool
        if case .settling = state {
            settling = abs(body.value - body.target) > 0.5 || abs(body.velocity) > 5
        } else {
            settling = false
        }
        continuingSpring = settling
        let advance = state == .filling ? 0 : parameters.armedDistance - parameters.confirmationDistance
        let trackingPosition = body.value - advance * expansion.value
        let trackingTarget = body.target - advance * expansion.target
        initial = parameters.resisted(trackingPosition, inverse: true)
        gestureOriginAdjustment = settling ? parameters.resisted(trackingTarget, inverse: true) - initial : 0
        confirmationAdjustment = 0
        lastFingerTarget = nil
        isArmed = false
        state = .dragging
        surface.target = 1
        if highlightAlpha > surfaceOpacity.value { surfaceOpacity.snap(to: highlightAlpha) }
        surfaceOpacity.target = 1
    }

    public mutating func change(translation: Double, velocity: Double, distanceFromCommitEdge: Double, reduceMotion: Bool = false) {
        guard state == .dragging else { return }
        var proposed = initial + translation + gestureOriginAdjustment + confirmationAdjustment
        let confirmation = parameters.confirmationDistance
        var armed = proposed >= confirmation
        if !armed && proposed > confirmation * parameters.edgeFraction(velocity: velocity) && distanceFromCommitEdge < parameters.edgeZone {
            armed = true
            if confirmationAdjustment == 0 {
                confirmationAdjustment = confirmation - proposed
                proposed = confirmation
            }
        }
        isArmed = armed
        if armed && !reduceMotion { continuingSpring = true }
        let fingerTarget = parameters.resisted(proposed)
        let target = fingerTarget + (armed ? parameters.armedDistance - confirmation : 0)
        if (armed || continuingSpring) && !reduceMotion {
            if let lastFingerTarget = lastFingerTarget { body.value += fingerTarget - lastFingerTarget }
            body.target = target
        } else {
            body.snap(to: target)
        }
        lastFingerTarget = fingerTarget
        retargetButtons()
        if reduceMotion { snapToTargets() }
    }

    @discardableResult public mutating func end(translation: Double, velocity: Double, cancelled: Bool, animated: Bool = true) -> Bool {
        guard state == .dragging else { return false }
        let commit = !cancelled && isArmed
        let open = commit || (abs(velocity) > 50 ? velocity > 50 : initial + translation + gestureOriginAdjustment > parameters.openDistance / 2)
        settle(to: open ? parameters.openDistance : 0, velocity: velocity, animated: animated)
        return commit
    }

    public mutating func settle(to target: Double, velocity: Double, animated: Bool, filling: Bool = false) {
        state = filling ? .filling : .settling(open: target > 0)
        isArmed = false
        continuingSpring = false
        body.target = target
        body.velocity = Self.transferredVelocity(velocity, position: body.value, target: target)
        surface.target = target > 0 ? 1 : 0
        surfaceOpacity.target = surface.target
        retargetButtons()
        if !animated { snapToTargets(); didSettle() }
    }

    public static func transferredVelocity(_ velocity: Double, position: Double, target: Double) -> Double {
        let remaining = target - position
        guard abs(remaining) > 0.000001 else { return 0 }
        return min(100, max(0, velocity / remaining)) * remaining
    }

    private mutating func retargetButtons() {
        expansion.target = isExpanded ? 1 : 0
        for i in scales.indices {
            let g = LoomSwipeGeometry.at(i, reveal: body.target, expansion: expansion.target, parameters: parameters)
            scales[i].target = g.scale
            opacities[i].target = g.opacity
            opacities[i].response = state == .dragging ? 0.25 : 0.5
        }
    }

    public mutating func snapToTargets() {
        body.snap(to: body.target)
        surface.snap(to: surface.target)
        surfaceOpacity.snap(to: surfaceOpacity.target)
        expansion.snap(to: expansion.target)
        for i in scales.indices {
            scales[i].snap(to: scales[i].target)
            opacities[i].snap(to: opacities[i].target)
        }
    }

    public mutating func advance(by dt: Double) {
        if state != .dragging || isArmed || continuingSpring { body.advance(by: dt) }
        surface.advance(by: dt)
        surfaceOpacity.advance(by: dt)
        retargetButtons()
        expansion.advance(by: dt)
        for i in scales.indices {
            scales[i].advance(by: dt)
            opacities[i].advance(by: dt)
        }
        if isAtRest { snapToTargets(); didSettle() }
    }

    private mutating func didSettle() {
        if case let .settling(open) = state { state = open ? .open : .closed }
    }

    public mutating func reset() {
        let parameters = self.parameters
        self = Self()
        configure(parameters)
    }
}

public struct LoomSwipeMetrics {
    public var scale: CGFloat
    public var shapeSize: CGSize
    public var slotWidth: CGFloat
    public var titleWidth: CGFloat
    public var iconMaxSide: CGFloat
    public var cornerRadius: CGFloat
    public var expandedIconInset: CGFloat
    public var spacing: CGFloat
    public var edgeInset: CGFloat

    public var titleSpacing: CGFloat { 4 * scale }
    public var titleGap: CGFloat { 6 * scale }
    public var iconlessTitleExpandedHorizontalPadding: CGFloat { 8 * scale }

    public static func metrics(for height: CGFloat, hasVisualIcons: Bool, scale: CGFloat, titleLineHeight: CGFloat) -> LoomSwipeMetrics {
        let side = 50 * scale
        if height < side + 4 * scale + titleLineHeight || !hasVisualIcons {
            return LoomSwipeMetrics(scale: scale, shapeSize: CGSize(width: 60 * scale, height: 32 * scale), slotWidth: 70 * scale, titleWidth: 70 * scale, iconMaxSide: 24 * scale, cornerRadius: 16 * scale, expandedIconInset: 16 * scale, spacing: 10 * scale, edgeInset: 10 * scale)
        }
        return LoomSwipeMetrics(scale: scale, shapeSize: CGSize(width: side, height: side), slotWidth: 60 * scale, titleWidth: 60 * scale, iconMaxSide: 40 * scale, cornerRadius: 25 * scale, expandedIconInset: 20 * scale, spacing: 10 * scale, edgeInset: 10 * scale)
    }

    public static func fitting(height: CGFloat, buttons: [LoomSwipeLayout.Button], pills: Bool, titleLineHeight: CGFloat) -> LoomSwipeMetrics {
        let hasIcons = buttons.contains { $0.icon != nil }
        let base = metrics(for: height, hasVisualIcons: hasIcons, scale: 0.8, titleLineHeight: titleLineHeight)
        return hasIcons && !pills
            ? base.withTitleWidths(buttons.map(\.titleSize.width))
            : base.withGroupTitleWidth(buttons.reduce(0) { max($0, $1.titleSize.width + ($1.icon == nil ? 8 * 0.8 : 0)) })
    }

    public func withTitleWidths(_ widths: [CGFloat]) -> LoomSwipeMetrics {
        guard let first = widths.first, let last = widths.last else { return self }
        var stride = shapeSize.width + spacing
        for i in 0 ..< widths.count - 1 { stride = max(stride, ceil((widths[i] + widths[i + 1]) / 2 + titleGap)) }
        var r = self
        r.spacing = stride - shapeSize.width
        r.edgeInset = max(edgeInset, ceil((max(first, last) - shapeSize.width) / 2 + titleGap / 2))
        return r
    }

    public func withGroupTitleWidth(_ maxTitleWidth: CGFloat) -> LoomSwipeMetrics {
        if maxTitleWidth <= shapeSize.width - iconlessTitleExpandedHorizontalPadding { return self }
        let w = ceil(maxTitleWidth + iconlessTitleExpandedHorizontalPadding)
        var r = self
        r.slotWidth = w + (slotWidth - shapeSize.width)
        r.titleWidth = max(titleWidth, w - iconlessTitleExpandedHorizontalPadding)
        r.shapeSize = CGSize(width: w, height: shapeSize.height)
        return r
    }
}

public struct LoomSwipeButtonFrame {
    public var slot: CGRect
    public var opacity: CGFloat
    public var scale: CGFloat
    public var background: CGRect
    public var radius: CGFloat
    public var icon: CGRect
    public var title: CGRect
    public var titleOpacity: CGFloat
}

public struct LoomSwipeFrame {
    public var offset: CGFloat
    public var strip: CGRect
    public var buttons: [LoomSwipeButtonFrame]
    public var surfaceOpacity: CGFloat
}

public struct LoomSwipeLayout {
    public typealias Header = (offset: CGFloat, strip: CGRect, distance: CGFloat, surfaceOpacity: CGFloat)

    public struct Icon {
        public var size: CGSize
        public var offset: CGFloat
        public var fits: Bool

        public init(size: CGSize, offset: CGFloat = 0, fits: Bool = true) {
            self.size = size
            self.offset = offset
            self.fits = fits
        }
    }

    public struct Button {
        public var titleSize: CGSize
        public var icon: Icon?

        public init(titleSize: CGSize, icon: Icon?) {
            self.titleSize = titleSize
            self.icon = icon
        }
    }

    public let metrics: LoomSwipeMetrics
    public let buttons: [Button]
    public let direction: CGFloat
    public let size: CGSize
    public let scale: CGFloat

    public init(metrics: LoomSwipeMetrics, buttons: [Button], direction: CGFloat, size: CGSize, scale: CGFloat) {
        self.metrics = metrics
        self.buttons = buttons
        self.direction = direction
        self.size = size
        self.scale = scale
    }

    public func parameters(isDestructive: Bool) -> LoomSwipeParameters {
        LoomSwipeParameters(width: Double(size.width), buttonWidth: Double(metrics.shapeSize.width), spacing: Double(metrics.spacing), edgeInset: Double(metrics.edgeInset), sideInset: 0, count: buttons.count, isDestructive: isDestructive, displayScale: Double(scale))
    }

    public func header(_ m: LoomSwipeMotion) -> Header {
        let s = scale
        let value = (CGFloat(m.body.value) * s).rounded() / s
        let distance = max(0, value)
        let strip = direction > 0 ? CGRect(x: 0, y: 0, width: distance, height: size.height) : CGRect(x: size.width - distance, y: 0, width: distance, height: size.height)
        return (direction * value, strip, distance, CGFloat(min(1, max(0, m.surfaceOpacity.value))))
    }

    public func buttonFrame(_ m: LoomSwipeMotion, _ index: Int, distance: CGFloat) -> LoomSwipeButtonFrame {
        let s = scale
        let isLeft = direction > 0
        let order = isLeft ? index : buttons.count - 1 - index
        guard order < m.parameters.count, order < m.scales.count else {
            return LoomSwipeButtonFrame(slot: .zero, opacity: 0, scale: 0, background: .zero, radius: 0, icon: .zero, title: .zero, titleOpacity: 0)
        }
        let g = LoomSwipeGeometry.at(order, reveal: m.body.value, expansion: m.expansion.value, parameters: m.parameters)
        let isPrimary = order == 0
        let stretched = isPrimary && g.width > Double(metrics.shapeSize.width) + 0.001
        let center = isLeft ? CGFloat(g.center) : distance - CGFloat(g.center)
        let viewWidth = ((stretched ? CGFloat(g.width) : metrics.slotWidth) * s).rounded() / s
        let slot = CGRect(x: ((center - viewWidth / 2) * s).rounded() / s, y: 0, width: viewWidth, height: size.height)
        let expanded = isPrimary ? CGFloat(min(1, max(0, m.expansion.value))) : 0
        return place(buttons[index], slot: slot, isLeft: isLeft, isPrimary: isPrimary, expanded: expanded, stretched: stretched, scale: CGFloat(m.scales[order].value), opacity: CGFloat(m.opacities[order].value))
    }

    public func frame(_ m: LoomSwipeMotion) -> LoomSwipeFrame {
        let h = header(m)
        return LoomSwipeFrame(offset: h.offset, strip: h.strip, buttons: buttons.indices.map { buttonFrame(m, $0, distance: h.distance) }, surfaceOpacity: h.surfaceOpacity)
    }

    private func floorPx(_ v: CGFloat) -> CGFloat { floor(v * scale) / scale }

    private func place(_ b: Button, slot: CGRect, isLeft: Bool, isPrimary: Bool, expanded: CGFloat, stretched: Bool, scale motionScale: CGFloat, opacity motionOpacity: CGFloat) -> LoomSwipeButtonFrame {
        let bounds = CGRect(origin: .zero, size: slot.size)
        let m = metrics
        let pill = m.shapeSize
        let titleSize = b.titleSize
        let inside = b.icon == nil
        let shapeY = inside ? floorPx((bounds.height - pill.height) / 2) : floorPx((bounds.height - (pill.height + m.titleSpacing + titleSize.height)) / 2)
        let shapeX = stretched ? (isLeft ? 0 : bounds.width - pill.width) : floorPx((m.slotWidth - pill.width) / 2)
        let shape = CGRect(x: shapeX, y: shapeY, width: pill.width, height: pill.height)
        let background = stretched ? CGRect(x: 0, y: shapeY, width: bounds.width, height: pill.height) : shape
        let contentScale = max(0.0001, motionScale)
        let contentOpacity = max(0, min(1, motionOpacity))
        let centered = isPrimary ? background.midX : shape.midX
        var iconX = centered
        if isPrimary && expanded > 0 {
            let target = isLeft ? background.maxX - m.cornerRadius : background.minX + m.cornerRadius
            iconX = centered + (target - centered) * expanded
        }
        var icon = CGRect.zero
        if let art = b.icon {
            var fitted = art.size
            let maxSide = max(fitted.width, fitted.height)
            if art.fits, maxSide > m.iconMaxSide {
                let k = m.iconMaxSide / maxSide
                fitted = CGSize(width: floorPx(fitted.width * k), height: floorPx(fitted.height * k))
            }
            icon = CGRect(x: floorPx(iconX - fitted.width / 2), y: floorPx(background.midY - fitted.height / 2) + art.offset,
                          width: fitted.width, height: fitted.height).offsetBy(dx: -background.minX, dy: -background.minY)
        }
        let titleOpacity: CGFloat = isPrimary && !inside ? 1 - expanded : 1
        let title: CGRect
        if inside {
            var titleX = background.midX
            if isPrimary && expanded > 0 {
                let inset = max(m.expandedIconInset, titleSize.width / 2 + m.iconlessTitleExpandedHorizontalPadding)
                let target = isLeft ? background.maxX - inset : background.minX + inset
                titleX = background.midX + (target - background.midX) * expanded
            }
            title = CGRect(x: floorPx(titleX - titleSize.width / 2), y: floorPx(background.midY - titleSize.height / 2), width: titleSize.width, height: titleSize.height)
        } else {
            title = CGRect(x: floorPx(iconX - titleSize.width / 2), y: floorPx(shape.maxY + m.titleSpacing), width: titleSize.width, height: titleSize.height)
        }
        return LoomSwipeButtonFrame(slot: slot, opacity: contentOpacity, scale: contentScale, background: background, radius: m.cornerRadius, icon: icon, title: title, titleOpacity: titleOpacity)
    }
}

public extension LoomSwipeMotion {
    static func playsIcon(scale: Double, opacity: Double, playing: Bool) -> Bool { min(scale, opacity) >= 0.1 || playing && scale > 0.01 }

    func playsIcon(_ index: Int, in layout: LoomSwipeLayout, playing: Bool) -> Bool {
        let order = layout.direction > 0 ? index : layout.buttons.count - 1 - index
        return Self.playsIcon(scale: scales[order].value, opacity: opacities[order].value, playing: playing)
    }
}
