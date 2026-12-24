import Foundation
import LoomSIMD
import LoomCore

struct RigFootIK: Equatable {
    var feet: [String] = []
    var weight: Float = 1
    var maxStep: Float = 0.45
    var align = true
    var events = true
    var tilt: Float = 35
    var dust: UInt32?
}

struct RigLookAt: Equatable {
    var point: F3?
    var node: String?
    var joints: [String] = ["head", "neck"]
    var eyes: [String] = []
    var weight: Float = 1
    var limits = SIMD2<Float>(70, 40)
    var smoothing: Float = 0.15
}

struct RigSpring: Equatable {
    var joints: [String] = []
    var stiffness: Float = 0.6
    var damping: Float = 0.2
    var gravity = F3(0, -0.6, 0)
    var sceneWind = false
    var wind = F3.zero
}

struct RigLocomotion: Equatable {
    var walk = ""
    var run: String?
    var idle: String?
    var speeds = SIMD2<Float>(1.2, 2.8)
    var lean: Float = 1
    var leanJoint: String?
    var face = false
    var turn: Float = 10
    var blend: Float = 0.25
}

struct RigSpec: Equatable {
    var footIK: RigFootIK?
    var lookAt: RigLookAt?
    var springs: [RigSpring] = []
    var locomotion: RigLocomotion?

    static let maxFeet = 4
    static let maxChains = 8
    static let maxChainJoints = 12
    static let maxLookJoints = 4

    static func float(_ v: Value?, _ fallback: Float, _ range: ClosedRange<Float>) -> Float {
        guard let d = v?.asDouble, d.isFinite else { return fallback }
        return Float(d).clamped(range)
    }

    static func names(_ v: Value?, limit: Int) -> [String] {
        if let s = v?.asString, !s.isEmpty { return [String(s.prefix(64))] }
        return (v?.asList ?? []).prefix(limit).compactMap { $0.asString.map { String($0.prefix(64)) } }.filter { !$0.isEmpty }
    }

    static func vector(_ v: Value?) -> F3? {
        guard let l = v?.asList, l.count == 3, let x = l[0].asDouble, let y = l[1].asDouble, let z = l[2].asDouble,
              x.isFinite, y.isFinite, z.isFinite else { return nil }
        return F3(Float(x), Float(y), Float(z)).clamped(lowerBound: F3(repeating: -1e5), upperBound: F3(repeating: 1e5))
    }

    static func record(_ v: Value?, positional: String) -> LoomRecord? {
        guard let v, v != .null else { return nil }
        if case let .record(r) = v { return r }
        return LoomRecord([positional: v])
    }

