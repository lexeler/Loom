#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomCoreAnimation
import LoomGeometry
import LoomNavigation

package enum LoomCubeTurn {
    package static let key = "loom.cube"
    package static let fadeKey = "loom.cubeFade"
    package static let samples = LoomCubeTurnPlan.samples
    package static let duration = LoomCubeTurnPlan.duration

    package static func place(_ layer: SimpleLayer, pose: LoomCubeGeometry.FacePose, settling: Bool) {
        layer.cullsBackface = true
        layer.setAffineTransform(pose.transform)
        if layer.opacity != pose.opacity { layer.opacity = pose.opacity }
        let isSettling = settling || layer.runs?.keys.contains(key) == true
        let hidden = !isSettling && !pose.isVisible
        if layer.isHidden != hidden { layer.isHidden = hidden }
    }

    package static func settle(_ layer: SimpleLayer, from: CGFloat, to: CGFloat, fade: (from: Float, to: Float), endVisible: Bool, pose: (CGFloat) -> LoomCubeGeometry.FacePose) {
        let now = LoomHostMotion.now()
        let frames = LoomCubeTurnPlan.frames(from: from, to: to) { progress in
            LoomRunValue.plain(.transform(LoomTransform3D(affine: pose(progress).transform)))
        }
        var turn = LoomLayerRun("transform", values: frames, begin: now, duration: duration)
        turn.discrete = true
        turn.fillsBefore = true
        turn.completion = { [weak layer] finished in
            guard finished, let layer, layer.cullsBackface else { return }
            layer.isHidden = !endVisible
        }
        let runs = LoomLayerRuns.of(layer)
        runs.add(turn, forKey: key)
        if fade.from != fade.to {
            let curve = LoomCurve(kind: .timing("easeOut"), duration: duration, delay: 0)
            runs.add(LoomLayerRun(curve, "opacity", from: .number(CGFloat(fade.from)), to: .number(CGFloat(fade.to)), at: now), forKey: fadeKey)
        } else {
            runs.remove(fadeKey)
        }
    }

    package static func cancel(_ layer: SimpleLayer) {
        layer.removeAnimation(forKey: key)
        layer.removeAnimation(forKey: fadeKey)
    }

    package static func end(_ layer: SimpleLayer, restoreHidden: Bool) {
        cancel(layer)
        layer.cullsBackface = false
        layer.setAffineTransform(.identity)
        if layer.opacity != 1 { layer.opacity = 1 }
        if restoreHidden, layer.isHidden { layer.isHidden = false }
    }
}

extension LoomView {
    struct CubeStateRecord {
        weak var element: Element?
        let link: ElementLink
        var progress: CGFloat
    }

    struct CubeFollower {
        weak var view: LoomHostView?
        let wasHidden: Bool
    }

    func slotPlace(of element: Element) -> CGRect {
        guard runtime.document.uses(.cube), element.kind == .media, !isScrolled(element),
              presentation(of: element) == nil, raisedSpace(of: element) == nil,
              LoomCubeGeometry.faceState(of: element) != nil else { return place(of: element) }
        return LoomStillPoses().unposedFrameInRoot(element)
    }

