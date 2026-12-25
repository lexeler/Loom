import Foundation
import LoomCore
import LoomGame
import LoomSIMD

extension Scene3DGame {
    static let actionNames: Set<String> = ["g3d.cameraShake", "g3d.setCamera", "g3d.navigate"]
    static let queryNames: Set<String> = ["g3d.navPath", "g3d.navNearest", "g3d.path", "g3d.reachable", "g3d.nearestFree"]

    func forgetTarget() {
        followTarget = nil
        lastTarget = nil
        rig = LoomCameraRig()
    }

    func configureRig(_ r: LoomRecord?, smoothing: Float, seed: UInt64) {
        rig.smoothing = smoothing
        rig.deadZone = .zero
        rig.lookAhead = .zero
        rig.lookAheadSmoothing = 0.3
        rig.boundsMin = nil
        rig.boundsMax = nil
        rig.viewHalf = .zero
        rig.shakeAmplitude = F3(repeating: 0.25)
        rig.shakeDecay = 1.6
        rigged = false
        if case let .record(cr)? = r?["camera"], cr["case"]?.asString == "follow" {
            if let d = Scene3DModel.vecOrNil(cr["deadZone"]) { rig.deadZone = simd_abs(d); rigged = true }
            if let d = Scene3DModel.vecOrNil(cr["lookAhead"]) {
                rig.lookAhead = d
                rigged = true
            } else if let n = cr["lookAhead"]?.asDouble, n.isFinite {
                rig.lookAhead = F3(repeating: Float(max(0, min(n, 10))))
                rigged = true
            }
            rig.lookAheadSmoothing = max(0, min(5, Scene3DModel.float(cr["lookAheadSmoothing"], 0.3)))
            if let b = cr["bounds"]?.asList, b.count == 2, let lo = Scene3DModel.vecOrNil(b[0]), let hi = Scene3DModel.vecOrNil(b[1]) {
                rig.boundsMin = simd_min(lo, hi)
                rig.boundsMax = simd_max(lo, hi)
                rigged = true
            }
            if let s = cr["shake"]?.asDouble, s.isFinite { rig.shakeAmplitude = F3(repeating: Float(max(0, min(s, 100)))) }
            rig.shakeDecay = max(0.01, min(20, Scene3DModel.float(cr["shakeDecay"], 1.6)))
        }
        rig.seed(seed)
    }

    func look(_ camera: SceneCamera3D, in scene: Scene3DModel, physics: ScenePhysics?, after dt: Double) -> (eye: F3, target: F3, up: F3, fov: Float) {
        var target = camera.target
        var position = camera.position
        followSettled = true
        if !camera.follow.isEmpty {
            if let n = scene.node(camera.follow) {
                let want = n.worldPosition
                followTarget = rigged ? followRig(want, node: n, physics: physics, dt: dt) : follow(want, smoothing: camera.smoothing, dt: dt)
                target = followTarget ?? want
            }
            position = target + camera.offset
            target += camera.target
        }
        if !(rigged && !camera.follow.isEmpty) {
            let shake = shakeOnly(dt: dt)
            position += shake
            target += shake
        }
        if let o = cameraOverride { return (o.eye, o.target, o.up, o.fov ?? camera.fov) }
        return (position, target, F3(0, 1, 0), camera.fov)
    }

    func preview(_ camera: SceneCamera3D, in scene: Scene3DModel, physics: ScenePhysics?, after dt: Double) -> (eye: F3, target: F3, up: F3, fov: Float) {
        let state = (rig, followTarget, lastTarget, followSettled)
        defer { (rig, followTarget, lastTarget, followSettled) = state }
        return look(camera, in: scene, physics: physics, after: dt)
    }

    private func follow(_ want: F3, smoothing: Float, dt: Double) -> F3 {
        guard let current = followTarget, smoothing > 0 else { return want }
        let next = dt > 0 ? current + (want - current) * Float(1 - exp(-dt / Double(smoothing))) : current
        followSettled = simd_length(want - next) < 0.002
        return followSettled && dt > 0 ? want : next
    }