    static func parse(_ r: LoomRecord) -> RigSpec? {
        var spec = RigSpec()
        if let f = record(r["footIK"], positional: "feet") {
            var ik = RigFootIK()
            ik.feet = names(f["feet"] ?? f["_0"], limit: maxFeet)
            ik.weight = float(f["weight"], 1, 0...1)
            ik.maxStep = float(f["maxStep"], 0.45, 0...5)
            if let a = f["align"] { ik.align = a.isTruthy }
            if let e = f["events"] { ik.events = e.isTruthy }
            if let d = f["dust"], d != .null, d != .bool(false) { ik.dust = SceneColor3D.packed(d, 0xFF8A_B4C9) }
            ik.tilt = float(f["tilt"], 35, 0...80)
            if !ik.feet.isEmpty { spec.footIK = ik }
        }
        if let l = record(r["lookAt"], positional: "target") {
            var look = RigLookAt()
            let target = l["target"] ?? l["_0"]
            look.point = vector(target)
            look.node = target?.asString.map { String($0.prefix(200)) }
            let joints = names(l["joints"], limit: maxLookJoints)
            if !joints.isEmpty { look.joints = joints }
            look.eyes = names(l["eyes"], limit: 2)
            look.weight = float(l["weight"], 1, 0...1)
            if let lim = l["limits"]?.asList, lim.count == 2 {
                look.limits = SIMD2(float(lim[0], 70, 0...179), float(lim[1], 40, 0...89))
            } else if l["limits"]?.asDouble != nil {
                let a = float(l["limits"], 70, 0...179)
                look.limits = SIMD2(a, min(a, 89))
            }
            look.smoothing = float(l["smoothing"], 0.15, 0...5)
            if look.point != nil || look.node != nil { spec.lookAt = look }
        }
        if let list = r["springs"]?.asList {
            #if DEBUG
            if list.count > maxChains { print("Loom3D: .springBones keeps \(maxChains) chains per model, got \(list.count); the rest are ignored") }
            #endif
            for item in list.prefix(maxChains) {
                guard let s = record(item, positional: "joints") else { continue }
                var chain = RigSpring()
                chain.joints = names(s["joints"] ?? s["_0"], limit: maxChainJoints)
                chain.stiffness = float(s["stiffness"], 0.6, 0...20)
                chain.damping = float(s["damping"], 0.2, 0...1)
                if let g = vector(s["gravity"]) {
                    chain.gravity = g.clamped(lowerBound: F3(repeating: -50), upperBound: F3(repeating: 50))
                } else if s["gravity"]?.asDouble != nil {
                    chain.gravity = F3(0, -float(s["gravity"], 0.6, -50...50), 0)
                }
                if let w = vector(s["wind"]) {
                    chain.wind = w.clamped(lowerBound: F3(repeating: -50), upperBound: F3(repeating: 50))
                } else if let w = s["wind"] {
                    chain.sceneWind = w.isTruthy
                }
                if chain.joints.count >= 2 { spec.springs.append(chain) }
            }
        }
        if let m = record(r["locomotion"], positional: "walk") {
            var loco = RigLocomotion()
            loco.walk = String((m["walk"] ?? m["_0"])?.asString?.prefix(64) ?? "")
            loco.run = m["run"]?.asString.map { String($0.prefix(64)) }
            loco.idle = m["idle"]?.asString.map { String($0.prefix(64)) }
            if let sp = m["speeds"]?.asList, sp.count == 2 {
                let walk = float(sp[0], 1.2, 0.05...100)
                loco.speeds = SIMD2(walk, max(walk + 0.05, float(sp[1], 2.8, 0.05...100)))
            } else if m["speeds"]?.asDouble != nil {
                let walk = float(m["speeds"], 1.2, 0.05...100)
                loco.speeds = SIMD2(walk, walk * 2.3)
            }
            if let lean = m["lean"], case let .record(lr) = lean {
                loco.lean = float(lr["amount"] ?? lr["_0"], 1, 0...3)
                loco.leanJoint = lr["joint"]?.asString
            } else {
                loco.lean = float(m["lean"], 1, 0...3)
            }
            if let f = m["face"] { loco.face = f.isTruthy }
            loco.turn = float(m["turn"], 10, 0.5...60)
            loco.blend = float(m["blend"], 0.25, 0...2)
            if !loco.walk.isEmpty { spec.locomotion = loco }
        }
        return spec.footIK == nil && spec.lookAt == nil && spec.springs.isEmpty && spec.locomotion == nil ? nil : spec
    }
}

extension F3 {
    func clamped(lowerBound: F3, upperBound: F3) -> F3 { simd_min(simd_max(self, lowerBound), upperBound) }
}

enum RigMath {
    static let identity = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)

    static func translation(_ m: M4) -> F3 { F3(m.columns.3.x, m.columns.3.y, m.columns.3.z) }

    static func rotation(_ m: M4) -> simd_quatf {
        let x = F3(m.columns.0.x, m.columns.0.y, m.columns.0.z)
        let y = F3(m.columns.1.x, m.columns.1.y, m.columns.1.z)
        let z = F3(m.columns.2.x, m.columns.2.y, m.columns.2.z)
        let lx = simd_length(x), ly = simd_length(y), lz = simd_length(z)
        guard lx > 1e-8, ly > 1e-8, lz > 1e-8 else { return identity }
        return simd_normalize(simd_quatf(simd_float3x3(x / lx, y / ly, z / lz)))
    }

    static func point(_ m: M4, _ p: F3) -> F3 {
        let v = m * F4(p, 1)
        return F3(v.x, v.y, v.z)
    }

    static func direction(_ m: M4, _ d: F3) -> F3 {
        let v = m * F4(d, 0)
        return F3(v.x, v.y, v.z)
    }

    static func normalized(_ v: F3, _ fallback: F3) -> F3 {
        let l = simd_length(v)
        return l > 1e-8 && l.isFinite ? v / l : fallback
    }

    static func fromTo(_ a: F3, _ b: F3) -> simd_quatf {
        let u = normalized(a, F3(0, 0, 1)), v = normalized(b, F3(0, 0, 1))
        let d = simd_dot(u, v)
        if d > 0.999999 { return identity }
        if d < -0.999999 {
            var axis = simd_cross(F3(1, 0, 0), u)
            if simd_length(axis) < 1e-4 { axis = simd_cross(F3(0, 1, 0), u) }
            return simd_quatf(angle: .pi, axis: simd_normalize(axis))
        }
        return simd_quatf(from: u, to: v)
    }

    static func limited(_ q: simd_quatf, maxAngle: Float) -> simd_quatf {
        let angle = q.angle
        guard angle > maxAngle, angle > 1e-6 else { return q }
        return simd_slerp(identity, q, maxAngle / angle)
    }

    static func wrap(_ a: Float) -> Float {
        var x = a.truncatingRemainder(dividingBy: 2 * .pi)
        if x > .pi { x -= 2 * .pi }
        if x < -.pi { x += 2 * .pi }
        return x
    }

    static func approach(_ dt: Float, rate: Float) -> Float {
        dt > 0 ? 1 - exp(-dt * rate) : 0
    }
}

