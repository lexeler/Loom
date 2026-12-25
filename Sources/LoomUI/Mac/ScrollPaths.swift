import Foundation
import LoomCore

extension LoomRuntime {
    func scrollPathElements() -> [(element: Element, path: LoomScrollPath)] {
        guard document.hasScrollPaths else { return [] }
        var found: [(element: Element, path: LoomScrollPath)] = []
        func note(_ element: Element) {
            if element.rendered, let path = LoomScrollPath(element.style.scrollPath) { found.append((element, path)) }
        }
        note(root)
        root.forEachDescendant(note)
        return found
    }
}

final class LoomScrollPaths: LoomViewPlugin {
    private static let keys = ["position", "transform", "opacity"].map { (path: $0, key: "loom.scrollPath." + $0) }

    private struct Installed {
        weak var layer: CALayer?
        let track: LoomScrollPath.Track
        let stepped: Bool
        let transform: CATransform3D
        let size: CGSize
    }

    private weak var view: LoomView?
    private var elements: [(element: Element, path: LoomScrollPath)] = []
    private var contents: [LoomScrollPathContent] = []
    private var installed: [ObjectIdentifier: Installed] = [:]

    init(view: LoomView) { self.view = view }

    var blocksScrollFastPath: Bool { false }

    func detach(_ view: LoomView) { stopAll() }

    func didRender(_ view: LoomView) {
        elements = view.runtime.scrollPathElements()
        contents.removeAll(keepingCapacity: true)
        view.runtime.root.forEachDescendant { element in
            guard element.kind == .media, let content = (element.renderObject as? LoomLayer)?.hosted as? LoomScrollPathContent else { return }
            content.onScrollPathsChange = { [weak self] in self?.follow() }
            contents.append(content)
        }
        for content in contents { content.pageDidRender() }
        follow()
    }

    func didScroll(_ view: LoomView, _ scroll: Element) { follow() }

    func follow() {
        guard let view, !elements.isEmpty || !contents.isEmpty, let scroll = view.firstScroll() else { return stopAll() }
        let glide = view.glidePath(of: scroll)
        let stepped = glide != nil && (scroll.renderObject as? ScrollLayer)?.glideTrack != nil
        LoomLayerTransaction.still {
            var live: Set<ObjectIdentifier> = []
            func play(_ path: LoomScrollPath, on layer: CALayer, scales: Bool = true) {
                guard let track = glide.map({ path.track(times: $0.times, offsets: $0.offsets, origin: scroll.scrollOffset.y, stepped: stepped) }) ?? path.rest(at: scroll.scrollOffset.y) else { return }
                install(track, on: layer, stepped: stepped, content: glide?.content, scales: scales)
                live.insert(ObjectIdentifier(layer))
            }
            for (element, path) in elements {
                guard let own = element.renderObject as? CALayer else { continue }
                play(path, on: own)
                for hosted in view.hostedLayers(in: element) { play(path, on: hosted, scales: false) }
            }
            for content in contents {
                for (layer, path) in content.scrollPaths { if let layer = layer as? CALayer { play(path, on: layer) } }
            }
            for id in installed.keys where !live.contains(id) { stop(id) }
        }
    }

    private func install(_ track: LoomScrollPath.Track, on layer: CALayer, stepped: Bool, content: CALayer?, scales: Bool) {
        let id = ObjectIdentifier(layer)
        if let old = installed[id], old.layer === layer, old.track == track, old.stepped == stepped, old.size == layer.bounds.size,
           CATransform3DEqualToTransform(old.transform, layer.transform), layer.animation(forKey: LoomScrollPaths.keys[0].key) != nil { return }
        installed[id] = Installed(layer: layer, track: track, stepped: stepped, transform: layer.transform, size: layer.bounds.size)
        let begin = content.map { layer.convertTime(track.times[0], from: $0) } ?? layer.convertTime(CACurrentMediaTime(), from: nil) - 1
        let span = max(track.times[track.times.count - 1] - track.times[0], stepped ? 0 : 1.0 / 240) + (stepped ? LoomGlidePlan.hold : 0)
        let times = (track.times.map { ($0 - track.times[0]) / span } + (stepped ? [1] : [])).map { NSNumber(value: $0) }
        let corner = CGPoint(x: -layer.bounds.width * layer.anchorPoint.x, y: -layer.bounds.height * layer.anchorPoint.y)
        let transform = layer.transform
        let values: [[Any]?] = [
            track.moves.map { NSValue(point: $0) },
            scales ? track.scales?.map { scale in
                let grown = CATransform3DTranslate(transform, corner.x, corner.y, 0)
                return NSValue(caTransform3D: CATransform3DTranslate(CATransform3DScale(grown, scale, scale, 1), -corner.x, -corner.y, 0))
            } : nil,
            track.opacities?.map { NSNumber(value: Double($0)) },
        ]
        for ((path, key), values) in zip(LoomScrollPaths.keys, values) {
            guard let values else {
                layer.removeAnimation(forKey: key)
                continue
            }
            let animation = CAKeyframeAnimation(keyPath: path)
            animation.values = values
            animation.keyTimes = times
            animation.calculationMode = stepped ? .discrete : .linear
            animation.isAdditive = path == "position"
            animation.beginTime = begin
            animation.duration = span
            animation.fillMode = .both
            animation.isRemovedOnCompletion = false
            layer.add(animation, forKey: key)
        }
    }

    private func stop(_ id: ObjectIdentifier) {
        guard let layer = installed.removeValue(forKey: id)?.layer else { return }
        for (_, key) in LoomScrollPaths.keys { layer.removeAnimation(forKey: key) }
    }

    private func stopAll() {
        for id in Array(installed.keys) { stop(id) }
    }
}
