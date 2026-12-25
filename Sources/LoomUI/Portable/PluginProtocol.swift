import Foundation
import LoomCore
import LoomGeometry

public protocol LoomViewPlugin: AnyObject {
    func didRender(_ view: LoomView)
    func transform(for element: Element) -> LoomPluginTransform?
    func mouseDown(_ view: LoomView, at point: CGPoint, event: LoomInputEvent) -> Bool
    func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool
    func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool
    func scrollWheel(_ view: LoomView, at point: CGPoint, event: LoomInputEvent) -> Bool
    func mouseMoved(_ view: LoomView, at point: CGPoint?)
    func detach(_ view: LoomView)
    func windowChanged(_ view: LoomView)
    func keyDown(_ view: LoomView, event: LoomInputEvent) -> Bool
    func keyUp(_ view: LoomView, event: LoomInputEvent) -> Bool
    func didScroll(_ view: LoomView, _ scroll: Element)
    func hitTransform(for element: Element) -> LoomPluginTransform?
    func contentTransform(for element: Element) -> CGAffineTransform?
    var needs: LoomPluginNeeds { get }
    var transformOrder: Int { get }
    var ownsPose: Bool { get }
    var renderOrder: Int { get }
    var blocksScrollFastPath: Bool { get }
}

extension LoomViewPlugin {
    public func didRender(_ view: LoomView) {}
    public func detach(_ view: LoomView) {}
    public func transform(for element: Element) -> LoomPluginTransform? { nil }
    public func mouseDown(_ view: LoomView, at point: CGPoint, event: LoomInputEvent) -> Bool { false }
    public func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool { false }
    public func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool { false }
    public func scrollWheel(_ view: LoomView, at point: CGPoint, event: LoomInputEvent) -> Bool { false }
    public func mouseMoved(_ view: LoomView, at point: CGPoint?) {}
    public func keyDown(_ view: LoomView, event: LoomInputEvent) -> Bool { false }
    public func keyUp(_ view: LoomView, event: LoomInputEvent) -> Bool { false }
    public func didScroll(_ view: LoomView, _ scroll: Element) {}
    public func windowChanged(_ view: LoomView) {}
    public func hitTransform(for element: Element) -> LoomPluginTransform? { nil }
    public func contentTransform(for element: Element) -> CGAffineTransform? { nil }
    public var needs: LoomPluginNeeds { [] }
    public var transformOrder: Int { 100 }
    public var ownsPose: Bool { false }
    public var renderOrder: Int { 100 }
    public var blocksScrollFastPath: Bool { true }
}

public enum LoomPlugins {
    public typealias Factory = (LoomView, Document) -> LoomViewPlugin?

    public private(set) static var factories: [Factory] = []

    public static func register(_ factory: @escaping Factory) {
        factories.append(factory)
    }

    public static func keyName(_ event: LoomInputEvent) -> String {
        LoomPluginHostPlan.keyName(keyCode: event.keyCode, charactersIgnoringModifiers: event.charactersIgnoringModifiers)
    }
}

public enum LoomPluginCalls {
    public static func takes(_ plugins: [LoomViewPlugin], _ call: (LoomViewPlugin) -> Bool) -> Bool {
        for plugin in plugins where call(plugin) { return true }
        return false
    }

    public static func tells(_ plugins: [LoomViewPlugin], _ call: (LoomViewPlugin) -> Void) {
        for plugin in plugins { call(plugin) }
    }

    static func ordered(_ plugins: [LoomViewPlugin]) -> [LoomViewPlugin] {
        LoomPluginHostPlan.orderedByRenderOrder(plugins) { $0.renderOrder }
    }
}