struct RigNode3D {
    var instance: M4
    var position: F3
    var speed: Float?
}

final class CharacterRig3D {
    struct Leg {
        var foot: Int
        var knee: Int
        var hip: Int
        var name: String
        var offset: Float = 0
        var normal = F3(0, 1, 0)
        var ankle: Float = 0
        var contact = true
        var settled = false
    }

    struct Chain {
        var joints: [Int]
        var axes: [F3]
        var lengths: [Float]
        var tails: [F3] = []
        var previous: [F3] = []
        var rootWorld = F3.zero
        var spec: RigSpring
        var source: Int
    }

    struct GroundHit {
        var height: Float
        var normal: F3
    }

    private(set) var spec: RigSpec
    private var boundAsset: ObjectIdentifier?
    private(set) var legs: [Leg] = []
    private var pelvis = -1
    private var root = -1
    private var leanJoint = -1
    private var pelvisOffset: Float = 0
    private var feetReady = false
    private var lookJoints: [Int] = []
    private var lookForward: [F3] = []
    private var eyeJoints: [Int] = []
    private var eyeForward: [F3] = []
    private var lookYaw: Float = 0
    private var lookPitch: Float = 0
    private var lookWeight: Float = 0
    private var lookSettled = false
    private(set) var chains: [Chain] = []
    private var springClock: Float = 0
    static let springStep: Float = 1 / 120
    static let maxSpringSteps = 8

    private(set) var velocity = F3.zero
    private var framePosition: F3?
    private var previousFramePosition: F3?
    private var previousFrameDt: Float = 0
    private(set) var speed: Float = 0
    private var lastSpeed: Float = 0
    private var acceleration: Float = 0
    private(set) var moving = false
    private var managing = false
    private(set) var heading: Float = 0
    private var headingVelocity: Float = 0
    private var headingReady = false
    private var lastNodeYaw: Float = 0
    private var turnRate: Float = 0
    private(set) var yawOffset: Float = 0
    private var leanRoll: Float = 0
    private var leanPitch: Float = 0
    private var walkClip = -1
    private var runClip = -1
    private var idleClip = -1

    var instance = M4(diagonal: F4(1, 1, 1, 1))
    var inverse = M4(diagonal: F4(1, 1, 1, 1))
    var pendingDt: Float = 0
    var time: Float = 0
    var sceneWind = F3.zero
    var lookTarget: F3?
    var probe: ((_ x: Float, _ z: Float, _ top: Float, _ bottom: Float) -> GroundHit?)?
    private(set) var active = false
    var footsteps: [F3] = []
    private(set) var lastSolveCost = 0

    init(spec: RigSpec) { self.spec = spec }

    func update(spec next: RigSpec) {
        guard next != spec else { return }
        let rebind = next.footIK?.feet != spec.footIK?.feet || next.lookAt?.joints != spec.lookAt?.joints || next.lookAt?.eyes != spec.lookAt?.eyes
            || next.springs.map(\.joints) != spec.springs.map(\.joints) || next.locomotion?.walk != spec.locomotion?.walk
            || next.locomotion?.run != spec.locomotion?.run || next.locomotion?.idle != spec.locomotion?.idle || next.locomotion?.leanJoint != spec.locomotion?.leanJoint
        spec = next
        if rebind { boundAsset = nil }
        for i in chains.indices where chains[i].source < spec.springs.count { chains[i].spec = spec.springs[chains[i].source] }
    }

