#if LOOM_PORTABLE
import Foundation
import LoomCore
@_spi(LoomTools) import LoomUI

extension LoomDeveloperTools {
    func withoutReducedMotion<T>(_ body: () throws -> T) rethrows -> T {
        let previous = LoomStandardLibrary.reduceMotionOverride
        LoomStandardLibrary.reduceMotionOverride = false
        defer { LoomStandardLibrary.reduceMotionOverride = previous }
        return try body()
    }
}

extension LoomDeveloperSession {
    private func controls() throws -> LoomSurfaceControls {
        guard let controls = view.surface.controls else { throw LoomToolError("this step needs a screen of LoomDesktop, and the view has none") }
        return controls
    }

    func pinShift(_ element: Element) -> CGFloat { view.surface.controls?.pinShift(element) ?? 0 }

    func openMenu(of element: Element, at local: CGPoint?) throws -> Bool { try controls().openMenu(of: element, at: local) }

    func focus(on element: Element) throws { try controls().focus(on: element) }

    func press(_ key: String) throws -> Bool { try controls().press(key) }

    func select(_ index: Int, in element: Element) throws -> Bool { try controls().select(index, in: element) }

    func move(_ element: Element, to index: Int) throws -> String? { try controls().move(element, to: index) }
}

extension LoomTheme {
    static func importThemes(from directory: URL) -> [(name: String, theme: LoomTheme)] { LoomThemeArtifact.themes(in: directory) }
}
#endif
