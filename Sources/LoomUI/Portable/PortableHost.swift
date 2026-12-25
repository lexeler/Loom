#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomCoreAnimation
import LoomNavigation

public typealias LoomHostView = LoomNavigation.LoomHostView
public typealias LoomPlatformView = LoomNavigation.LoomHostView
public typealias LoomPlatformWindow = LoomViewWindow
public typealias LoomPlatformEvent = LoomInputEvent
public typealias LoomPlatformResponder = LoomFocusTarget
public typealias LoomPlatformModifiers = LoomModifierFlags

extension LoomNavigation.LoomHostView {
    public func adoptLayer(_ wanted: Bool) {}
    public func clipsContent(_ wanted: Bool) { masksToBounds = wanted }
    func showOverflow() { masksToBounds = false }
    func smoothCorners() {}
    var isInMotion: Bool { isSliding || isFading }

    func clipCorners(to radius: CGFloat) {
        cornerRadius = radius
        masksToBounds = radius > 0
    }
}

public extension LoomNavigation.LoomHostView {
    var background: LoomColor {
        get { backgroundColor }
        set { backgroundColor = newValue }
    }
}

extension LoomNavigation.LoomHostView: LoomEventTransparentView {}

extension LoomNavigation.LoomHostView: AssistantContextView {
    var contextParent: AssistantContextView? { superview }
    var contextChildren: [AssistantContextView] { subviews }
    var attachedContext: AssistantContextProviding? { assistantContextProvider }
    var controllerContext: AssistantContextProviding? { nil }
    var hidesContextText: Bool { false }
    var contextText: String? { (self as? LoomView).flatMap { AssistantContextPolicy.sharedText(of: $0.runtime, trust: $0.trust) } }
    func contextView(atWindowPoint point: CGPoint) -> AssistantContextView? { hitTest((superview ?? self).convert(point, from: nil)) }
    func contextPoint(fromWindow point: CGPoint) -> CGPoint { convert(point, from: nil) }
    func contextBounds(in root: AssistantContextView) -> CGRect { convert(bounds, to: root.hostView) }
}

public extension LoomScreenReport {
    static func visibleTexts(in root: LoomPlatformView, skipping: [LoomPlatformView] = [], limit: Int = 120) -> [String] {
        AssistantContextPolicy.visibleTexts(in: root, skipping: skipping, limit: limit)
    }
}

extension LoomViewWindow {
    static var closeNotification: Notification.Name { LoomPresentedWindow.willCloseNotification }
    var hasOwnSheetOrMenu: Bool { system?.hasSheetOrMenu(self) == true }
    func rect(fromScreen rect: CGRect) -> CGRect { CGRect(origin: convertPoint(fromScreen: rect.origin), size: rect.size) }
    func rect(toScreen rect: CGRect) -> CGRect { CGRect(origin: convertPoint(toScreen: rect.origin), size: rect.size) }
    func contains(_ window: LoomViewWindow) -> Bool { self === window }
}

public enum LoomSwipeInput {
    public static var isInverted = true
}

func loomClassName(_ type: AnyClass) -> String { String(reflecting: type) }

enum LoomHostCommit {
    static func after(_ action: @escaping () -> Void) { DispatchQueue.main.async(execute: action) }
}

extension LoomView {
    func exposeSubviewsToAccessibility() {
        hostAccessibilityChildren = { [weak self] _ in self?.subviews }
    }

    func orderPageAccessibility(of screen: LoomScreenHost) {
        hostAccessibilityChildren = { [weak screen, weak self] _ in
            guard let screen, let content = self else { return nil }
            let bar = screen.navigationBarSurface
            return content.subviews.filter { $0 === bar } + content.subviews.filter { $0 !== bar }
        }
    }
}

public extension LoomNativeControl {
    var view: LoomPlatformView { mountHost.hostView ?? LoomPlatformView() }
}

public extension LoomNavigation.LoomHostView {
    var assistantContextProvider: (any AssistantContextProviding)? {
        get { contextProvider?() as? any AssistantContextProviding }
        set { contextProvider = newValue.map { provider in { [weak provider] in provider } } }
    }
}

#if !canImport(ObjectiveC)
public extension LoomController {
    var className: String { loomClassName(type(of: self)) }
}
#endif
#endif
