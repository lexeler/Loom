#if LOOM_PORTABLE
import Foundation
import LoomCore

public protocol LoomViewPlugin: AnyObject {
    func didRender(_ view: LoomView)
    func mouseDown(_ view: LoomView, at point: CGPoint, event: LoomInputEvent) -> Bool
    func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool
    func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool
    func detach(_ view: LoomView)
    func windowChanged(_ view: LoomView)
}

public extension LoomViewPlugin {
    func didRender(_ view: LoomView) {}
    func mouseDown(_ view: LoomView, at point: CGPoint, event: LoomInputEvent) -> Bool { false }
    func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool { false }
    func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool { false }
    func detach(_ view: LoomView) {}
    func windowChanged(_ view: LoomView) {}
}

public enum LoomPlugins {
    public typealias Factory = (LoomView, Document) -> LoomViewPlugin?
    public private(set) static var factories: [Factory] = []
    public static func register(_ factory: @escaping Factory) { factories.append(factory) }
}

extension LoomView {
    public func plugin<T: LoomViewPlugin>(_ type: T.Type) -> T? { plugins.lazy.compactMap { $0 as? T }.first }

    func attachPlugins() {
        plugins.forEach { $0.detach(self) }
        plugins = LoomPlugins.factories.compactMap { $0(self, runtime.document) }
    }

    func pluginTakes(_ event: LoomInputEvent, at point: CGPoint) -> Bool {
        plugins.contains { plugin in
            switch event.eventKind {
            case .primaryDown: return plugin.mouseDown(self, at: point, event: event)
            case .primaryDragged: return plugin.mouseDragged(self, at: point)
            case .primaryUp: return plugin.mouseUp(self, at: point)
            default: return false
            }
        }
    }
}
#endif
