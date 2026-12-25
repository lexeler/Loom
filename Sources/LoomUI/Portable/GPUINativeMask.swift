import Foundation

protocol GPUINativeMaskBackend {
    associatedtype Layer: AnyObject

    var frame: CGRect { get }
    var holes: [Layer] { get }
    var owner: Layer? { get }
    func resize(bounds: CGRect, position: CGPoint)
    func addHole() -> Layer
    func removeHole(_ hole: Layer)
    func place(_ hole: Layer, at frame: CGRect)
    func isAttached(to root: Layer) -> Bool
    func attach(to root: Layer)
    func detach(from root: Layer)
}

struct GPUINativeMask<Backend: GPUINativeMaskBackend> {
    private let backend: Backend
    private var shown: [CGRect]?

    init(_ backend: Backend) { self.backend = backend }

    mutating func apply(_ natives: [CGRect], to root: Backend.Layer, bounds: CGRect, edit: () -> Void) {
        if backend.frame != bounds {
            edit()
            backend.resize(bounds: bounds, position: CGPoint(x: bounds.midX, y: bounds.midY))
        }
        if shown != natives {
            edit()
            shown = natives
            var holes = backend.holes
            while holes.count > natives.count { backend.removeHole(holes.removeLast()) }
            while holes.count < natives.count { holes.append(backend.addHole()) }
            for (hole, frame) in zip(holes, natives) { backend.place(hole, at: frame) }
        }
        if !backend.isAttached(to: root) {
            edit()
            backend.attach(to: root)
        }
    }

    func remove() {
        guard let owner = backend.owner, backend.isAttached(to: owner) else { return }
        backend.detach(from: owner)
    }
}
