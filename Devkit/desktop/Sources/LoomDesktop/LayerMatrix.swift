import Foundation
import LoomCore
import LoomGeometry

extension LoomTransform3D {
    init?(_ e: Element) {
        guard e.kind != .scene3D, let matrix = LoomTransform3D(loom: e.style.transform) else { return nil }
        self = matrix
    }

    func turned(by spin: LoomRotation3D) -> LoomTransform3D { spin.isZero ? self : concatenating(spin.transform) }

    func flat(_ spin: LoomRotation3D, size: CGSize) -> Affine {
        let t = turned(by: spin)
        return Affine(leaning: t, over: size) ?? Affine(flat: t.flattened(around: .zero))
    }
}