    func bind(_ asset: Model3DAsset) {
        let id = ObjectIdentifier(asset)
        guard boundAsset != id else { return }
        boundAsset = id
        legs = []
        chains = []
        lookJoints = []
        lookForward = []
        eyeJoints = []
        eyeForward = []
        pelvis = -1
        root = -1
        leanJoint = -1
        walkClip = -1
        runClip = -1
        idleClip = -1
        guard let skel = asset.skeleton else { return }
        let joints = skel.joints
        func parent(_ j: Int) -> Int { j >= 0 && j < joints.count ? joints[j].parentIndex : -1 }
        func named(_ name: String) -> Int? { skel.jointIndex(named: name) }
        func bindRotation(_ j: Int) -> simd_quatf { RigMath.rotation(skel.bindGlobal[j]) }
        if let ik = spec.footIK {
            for name in ik.feet {
                guard let foot = named(name) else { continue }
                let knee = parent(foot), hip = parent(knee)
                guard knee >= 0, hip >= 0 else { continue }
                let ankle = RigMath.translation(skel.bindGlobal[foot]).y
                legs.append(Leg(foot: foot, knee: knee, hip: hip, name: joints[foot].name, ankle: ankle))
            }
            if let first = legs.first { pelvis = parent(first.hip) }
        }
        if pelvis < 0 {
            for name in ["hips", "pelvis", "Hips", "Pelvis", "mixamorig:Hips"] {
                if let j = named(name) { pelvis = j; break }
            }
        }
        if pelvis < 0, let first = skel.order.first { pelvis = first }
        root = pelvis
        while root >= 0, parent(root) >= 0 { root = parent(root) }
        if let loco = spec.locomotion {
            walkClip = asset.clipIndexByName[loco.walk] ?? -1
            runClip = loco.run.flatMap { asset.clipIndexByName[$0] } ?? -1
            idleClip = loco.idle.flatMap { asset.clipIndexByName[$0] } ?? -1
            if let name = loco.leanJoint, let j = named(name) {
                leanJoint = j
            } else {
                for name in ["spine_1", "spine", "spine1", "Spine", "chest", "torso", "mixamorig:Spine"] {
                    if let j = named(name) { leanJoint = j; break }
                }
                if leanJoint < 0 { leanJoint = pelvis }
            }
        }
        if let look = spec.lookAt {
            for name in look.joints.reversed() {
                guard let j = named(name) else { continue }
                lookJoints.append(j)
                lookForward.append(bindRotation(j).inverse.act(F3(0, 0, 1)))
            }
            for name in look.eyes {
                guard let j = named(name) else { continue }
                eyeJoints.append(j)
                eyeForward.append(bindRotation(j).inverse.act(F3(0, 0, 1)))
            }
        }
        for (source, s) in spec.springs.enumerated() {
            var list: [Int] = []
            for name in s.joints {
                guard let j = named(name) else { break }
                if let last = list.last, parent(j) != last { break }
                list.append(j)
            }
            guard list.count >= 2 else { continue }
            var axes: [F3] = []
            var lengths: [Float] = []
            for k in 0 ..< list.count - 1 {
                let offset = joints[list[k + 1]].bindTranslation
                let length = simd_length(offset)
                guard length > 1e-5 else { break }
                axes.append(offset / length)
                lengths.append(length)
            }
            guard !axes.isEmpty else { continue }
            chains.append(Chain(joints: Array(list.prefix(axes.count + 1)), axes: axes, lengths: lengths, spec: s, source: source))
        }
        pelvisOffset = 0
        feetReady = false
        lookSettled = false
        springClock = 0
    }

    func step(node: RigNode3D, player: AnimationPlayer3D, dt: Float, docClip: String?) {
        bind(player.asset)
        instance = node.instance
        inverse = node.instance.inverse
        pendingDt += dt
        if let loco = spec.locomotion {
            stepLocomotion(loco, node: node, player: player, dt: dt, docClip: docClip)
        } else {
            releaseLocomotion(speed: node.speed, player: player)
        }
        player.markPoseDirty()
        player.evaluatePose()
    }

    func releaseLocomotion(speed: Float?, player: AnimationPlayer3D) {
        guard managing else { return }
        managing = false
        player.setLocomotionBlend(clip: -1, weight: 0)
        player.setSpeed(speed ?? 1)
    }

    private func nodeYaw() -> Float {
        let f = RigMath.direction(instance, F3(0, 0, 1))
        return atan2(f.x, f.z)
    }

