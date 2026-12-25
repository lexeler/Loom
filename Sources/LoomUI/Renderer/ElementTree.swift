import Foundation
import LoomCore
import LoomGeometry

extension Screen {
    public func elementInspector(bounds: CGRect? = nil, isInteractive: @escaping (Element) -> Bool = Screen.interactive) -> LoomElementInspector {
        LoomElementInspector(
            runtime: runtime,
            bounds: bounds ?? CGRect(origin: .zero, size: size),
            activeElement: painter.field?.element ?? focused,
            pressed: painter.pressed,
            hovered: painter.hovered,
            drawnFrameInRoot: { element in
                self.window(element).bounds(CGRect(origin: .zero, size: element.frame.size))
            },
            isInteractive: isInteractive,
            inspectionColor: { ref in
                self.type.palette.ink(ref).map { ink in [ink.r, ink.g, ink.b, ink.a].map { CGFloat($0) } }
            },
            inspectionText: { style, width in
                let face = self.type.palette.face(style.font)
                let span = Span(text: style.text, face: face, ink: Ink(0, 0, 0))
                func block(_ width: Double) -> TextBlock { self.type.block(Typesetter.Key(spans: [span], width: width)) }
                return ("\(face.family) \(face.size)", block(.infinity).size.width, width.map { block(Double($0)).lines } ?? 0)
            }
        )
    }

    public func elementTree(with hosted: [Screen] = []) throws -> Data {
        try JSONSerialization.data(withJSONObject: ([self] + hosted).flatMap { $0.elementInspector().inspectionOfEverything() }, options: [.prettyPrinted, .sortedKeys])
    }
}