    func followCubes() {
        guard runtime.document.uses(.cube) || !cubeFollowers.isEmpty || !cubeProgress.isEmpty else { return }
        let active = slots.map { slots in
            mounted.compactMap { element -> (element: Element, view: LoomHostView, face: (container: Element, index: Int, state: LoomCubeState))? in
                guard let view = slots.host(of: element)?.hostView,
                      let face = cubeFace(of: element, view: view) else { return nil }
                return (element, view, face)
            }
        } ?? []
        var seenContainers: [ObjectIdentifier: (element: Element, previous: CGFloat?, settleFrom: CGFloat?, progress: CGFloat)] = [:]
        for item in active {
            let containerId = ObjectIdentifier(item.face.container)
            if seenContainers[containerId] == nil {
                let existing = cubeProgress[containerId].flatMap { $0.element === item.face.container && $0.link === item.face.container.link ? $0.progress : nil }
                let settleFrom = item.face.state.shouldSettle(from: existing) ? existing : nil
                seenContainers[containerId] = (item.face.container, existing, settleFrom, item.face.state.progress)
            }
        }
        var liveFollowers: Set<ObjectIdentifier> = []
        for item in active {
            let id = ObjectIdentifier(item.element)
            liveFollowers.insert(id)
            let info = seenContainers[ObjectIdentifier(item.face.container)]
            applyCubeFollow(item.element, view: item.view, face: item.face, previous: info?.previous, settleFrom: info?.settleFrom)
        }
        for (id, follower) in cubeFollowers where !liveFollowers.contains(id) {
            if let view = follower.view, let layer = view.madeLayer {
                LoomCubeTurn.end(layer, restoreHidden: !follower.wasHidden)
            }
            cubeFollowers.removeValue(forKey: id)
        }
        cubeProgress = seenContainers.reduce(into: [:]) { kept, entry in
            kept[entry.key] = CubeStateRecord(element: entry.value.element, link: entry.value.element.link, progress: entry.value.progress)
        }
    }

    func endCubeFollow(for element: Element, view: LoomHostView?) {
        guard let follower = cubeFollowers.removeValue(forKey: ObjectIdentifier(element)) else { return }
        if let target = view ?? follower.view, let layer = target.madeLayer {
            LoomCubeTurn.end(layer, restoreHidden: !follower.wasHidden)
        }
    }

    func endCubeFollows() {
        for follower in cubeFollowers.values {
            if let view = follower.view, let layer = view.madeLayer {
                LoomCubeTurn.end(layer, restoreHidden: !follower.wasHidden)
            }
        }
        cubeFollowers.removeAll()
        cubeProgress.removeAll()
    }

    private func cubeFace(of element: Element, view: LoomHostView) -> (container: Element, index: Int, state: LoomCubeState)? {
        guard element.kind == .media, view.superview === self, !isScrolled(element), raisedSpace(of: element) == nil else { return nil }
        return LoomCubeGeometry.faceState(of: element)
    }

    private func applyCubeFollow(_ element: Element, view: LoomHostView, face: (container: Element, index: Int, state: LoomCubeState), previous: CGFloat?, settleFrom: CGFloat?) {
        let id = ObjectIdentifier(element)
        if cubeFollowers[id]?.view !== view {
            if let old = cubeFollowers[id]?.view, let oldLayer = old.madeLayer {
                LoomCubeTurn.end(oldLayer, restoreHidden: cubeFollowers[id]?.wasHidden != true)
            }
            cubeFollowers[id] = CubeFollower(view: view, wasHidden: view.isHidden)
        }
        guard let layer = view.layer else { return }
        let poses = LoomStillPoses()
        let containerFrame = poses.unposedFrameInRoot(face.container)
        let elementFrame = poses.unposedFrameInRoot(element)
        let cube = face.state.box.map { $0.offsetBy(dx: containerFrame.minX, dy: containerFrame.minY) } ?? containerFrame
        let around = face.state.box != nil ? cube : elementFrame
        let anchorPoint = CGPoint(x: view.bounds.minX + layer.anchorPoint.x * view.bounds.width, y: view.bounds.minY + layer.anchorPoint.y * view.bounds.height)
        let anchor = view.convert(anchorPoint, to: self)
        let state = face.state
        let pose: (CGFloat) -> LoomCubeGeometry.FacePose = { progress in
            LoomCubeGeometry.facePose(state: state, face: face.index, at: progress, around: around, in: cube, anchor: anchor)
        }
        let progressChanged = previous != nil && previous != state.progress
        let willSettle = settleFrom != nil && !reducesControlMotion
        if !willSettle && (!state.settle || progressChanged || reducesControlMotion) {
            LoomCubeTurn.cancel(layer)
        }
        let endPose = pose(state.progress)
        LoomCubeTurn.place(layer, pose: endPose, settling: willSettle)
        if let from = settleFrom, willSettle {
            LoomCubeTurn.settle(layer, from: from, to: state.progress, fade: (state.faceOpacity(face.index, at: from), endPose.opacity), endVisible: endPose.isVisible, pose: pose)
        }
    }
}
#endif