    private func stepLocomotion(_ loco: RigLocomotion, node: RigNode3D, player: AnimationPlayer3D, dt: Float, docClip: String?) {
        let position = node.position
        let yaw = nodeYaw()
        if dt > 0 {
            var measured = F3.zero
            if let a = previousFramePosition, let b = framePosition, previousFrameDt > 0,
               simd_length(b - a) < max(5, loco.speeds.y * previousFrameDt * 4) {
                measured = (b - a) / previousFrameDt
            }
            previousFramePosition = framePosition
            previousFrameDt = dt
            framePosition = position
            measured.y = 0
            velocity += (measured - velocity) * RigMath.approach(dt, rate: 10)
            let newSpeed = simd_length(SIMD2<Float>(velocity.x, velocity.z))
            acceleration += ((newSpeed - lastSpeed) / dt - acceleration) * RigMath.approach(dt, rate: 6)
            lastSpeed = newSpeed
            speed = newSpeed
            if headingReady {
                let rate = RigMath.wrap(yaw - lastNodeYaw) / dt
                turnRate += (max(-20, min(20, rate)) - turnRate) * RigMath.approach(dt, rate: 8)
            }
        } else {
            framePosition = position
        }
        lastNodeYaw = yaw
        let walkSpeed = loco.speeds.x, runSpeed = loco.speeds.y
        let start = max(0.08, walkSpeed * 0.2), stop = start * 0.5
        moving = moving ? speed > stop : speed > start
        let managed = docClip == nil || docClip == loco.walk || docClip == loco.run || docClip == loco.idle
        if managed && walkClip >= 0 {
            managing = true
            if moving {
                if player.clipIndex != walkClip || !player.playing {
                    player.play(clip: loco.walk, loop: true, blend: loco.blend)
                }
                let w = runClip >= 0 ? smoothstep(walkSpeed, runSpeed, speed) : 0
                player.setLocomotionBlend(clip: runClip, weight: w)
                let walkDuration = player.asset.clips[walkClip].duration
                let runDuration = runClip >= 0 ? player.asset.clips[runClip].duration : walkDuration
                let cycle = walkSpeed * walkDuration * (1 - w) + runSpeed * runDuration * w
                let rate = cycle > 1e-4 ? walkDuration * speed / cycle : 1
                player.setSpeed(max(0.2, min(4, rate)))
            } else {
                player.setLocomotionBlend(clip: -1, weight: 0)
                if idleClip >= 0 {
                    if player.clipIndex != idleClip { player.play(clip: loco.idle ?? "", loop: true, blend: loco.blend) }
                    player.setSpeed(1)
                } else {
                    player.setSpeed(0)
                }
            }
        } else {
            releaseLocomotion(speed: node.speed, player: player)
        }
        if !headingReady {
            heading = yaw
            headingVelocity = 0
            headingReady = true
        }
        let target = loco.face && moving && speed > start ? atan2(velocity.x, velocity.z) : (loco.face ? heading : yaw)
        if dt > 0 {
            let omega = loco.turn
            var remaining = dt
            while remaining > 1e-6 {
                let h = min(remaining, 1 / 120)
                let diff = RigMath.wrap(target - heading)
                headingVelocity += (omega * omega * diff - 2 * omega * headingVelocity) * h
                heading = RigMath.wrap(heading + headingVelocity * h)
                remaining -= h
            }
        }
        yawOffset = loco.face ? RigMath.wrap(heading - yaw) : 0
        let turning = loco.face ? headingVelocity : turnRate
        let roll = max(-0.26, min(0.26, -turning * speed * 0.07 * loco.lean))
        let pitch = max(-0.2, min(0.2, (acceleration * 0.045 + speed * 0.025) * loco.lean))
        let k = dt > 0 ? RigMath.approach(dt, rate: 7) : 0
        leanRoll += (roll - leanRoll) * k
        leanPitch += (pitch - leanPitch) * k
    }

    private func smoothstep(_ a: Float, _ b: Float, _ x: Float) -> Float {
        let t = max(0, min(1, (x - a) / max(b - a, 1e-4)))
        return t * t * (3 - 2 * t)
    }

    private func parentRotation(_ player: AnimationPlayer3D, _ j: Int) -> simd_quatf {
        guard let skel = player.asset.skeleton else { return RigMath.identity }
        let p = skel.joints[j].parentIndex
        return p >= 0 ? RigMath.rotation(player.globalPose[p]) : RigMath.identity
    }

    private func setGlobalRotation(_ player: AnimationPlayer3D, _ j: Int, _ q: simd_quatf, parent: simd_quatf? = nil) {
        let local = simd_normalize((parent ?? parentRotation(player, j)).inverse * q)
        player.localR[j] = local.vector
    }

    private func rotateGlobal(_ player: AnimationPlayer3D, _ j: Int, by dq: simd_quatf) {
        let current = RigMath.rotation(player.globalPose[j])
        setGlobalRotation(player, j, simd_normalize(dq * current))
    }

    private func translateGlobal(_ player: AnimationPlayer3D, _ j: Int, by delta: F3) {
        guard let skel = player.asset.skeleton else { return }
        let p = skel.joints[j].parentIndex
        let local = p >= 0 ? RigMath.direction(player.globalPose[p].inverse, delta) : delta
        player.localT[j] += local
    }

    func apply(to player: AnimationPlayer3D) {
        guard let skel = player.asset.skeleton, boundAsset == ObjectIdentifier(player.asset) else { return }
        let dt = pendingDt
        pendingDt = 0
        var settled = true
        if spec.locomotion != nil {
            if root >= 0, abs(yawOffset) > 1e-5 {
                rotateGlobal(player, root, by: simd_quatf(angle: yawOffset, axis: F3(0, 1, 0)))
                player.composeGlobals(from: root)
            }
            if leanJoint >= 0, abs(leanRoll) > 1e-5 || abs(leanPitch) > 1e-5 {
                let facing = simd_quatf(angle: yawOffset, axis: F3(0, 1, 0))
                let forward = facing.act(F3(0, 0, 1)), side = facing.act(F3(1, 0, 0))
                rotateGlobal(player, leanJoint, by: simd_quatf(angle: leanRoll, axis: forward) * simd_quatf(angle: leanPitch, axis: side))
                player.composeGlobals(from: leanJoint)
            }
            if moving || abs(headingVelocity) > 0.01 || abs(leanRoll) > 0.002 || abs(leanPitch) > 0.002 { settled = false }
        }
        if let ik = spec.footIK, !legs.isEmpty, ik.weight > 0 {
            if !solveFeet(ik, player: player, skel: skel, dt: dt) { settled = false }
        }
        if let look = spec.lookAt, !lookJoints.isEmpty {
            if !solveLook(look, player: player, dt: dt) { settled = false }
        }
        if !chains.isEmpty {
            if !solveSprings(player: player, dt: dt) { settled = false }
        }
        active = !settled
    }

