import Foundation
import LoomCore

protocol LoomPostponableImage: AnyObject {
    associatedtype Key
    var postponed: (key: Key, resized: Bool)? { get set }
    var showsPicture: Bool { get }
    var shrinks: Bool { get }
    var isReady: Bool { get }
}

final class LoomPostponedImages<Image: LoomPostponableImage> {
    static var glance: Double { 0.1 }
    static var group: Int { 16 }

    private let pause: Double
    private var waiting: [Image] = []
    private var passing: [Image] = []
    private var looksAgain = false
    private var lastResize = -Double.infinity
    private var lastShrink = -Double.infinity
    private var isScheduled = false

    init(pause: Double) {
        self.pause = pause
    }

    var isEmpty: Bool { waiting.isEmpty && passing.isEmpty }

    func resizes(at now: Double) -> Bool { now - lastResize < pause }

    func add(_ image: Image) {
        waiting.append(image)
    }

    func load(margin: CGFloat, clock: () -> Double, passes: ((Image) -> Bool)? = nil, touched: Bool = false, isNear: (Image, CGFloat) -> Bool, load: (Image) -> Void) -> Double? {
        let limit = passes != nil || touched && !looksAgain ? Self.group : .max
        if passes == nil || looksAgain {
            waiting += passing
            passing = []
            looksAgain = false
        }
        var images: [Image] = []
        swap(&images, &waiting)
        var distant: [(image: Image, key: Image.Key)] = [], shrinking = distant, hurrying = distant
        var later: [Image] = [], asked = 0
        for image in images {
            guard let postponed = image.postponed else { continue }
            let isEmpty = !image.showsPicture, isReady = isEmpty && limit < .max && image.isReady
            if asked >= limit, isEmpty, !isReady {
                later.append(image)
                continue
            }
            let shrinks = image.showsPicture && image.shrinks
            image.postponed = nil
            if isEmpty, !isReady, passes?(image) == true {
                hurrying.append((image, postponed.key))
            } else if isNear(image, image.showsPicture ? 0 : margin) {
                if shrinks, postponed.resized { lastShrink = clock() }
                if shrinks, clock() - lastShrink < pause {
                    shrinking.append((image, postponed.key))
                } else {
                    load(image)
                    if !isReady { asked += 1 }
                }
            } else {
                if postponed.resized { lastResize = clock() }
                distant.append((image, postponed.key))
                if !isReady, !resizes(at: clock()) { asked += 1 }
            }
        }
        if !resizes(at: clock()) {
            for (image, _) in distant { load(image) }
            distant = []
        }
        for (image, key) in hurrying {
            image.postponed = (key, resized: false)
            passing.append(image)
        }
        waiting += later
        guard !distant.isEmpty || !shrinking.isEmpty || !later.isEmpty || !passing.isEmpty else { return nil }
        for (image, key) in distant + shrinking {
            image.postponed = (key, resized: false)
            waiting.append(image)
        }
        return schedule(clock: clock)
    }

    func wake(clock: () -> Double) -> Double? {
        isScheduled = false
        looksAgain = true
        return clock() - max(lastResize, lastShrink) < pause ? schedule(clock: clock) : nil
    }

    private func schedule(clock: () -> Double) -> Double? {
        guard !isScheduled else { return nil }
        isScheduled = true
        return max(waiting.isEmpty ? Self.glance : 0.01, max(lastResize, lastShrink) + pause - clock())
    }
}

enum LoomImageVisibility {
    static func isNear<Layer: AnyObject>(_ image: Layer, root: Layer, margin: CGFloat, parent: (Layer) -> Layer?,
                                         placement: (_ inner: Layer, _ outer: Layer) -> (window: CGRect, frame: CGRect)?) -> Bool {
        var inner = image
        var outer = parent(image)
        while let layer = outer {
            if let (window, frame) = placement(inner, layer) {
                guard frame.intersects(window.insetBy(dx: -margin, dy: -margin)) else { return false }
                inner = layer
            }
            outer = layer === root ? nil : parent(layer)
        }
        return true
    }

    static func isVisible(_ frame: CGRect, of image: Element, in bounds: CGRect, clip: (Element) -> CGRect?) -> Bool {
        var viewport = bounds
        var parent = image.layoutParent
        while frame.intersects(viewport) {
            guard let ancestor = parent else { return true }
            if ancestor.kind.isScroll, let clip = clip(ancestor) { viewport = viewport.intersection(clip) }
            parent = ancestor.layoutParent
        }
        return false
    }
}
