import Foundation
import LoomCore
import LoomGeometry

final class LoomScrollPaths: LoomViewPlugin {
    private static let key = "loom.scrollPath."

    private struct Installed {
        weak var layer: LoomPlatformLayer?
        let track: LoomScrollPath.Track, stepped: Bool, transform: LoomTransform3D, corner: CGPoint
    }

    private weak var view: LoomView?
    private var elements: [(element: Element, path: LoomScrollPath)] = []
    private var contents: [LoomScrollPathContent] = []
    private var installed: [ObjectIdentifier: Installed] = [:]

    init(view: LoomView) { self.view = view }

    var blocksScrollFastPath: Bool { false }

    func detach(_ view: LoomView) { stopAll() }

    func didRender(_ view: LoomView) {
        (elements, contents) = view.scrollPathFollowers()
        for content in contents { content.onScrollPathsChange = { [weak self] in self?.follow() } }
        contents.forEach { $0.pageDidRender() }
        follow()
    }

    func didScroll(_ view: LoomView, _ scroll: Element) { follow() }

    func follow() {
        guard let view, !elements.isEmpty || !contents.isEmpty, let scroll = view.scrollIndex.first(in: view.runtime) else { return stopAll() }
        let ride = LoomScrollPathRide(scroll, in: view)
        LoomLayerTransaction.still {
            var live: Set<ObjectIdentifier> = []
            func play(_ path: LoomScrollPath, on layer: LoomPlatformLayer, scales: Bool = true) {
                guard let track = ride.track(of: path) else { return }
                install(track, on: layer, around: path.corner(of: layer.bounds.size), in: ride, scales: scales)
                live.insert(ObjectIdentifier(layer))
            }
            for (element, path) in elements { view.scrollPathLayers(of: element).forEach { play(path, on: $0.layer, scales: $0.scales) } }
            for content in contents {
                for (layer, path) in content.scrollPaths { if let layer = layer as? LoomPlatformLayer { play(path, on: layer) } }
            }
            for id in installed.keys where !live.contains(id) { stop(id) }
        }
    }

    private func install(_ track: LoomScrollPath.Track, on layer: LoomPlatformLayer, around held: CGPoint, in ride: LoomScrollPathRide, scales: Bool) {
        let id = ObjectIdentifier(layer), transform = layer.scrollPathTransform
        let corner = CGPoint(x: held.x - layer.bounds.width * layer.anchorPoint.x, y: held.y - layer.bounds.height * layer.anchorPoint.y)
        if let old = installed[id], old.layer === layer, old.track == track, old.stepped == ride.stepped, old.corner == corner,
           old.transform == transform, layer.animationKeys()?.contains(Self.key + "position") == true { return }
        installed[id] = Installed(layer: layer, track: track, stepped: ride.stepped, transform: transform, corner: corner)
        let tracks: KeyValuePairs<String, [LoomAnimatedValue]?> = [
            "position": track.moves.map { .point($0) },
            "transform": scales ? track.scales?.map { .transform(.scale($0, about: corner).concatenating(transform)) } : nil,
            "opacity": track.opacities?.map { .number($0) },
        ]
        for (path, values) in tracks {
            guard let values else { layer.removeAnimation(forKey: Self.key + path); continue }
            ride.play(values, at: track.times, path, on: layer, forKey: Self.key + path)
        }
    }

    private func stop(_ id: ObjectIdentifier) {
        guard let layer = installed.removeValue(forKey: id)?.layer else { return }
        for path in ["position", "transform", "opacity"] { layer.removeAnimation(forKey: Self.key + path) }
    }

    private func stopAll() { for id in Array(installed.keys) { stop(id) } }
}