    private func solveFeet(_ ik: RigFootIK, player: AnimationPlayer3D, skel: Skeleton3D, dt: Float) -> Bool {
        let k = dt > 0 ? RigMath.approach(dt, rate: 16) : 0
        var animated: [F3] = []
        var footRotations: [simd_quatf] = []
        var lowest: Float = .greatestFiniteMagnitude
        var settled = true
        for i in legs.indices {
            let foot = RigMath.translation(player.globalPose[legs[i].foot])
            animated.append(foot)
            footRotations.append(RigMath.rotation(player.globalPose[legs[i].foot]))
            let footWorld = RigMath.point(instance, foot)
            let flat = RigMath.point(instance, F3(foot.x, 0, foot.z)).y
            let hipWorld = RigMath.point(instance, RigMath.translation(player.globalPose[legs[i].hip]))
            var offset: Float = legs[i].offset
            var normal = legs[i].normal
            if let probe {
                offset = 0
                normal = F3(0, 1, 0)
                if let hit = probe(footWorld.x, footWorld.z, max(hipWorld.y, flat + ik.maxStep) + 0.05, flat - ik.maxStep * 2 - 0.05) {
                    offset = max(-ik.maxStep, min(ik.maxStep, hit.height - flat)) * ik.weight
                    normal = RigMath.normalized(RigMath.direction(inverse, hit.normal), F3(0, 1, 0))
                    if normal.y < 0 { normal = -normal }
                }
            }
            if !legs[i].settled {
                legs[i].offset = offset
                legs[i].normal = normal
                legs[i].settled = true
            } else if dt > 0 {
                legs[i].offset += (offset - legs[i].offset) * k
                legs[i].normal = RigMath.normalized(legs[i].normal + (normal - legs[i].normal) * k, F3(0, 1, 0))
            }
            if abs(offset - legs[i].offset) > 0.002 { settled = false }
            lowest = min(lowest, legs[i].offset)
        }
        let pelvisTarget = lowest.isFinite ? lowest : 0
        if !feetReady {
            pelvisOffset = pelvisTarget
            feetReady = true
        } else if dt > 0 {
            pelvisOffset += (pelvisTarget - pelvisOffset) * k
        }
        if abs(pelvisTarget - pelvisOffset) > 0.002 { settled = false }
        if pelvis >= 0, abs(pelvisOffset) > 1e-6 {
            translateGlobal(player, pelvis, by: RigMath.direction(inverse, F3(0, pelvisOffset, 0)))
            player.composeGlobals(from: pelvis)
        }
        let facing = simd_quatf(angle: yawOffset, axis: F3(0, 1, 0))
        let kneeHint = facing.act(F3(0, 0, 1))
        let maxTilt = ik.tilt * .pi / 180
        for i in legs.indices {
            let leg = legs[i]
            let targetWorld = RigMath.point(instance, animated[i]) + F3(0, leg.offset, 0)
            let target = RigMath.point(inverse, targetWorld)
            solveTwoBone(player, hip: leg.hip, knee: leg.knee, foot: leg.foot, target: target, hint: kneeHint)
            player.composeGlobals(from: leg.hip)
            if ik.align {
                let up = F3(0, 1, 0)
                let tilt = RigMath.limited(RigMath.fromTo(up, leg.normal), maxAngle: maxTilt * ik.weight)
                setGlobalRotation(player, leg.foot, simd_normalize(tilt * footRotations[i]))
                player.composeGlobals(from: leg.foot)
            }
            if ik.events || ik.dust != nil {
                let footWorld = RigMath.point(instance, RigMath.translation(player.globalPose[leg.foot]))
                let height = footWorld.y
                let ground = RigMath.point(instance, F3(animated[i].x, 0, animated[i].z)).y + leg.offset
                let rest = abs(RigMath.direction(instance, F3(0, leg.ankle, 0)).y)
                let lift = height - ground - rest
                let threshold = max(0.015, rest * 0.25)
                if legs[i].contact {
                    if lift > threshold * 2 { legs[i].contact = false }
                } else if lift < threshold {
                    legs[i].contact = true
                    if moving && dt > 0 && ik.events && player.pendingEvents.count < 16 {
                        player.pendingEvents.append(("footstep", leg.name))
                    }
                    if moving && dt > 0 && ik.dust != nil && footsteps.count < 8 {
                        footsteps.append(F3(footWorld.x, ground, footWorld.z))
                    }
                }
            }
        }
        return settled
    }