    private func followRig(_ want: F3, node n: Node3D, physics: ScenePhysics?, dt: Double) -> F3 {
        var velocity = F3.zero
        if let ph = physics, n.body >= 0, ph.world.isValid(n.body) {
            velocity = ph.world.linearVelocity(n.body)
        } else if let last = lastTarget, dt > 0 {
            velocity = (want - last) / Float(dt)
        }
        lastTarget = want
        if !rig.started { rig.reset(to: want) }
        if dt > 0 { rig.step(target: want, velocity: velocity, dt: Float(dt)) }
        let left = simd_abs(want - rig.anchor) - rig.deadZone * 0.5
        followSettled = rig.settled && (dt > 0 || left.max() < 0.002)
        return rig.position + rig.shakeOffset
    }

    private func shakeOnly(dt: Double) -> F3 {
        guard rig.trauma > 0 || rig.shakeOffset != .zero else { return .zero }
        if dt > 0 { rig.stepShake(Float(dt)) }
        if rig.trauma > 0 { followSettled = false }
        return rig.shakeOffset
    }

    func query(_ name: String, _ args: [Value], in scene: Scene3DModel, trust: LoomTrust, now: Double) -> Value? {
        func num(_ i: Int) -> Float? { args.clampedFloat(at: i, limit: 1e6) }
        func place(_ p: F3) -> Value { .list([Scene3DModel.rounded(p.x), Scene3DModel.rounded(p.y), Scene3DModel.rounded(p.z)]) }
        switch name {
        case "g3d.navPath":
            guard let x1 = num(0), let y1 = num(1), let z1 = num(2), let x2 = num(3), let y2 = num(4), let z2 = num(5),
                  let path = navPath(scene, F3(x1, y1, z1), F3(x2, y2, z2)) else { return .null }
            return .list(path.map(place))
        case "g3d.navNearest":
            guard let x = num(0), let y = num(1), let z = num(2), let hit = navMesh(scene)?.nearest(F3(x, y, z)) else { return .null }
            return place(hit.point)
        default:
            return queryNav(name, args, scene: scene, trust: trust, now: now)
        }
    }

    func applyCommand(_ name: String, _ args: [Value], in scene: Scene3DModel, physics: ScenePhysics?) -> (awake: Bool, redraw: Bool)? {
        func num(_ i: Int) -> Float? { args.clampedFloat(at: i, limit: 1e6) }
        switch name {
        case "g3d.cameraShake":
            rig.shake(max(0, min(1, num(0) ?? 0.5)))
            followSettled = false
            return (false, true)
        case "g3d.setCamera":
            if let eye = Scene3DModel.commandVector(args.first), let target = Scene3DModel.commandVector(args.count > 1 ? args[1] : nil) {
                let up = Scene3DModel.commandVector(args.count > 2 ? args[2] : nil) ?? F3(0, 1, 0)
                cameraOverride = (eye, target, simd_length(up) > 1e-6 ? simd_normalize(up) : F3(0, 1, 0), args.clampedFloat(at: 3, in: 1...170))
            } else {
                cameraOverride = nil
            }
            return (false, true)
        case "g3d.navigate":
            guard let id = args.first?.asString, let x = num(1), let y = num(2), let z = num(3),
                  let ph = physics, let n = scene.node(id), n.body >= 0, ph.characters[n.body] != nil else { return (false, false) }
            guard let path = navPath(scene, ph.world.transform(n.body).p, F3(x, y, z)) else {
                if ph.navAgents.removeValue(forKey: n.body) != nil { ph.walkCharacter(n.body, .zero) }
                return (false, false)
            }
            guard ph.navAgents[n.body] != nil || ph.navAgents.count < ScenePhysics.maxNavAgents else { return (false, false) }
            ph.navAgents[n.body] = P3NavAgent(path: path, index: 0, speed: max(0.01, min(50, num(4) ?? 3)), id: id)
            ph.world.wake(n.body)
            ph.kicked = true
            return (true, false)
        default:
            return nil
        }
    }
}
