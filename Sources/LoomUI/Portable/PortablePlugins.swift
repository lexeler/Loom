#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomGeometry

public typealias LoomPluginTransform = CATransform3D

public enum LoomPluginLayerPose {
    public static let identity = LoomTransform3D.identity

    public static func scale(x: CGFloat, y: CGFloat, movedBy offset: CGPoint = .zero) -> LoomTransform3D {
        LoomTransform3D.identity.scaledBy(x: x, y: y, z: 1).concatenating(.identity.translatedBy(x: offset.x, y: offset.y, z: 0))
    }

    public static func isIdentity(_ transform: LoomTransform3D) -> Bool { transform.isIdentity }
}

extension LoomTransform3D {
    var isFiniteMatrix: Bool {
        [m11, m12, m13, m14, m21, m22, m23, m24, m31, m32, m33, m34, m41, m42, m43, m44].allSatisfy(\.isFinite)
    }
}

enum LoomPluginPoseRule {
    static func pose(of element: Element, transformers: [LoomViewPlugin], hitters: [LoomViewPlugin]) -> LoomPluginPose? {
        func combined(_ plugins: [LoomViewPlugin], _ transform: (LoomViewPlugin) -> LoomTransform3D?) -> (CGAffineTransform, Bool)? {
            var total: LoomTransform3D?, owns = false
            for plugin in plugins {
                guard let t = transform(plugin), t.isFiniteMatrix else { continue }
                total = total.map { $0.concatenating(t) } ?? t
                owns = owns || plugin.ownsPose
            }
            return total.map { (CGAffineTransform(a: $0.m11, b: $0.m12, c: $0.m21, d: $0.m22, tx: $0.m41, ty: $0.m42), owns) }
        }
        let visual = combined(transformers) { $0.transform(for: element) }, hit = combined(hitters) { $0.hitTransform(for: element) }
        guard visual != nil || hit != nil else { return nil }
        return LoomPluginPose(transform: visual?.0, ownsTransform: visual?.1 ?? false, hit: hit?.0, ownsHit: hit?.1 ?? false)
    }

    static func ordered(_ plugins: [LoomViewPlugin], needing need: LoomPluginNeeds) -> [LoomViewPlugin] {
        plugins.enumerated().filter { $0.element.needs.contains(need) }
            .sorted { ($0.element.transformOrder, $0.offset) < ($1.element.transformOrder, $1.offset) }.map(\.element)
    }
}

extension LoomView {
    public func plugin<T: LoomViewPlugin>(_ type: T.Type) -> T? { plugins.lazy.compactMap { $0 as? T }.first }

    func attachPlugins() {
        LoomPluginCalls.tells(plugins) { $0.detach(self) }
        pluginScrollObserver.map(removeScrollObserver)
        pluginScrollObserver = nil
        surface.pluginPoses = nil
        plugins = LoomPluginCalls.ordered(LoomPlugins.factories.compactMap { $0(self, runtime.document) })
        guard !plugins.isEmpty else { return }
        pluginScrollObserver = addScrollObserver { [weak self] element in
            guard let self else { return }
            LoomPluginCalls.tells(plugins) { $0.didScroll(self, element) }
        }
        let transformers = LoomPluginPoseRule.ordered(plugins, needing: .transforms), hitters = LoomPluginPoseRule.ordered(plugins, needing: .hitMapping)
        guard !transformers.isEmpty || !hitters.isEmpty else { return }
        surface.pluginPoses = { LoomPluginPoseRule.pose(of: $0, transformers: transformers, hitters: hitters) }
    }

    func pluginTakes(_ event: LoomInputEvent, at point: CGPoint) -> Bool {
        LoomPluginCalls.takes(plugins) { plugin in
            switch event.eventKind {
            case .primaryDown: return plugin.mouseDown(self, at: point, event: event)
            case .primaryDragged: return plugin.mouseDragged(self, at: point)
            case .primaryUp: return plugin.mouseUp(self, at: point)
            default: return false
            }
        }
    }
}

public extension LoomView {
    var hasPlugins: Bool { !plugins.isEmpty }

    func pluginTakesKey(_ event: LoomInputEvent, down: Bool) -> Bool {
        LoomPluginCalls.takes(plugins) { down ? $0.keyDown(self, event: event) : $0.keyUp(self, event: event) }
    }

    func pluginTakesWheel(_ event: LoomInputEvent, at point: CGPoint) -> Bool {
        LoomPluginCalls.takes(plugins) { $0.scrollWheel(self, at: point, event: event) }
    }

    func pluginHover(at point: CGPoint?) {
        LoomPluginCalls.tells(plugins) { $0.mouseMoved(self, at: point) }
    }
}
#endif