    private func solveTwoBone(_ player: AnimationPlayer3D, hip: Int, knee: Int, foot: Int, target: F3, hint: F3) {
        let a = RigMath.translation(player.globalPose[hip])
        let b = RigMath.translation(player.globalPose[knee])
        let c = RigMath.translation(player.globalPose[foot])
        let lab = simd_length(b - a), lcb = simd_length(c - b)
        guard lab > 1e-5, lcb > 1e-5 else { return }
        let eps: Float = 1e-3
        let lat = max(eps, min(simd_length(target - a), lab + lcb - eps))
        let ac = RigMath.normalized(c - a, F3(0, -1, 0))
        let ab = RigMath.normalized(b - a, F3(0, -1, 0))
        let ba = RigMath.normalized(a - b, F3(0, 1, 0))
        let bc = RigMath.normalized(c - b, F3(0, -1, 0))
        let at = RigMath.normalized(target - a, ac)
        let acAb0 = acos(max(-1, min(1, simd_dot(ac, ab))))
        let baBc0 = acos(max(-1, min(1, simd_dot(ba, bc))))
        let acAt0 = acos(max(-1, min(1, simd_dot(ac, at))))
        let acAb1 = acos(max(-1, min(1, (lcb * lcb - lab * lab - lat * lat) / (-2 * lab * lat))))
        let baBc1 = acos(max(-1, min(1, (lat * lat - lab * lab - lcb * lcb) / (-2 * lab * lcb))))
        var bend = simd_cross(ac, ab)
        if simd_length(bend) < 0.05 { bend = simd_cross(ac, hint) }
        let axis0 = RigMath.normalized(bend, F3(1, 0, 0))
        let axis1 = RigMath.normalized(simd_cross(ac, at), axis0)
        let aInverse = RigMath.rotation(player.globalPose[hip]).inverse
        let bInverse = RigMath.rotation(player.globalPose[knee]).inverse
        let r0 = simd_quatf(angle: acAb1 - acAb0, axis: aInverse.act(axis0))
        let r1 = simd_quatf(angle: baBc1 - baBc0, axis: bInverse.act(axis0))
        let r2 = acAt0 > 1e-6 ? simd_quatf(angle: acAt0, axis: aInverse.act(axis1)) : RigMath.identity
        player.localR[hip] = simd_normalize(simd_quatf(vector: player.localR[hip]) * r0 * r2).vector
        player.localR[knee] = simd_normalize(simd_quatf(vector: player.localR[knee]) * r1).vector
    }

    private func solveLook(_ look: RigLookAt, player: AnimationPlayer3D, dt: Float) -> Bool {
        guard let head = lookJoints.last else { return true }
        let facing = simd_quatf(angle: yawOffset, axis: F3(0, 1, 0))
        var yaw: Float = 0, pitch: Float = 0, want: Float = 0
        if let targetWorld = lookTarget {
            let headPosition = RigMath.translation(player.globalPose[head])
            let local = facing.inverse.act(RigMath.normalized(RigMath.point(inverse, targetWorld) - headPosition, F3(0, 0, 1)))
            let rawYaw = atan2(local.x, local.z)
            let rawPitch = asin(max(-1, min(1, local.y)))
            let yawLimit = look.limits.x * .pi / 180, pitchLimit = look.limits.y * .pi / 180
            yaw = max(-yawLimit, min(yawLimit, rawYaw))
            pitch = max(-pitchLimit, min(pitchLimit, rawPitch))
            let beyond = max(0, abs(rawYaw) - yawLimit - 0.5)
            want = look.weight * max(0, 1 - beyond / 0.6)
        }
        if !lookSettled || look.smoothing <= 0 {
            lookYaw = yaw
            lookPitch = pitch
            lookWeight = want
            lookSettled = true
        } else if dt > 0 {
            let k = RigMath.approach(dt, rate: 1 / max(look.smoothing, 0.01))
            lookYaw += (yaw - lookYaw) * k
            lookPitch += (pitch - lookPitch) * k
            lookWeight += (want - lookWeight) * k
        }
        let settled = abs(yaw - lookYaw) < 0.002 && abs(pitch - lookPitch) < 0.002 && abs(want - lookWeight) < 0.002
        guard lookWeight > 1e-4 else { return settled }
        let direction = facing.act(F3(sin(lookYaw) * cos(lookPitch), sin(lookPitch), cos(lookYaw) * cos(lookPitch)))
        let count = lookJoints.count
        for (k, j) in lookJoints.enumerated() {
            let share = lookWeight / Float(count - k)
            let current = RigMath.rotation(player.globalPose[j]).act(lookForward[k])
            let q = RigMath.fromTo(current, direction)
            rotateGlobal(player, j, by: simd_slerp(RigMath.identity, q, share))
            player.composeGlobals(from: j)
        }
        let yawLimit = look.limits.x * .pi / 180
        for (k, j) in eyeJoints.enumerated() {
            let current = RigMath.rotation(player.globalPose[j]).act(eyeForward[k])
            let q = RigMath.limited(RigMath.fromTo(current, direction), maxAngle: min(yawLimit, 0.6))
            rotateGlobal(player, j, by: simd_slerp(RigMath.identity, q, lookWeight))
        }
        for j in eyeJoints { player.composeGlobals(from: j) }
        return settled
    }

