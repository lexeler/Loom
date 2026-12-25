import Foundation
import LoomCore
import LoomGeometry

extension LoomTransform3D {
    init?(_ e: Element) {
        guard e.kind != .scene3D, let matrix = LoomTransform3D(loom: e.style.transform) else { return nil }
        self = matrix
    }

    func turned(by spin: LoomRotation3D) -> LoomTransform3D { spin.isZero ? self : concatenating(spin.transform) }

    func flat(_ spin: LoomRotation3D, size: CGSize, anchor: CGPoint) -> Affine {
        let t = turned(by: spin)
        guard t.m14 != 0 || t.m24 != 0, size.width > 0, size.height > 0 else { return Affine(flat: t.flattened(around: .zero)) }
        let x = Double(size.width * anchor.x), y = Double(size.height * anchor.y)
        return Affine.translation(x, y).then(PointerTilts.flat(t, size: size, anchor: anchor, turns: true)).then(.translation(-x, -y))
    }
}
