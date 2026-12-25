#if LOOM_PORTABLE
import Foundation
import LoomCore

public typealias LoomPluginTransform = LoomTransform3D

extension LoomView {
    func attachPlugins() {
        plugins.forEach { $0.detach(self) }
        plugins = LoomPluginHostPlan.orderedByRenderOrder(LoomPlugins.factories.compactMap { $0(self, runtime.document) }) { $0.renderOrder }
        pluginScrolls.map(removeScrollObserver)
        pluginScrolls = plugins.isEmpty ? nil : addScrollObserver(strips: true) { [weak self] scroll in
            guard let self else { return }
            plugins.forEach { $0.didScroll(self, scroll) }
        }
        LoomPointerTracking.follow(self)
    }

    func pluginTakes(_ event: LoomInputEvent) -> Bool {
        guard !plugins.isEmpty else { return false }
        let point = convert(event.locationInWindow, from: nil)
        return plugins.contains { plugin in
            switch event.eventKind {
            case .primaryDown: return plugin.mouseDown(self, at: point, event: event)
            case .primaryDragged: return plugin.mouseDragged(self, at: point)
            case .primaryUp: return plugin.mouseUp(self, at: point)
            case .scroll: return plugin.scrollWheel(self, at: point, event: event)
            default: return false
            }
        }
    }

    @_spi(LoomDesktop) public func pluginTakesKey(_ event: LoomInputEvent, down: Bool) -> Bool {
        plugins.contains { down ? $0.keyDown(self, event: event) : $0.keyUp(self, event: event) }
    }

    func pointerMoved(to point: CGPoint?) {
        plugins.forEach { $0.mouseMoved(self, at: point) }
        onHostPointerMove?(point)
    }
}
#endif