    private func solveSprings(player: AnimationPlayer3D, dt: Float) -> Bool {
        var settled = true
        let animatedLocal = player.localR
        var steps = 0
        if dt > 0.5 {
            for i in chains.indices { chains[i].tails = [] }
        } else if dt > 0 {
            springClock += dt
            steps = min(Self.maxSpringSteps, Int(springClock / Self.springStep))
            springClock -= Float(steps) * Self.springStep
            if springClock > Self.springStep { springClock = 0 }
        }
        for c in chains.indices {
            var chain = chains[c]
            let rootNow = RigMath.point(instance, RigMath.translation(player.globalPose[chain.joints[0]]))
            if chain.tails.count != chain.axes.count {
                chain.tails = []
                for k in 0 ..< chain.axes.count {
                    chain.tails.append(RigMath.point(instance, RigMath.translation(player.globalPose[chain.joints[k + 1]])))
                }
                chain.previous = chain.tails
                chain.rootWorld = rootNow
            }
            let rootThen = chain.rootWorld
            let spec = chain.spec
            let wind = spec.sceneWind ? sceneWind : spec.wind
            for s in 0 ..< steps {
                let lag = (rootThen - rootNow) * (1 - Float(s + 1) / Float(steps))
                let t = time - Float(steps - s - 1) * Self.springStep
                let gust: Float = 0.7 + 0.3 * sin(t * 1.7 + Float(c) * 1.3) * sin(t * 0.63 + 0.4)
                let h = Self.springStep
                for k in 0 ..< chain.axes.count {
                    let j = chain.joints[k]
                    let head = RigMath.point(instance, RigMath.translation(player.globalPose[j])) + lag
                    let parent = parentRotation(player, j), animatedGlobal = parent * simd_quatf(vector: animatedLocal[j])
                    let restModel = animatedGlobal.act(chain.axes[k])
                    let rest = RigMath.normalized(RigMath.direction(instance, restModel), F3(0, -1, 0))
                    let length = simd_length(RigMath.direction(instance, restModel * chain.lengths[k]))
                    let tail = chain.tails[k]
                    var next = tail + (tail - chain.previous[k]) * (1 - spec.damping)
                    next += rest * spec.stiffness * h + (spec.gravity + wind * gust) * h
                    next = head + RigMath.normalized(next - head, rest) * length
                    chain.previous[k] = tail
                    chain.tails[k] = next
                    let wanted = RigMath.normalized(RigMath.direction(inverse, next - head), restModel)
                    setGlobalRotation(player, j, simd_normalize(RigMath.fromTo(restModel, wanted) * animatedGlobal), parent: parent)
                    if k + 1 < chain.axes.count { player.composeGlobals(chain.joints[k ... k + 1]) }
                }
            }
            if steps == 0 {
                for k in 0 ..< chain.axes.count {
                    let j = chain.joints[k]
                    let head = RigMath.point(instance, RigMath.translation(player.globalPose[j]))
                    let parent = parentRotation(player, j), animatedGlobal = parent * simd_quatf(vector: animatedLocal[j])
                    let restModel = animatedGlobal.act(chain.axes[k])
                    let wanted = RigMath.normalized(RigMath.direction(inverse, chain.tails[k] - head), restModel)
                    setGlobalRotation(player, j, simd_normalize(RigMath.fromTo(restModel, wanted) * animatedGlobal), parent: parent)
                    if k + 1 < chain.axes.count { player.composeGlobals(chain.joints[k ... k + 1]) }
                }
            }
            player.composeGlobals(from: chain.joints[0])
            chain.rootWorld = rootNow
            for k in chain.tails.indices where simd_length(chain.tails[k] - chain.previous[k]) > 0.0005 { settled = false }
            if simd_length(wind) > 1e-4 { settled = false }
            chains[c] = chain
        }
        return settled
    }
}
