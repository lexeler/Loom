#if LOOM_PORTABLE
import Foundation
import LoomCore

typealias LoomViewInspection = LoomElementInspector

extension LoomElementInspector {
    init(_ view: LoomView) {
        self = view.surface.elementInspector(in: view.bounds, isInteractive: view.isInteractive) ?? LoomElementInspector(
            runtime: view.runtime,
            bounds: view.bounds,
            activeElement: view.activeElement,
            drawnFrameInRoot: view.rect,
            isInteractive: view.isInteractive,
            inspectionColor: { LoomTheme.srgbComponents(view.theme.color($0, default: "text"))?.map { CGFloat($0) } },
            inspectionText: { style, width in
                let font = view.theme.font(style.font)
                let label = LoomCoreTextBackend.Label(style.text, font: font, kern: style.kerning)
                func shaped(_ width: CGFloat) -> LoomCoreTextBackend.Shaped? { label.stacked(width: width, lineLimit: nil, mode: .standard) }
                return ("\(font.fontName) \(font.pointSize)", shaped(1_000_000)?.size.width, width.flatMap(shaped)?.lines.count ?? 0)
            }
        )
    }
}

extension LoomView {
    func tapPointArguments(_ e: Element, _ local: CGPoint?) -> [Value] {
        guard e.style.tapPoint else { return [] }
        let point = local ?? CGPoint(x: e.frame.width / 2, y: e.frame.height / 2), drawn = hosted.posedPoint(point, in: e)
        return [.double(Double(point.x)), .double(Double(point.y)), .double(Double(drawn.x)), .double(Double(drawn.y)), tapModifiers(onPress: e.style.tapOnPress)]
    }

    func isInteractive(_ e: Element) -> Bool { e.isInteractive(nativeKinds: context.nativeControls) }

    func hit(_ e: Element, _ p: CGPoint, _ match: (Element) -> Bool) -> (Element, CGPoint)? { surface.hit(p, match) }

    func drawnFrameInRoot(_ e: Element) -> CGRect { LoomViewInspection(self).drawnFrameInRoot(e) }

    func automationTypeSecret(_ input: String, into element: Element) -> Bool { surface.controls?.type(input, intoSecretField: element) ?? false }
}
#endif
