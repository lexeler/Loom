import Foundation
import LoomCore
import LoomUI

extension LoomLetters: LoomPhysicsLetters {
    public func setTransform(_ index: Int, _ transform: P2LetterTransform) {
        setTransform(index, LoomTransform3D(affine: LoomTransform(a: transform.cos, b: transform.sin, c: -transform.sin, d: transform.cos, tx: transform.dx, ty: transform.dy)))
    }
}
