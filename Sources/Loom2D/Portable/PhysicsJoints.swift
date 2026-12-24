import Foundation
import LoomCore
import LoomSIMD

protocol P2RopeDrawing: AnyObject {
    func remove()
}

extension LoomPhysicsSimulation {
    func vec(_ v: Value?) -> V2? { P2Spec.vec(v) }

    var jointLimit: Int {
        min(Loom2D.maxJointsPerWorld[host?.trust ?? .untrusted] ?? 100, host?.effectBudget?.joints ?? .max)
    }

    func syncJoints() -> Bool {
        if !records.isEmpty {
            for k in records.indices where !records[k].anchorId.isEmpty && records[k].target < 0 {
                guard let a = anchors[records[k].anchorId] else { continue }
                let p = records[k].base + (V2(Float(a.x), Float(a.y)) - records[k].origin) / config.scale
                guard p != records[k].localA else { continue }
                records[k].localA = p
                for j in anchorJoints(records[k]) { world.setJointAnchorA(j, p) }
            }
        }
        guard pendingJoints else { return false }
        pendingJoints = false
        var byId: [String: Int32] = [:]
        for b in bodies where !b.element.style.id.isEmpty { byId[b.element.style.id] = b.id }
        var existing: [Int32: Set<Int>] = [:]
        for r in records { existing[r.owner, default: []].insert(r.slot) }
        let limit = jointLimit
        var built = false
        for i in bodies.indices where !bodies[i].jointsBuilt {
            guard case let .list(items) = bodies[i].joint else { bodies[i].jointsBuilt = true; continue }
            var targets: [Int: (Int32, String)] = [:]
            var complete = true
            for (slot, item) in items.prefix(16).enumerated() where !bodies[i].brokenJoints.contains(slot) {
                guard case let .record(r) = item else { continue }
                let to = r["to"]?.asString ?? ""
                if to.isEmpty { targets[slot] = (-1, "") }
                else if let t = byId[to], t != bodies[i].id { targets[slot] = (t, "") }
                else if anchors[to] != nil { targets[slot] = (-1, to) }
                else { complete = false }
            }
            bodies[i].jointsBuilt = complete
            if !complete { pendingJoints = true }
            for (slot, item) in items.prefix(16).enumerated() {
                guard stats.joints < limit else { break }
                guard case let .record(r) = item, let (target, anchorId) = targets[slot],
                      existing[bodies[i].id]?.contains(slot) != true else { continue }
                if build(owner: bodies[i], r, target: target, anchorId: anchorId, slot: slot) {
                    built = true
                    existing[bodies[i].id, default: []].insert(slot)
                }
            }
        }
        return built
    }

    func dropJoints(owner: Int32) {
        var k = records.count - 1
        while k >= 0 {
            if records[k].owner == owner { destroy(at: k) }
            k -= 1
        }
    }

    func dropJoints(touching body: Int32) {
        var rebuild = Set<Int32>()
        var k = records.count - 1
        while k >= 0 {
            let r = records[k]
            if r.owner == body || r.target == body {
                if r.owner != body { rebuild.insert(r.owner) }
                destroy(at: k)
            }
            k -= 1
        }
        guard !rebuild.isEmpty else { return }
        for i in bodies.indices where rebuild.contains(bodies[i].id) {
            bodies[i].jointsBuilt = false
        }
        pendingJoints = true
    }

    func anchorJoints(_ r: JointRecord) -> ArraySlice<Int32> { r.joints.prefix(r.links.isEmpty ? 1 : 2) }

    func destroy(at k: Int) {
        let r = records[k]
        for j in r.joints { world.destroyJoint(j) }
        for l in r.links { world.destroyBody(l) }
        if let drawing = r.drawing { ropeReleased(drawing) }
        stats.joints -= r.count
        records.remove(at: k)
    }

    func followLayout(_ owner: Int32, _ start: CGPoint) {
        let p = V2(Float(start.x), Float(start.y))
        for k in records.indices where records[k].owner == owner && records[k].follows {
            let a = records[k].base + (p - records[k].origin) / config.scale
            guard a != records[k].localA else { continue }
            records[k].localA = a
            for j in anchorJoints(records[k]) { world.setJointAnchorA(j, a) }
        }
    }

    func isRound(_ body: Int32) -> Bool {
        guard let i = byBody[body], bodies.indices.contains(i) else { return false }
        if case let .record(r) = bodies[i].spec, let shape = r["shape"]?.asString { return shape == "circle" }
        return bodies[i].element.kind == .circle
    }

    func build(owner b: Body, _ r: LoomRecord, target: Int32, anchorId: String, slot: Int) -> Bool {
        let s = config.scale
        let kind = r["kind"]?.asString ?? "spring"
        let limit = jointLimit
        let B = b.id
        let xfB = world.transform(B)
        let at = (vec(r["at"]) ?? .zero) / s
        let pB = xfB.apply(at)
        let A = target >= 0 ? target : world.groundBody
        let xfA = world.transform(A)
        let offset = vec(r["anchor"]) ?? .zero
        var follows = false
        var origin = V2.zero
        let pA: V2
        if target >= 0 {
            pA = xfA.apply(offset / s)
        } else if !anchorId.isEmpty, let a = anchors[anchorId] {
            origin = V2(Float(a.x), Float(a.y))
            pA = (origin + offset) / s
        } else if r["anchor"] != nil {
            pA = offset / s
        } else {
            follows = true
            let start = CGPoint(x: b.layoutCenter.x + b.element.style.offsetX, y: b.layoutCenter.y + b.element.style.offsetY)
            origin = V2(Float(start.x), Float(start.y))
            pA = origin / s + at
        }
        let dist = length(pB - pA)
        let gravity = max(10, length(world.gravity))
        let massB = max(world.mass(B), 0.01)
        func num(_ key: String) -> Float? {
            let bound: Double
            switch key {
            case "hertz": bound = 120
            case "damping": bound = 100
            case "torque": bound = 1e6
            case "motor": bound = 7200
            default: bound = 20_000
            }
            return r[key]?.clampedFloat(limit: bound)
        }
        var d: P2JointDef
        let pivot = pB
        switch kind {
        case "revolute", "weld", "prismatic", "wheel":
            let type: P2JointType = kind == "revolute" ? .revolute : (kind == "weld" ? .weld : (kind == "prismatic" ? .prismatic : .wheel))
            let onChassis = type == .wheel && target >= 0 && isRound(A) && !isRound(B)
            let (frame, xfFrame, xfWheel, pin) = onChassis ? (B, xfB, xfA, pA) : (A, xfA, xfB, pivot)
            d = P2JointDef(type: type, bodyA: frame, bodyB: onChassis ? A : B)
            d.localAnchorA = xfFrame.invApply(pin)
            d.localAnchorB = xfWheel.invApply(pin)
            d.referenceAngle = xfWheel.angle - xfFrame.angle
            let linear = kind == "prismatic" || kind == "wheel"
            let unit: Float = linear ? 1 / s : .pi / 180
            if let lo = num("lower") { d.enableLimit = true; d.lower = lo * unit; d.upper = p2MaxMagnitude }
            if let up = num("upper") { d.enableLimit = true; d.upper = up * unit; if num("lower") == nil { d.lower = -p2MaxMagnitude } }
            if let m = num("motor") {
                d.enableMotor = true
                d.motorSpeed = kind == "prismatic" ? m / s : m * .pi / 180
                d.maxMotorTorque = max(0, num("torque") ?? 200 * massB * gravity)
            }
            if linear {
                let axis = vec(r["axis"]) ?? (kind == "wheel" ? V2(0, 1) : V2(1, 0))
                d.localAxisA = invRotate(xfFrame.q, length(axis) > 0 ? normalize(axis) : V2(0, 1))
            }
            if kind == "weld" {
                d.linearHertz = max(0, num("hertz") ?? 0)
                d.angularHertz = d.linearHertz
                d.dampingRatio = max(0, num("damping") ?? 1)
            } else if kind == "wheel" || num("hertz") != nil {
                d.enableSpring = kind == "wheel" || num("hertz") != nil
                d.hertz = max(0, num("hertz") ?? 4)
                d.dampingRatio = max(0, num("damping") ?? 0.7)
            }
        case "motor":
            d = P2JointDef(type: .motor, bodyA: A, bodyB: B)
            d.linearOffset = xfA.invApply(xfB.p)
            d.angularOffset = xfB.angle - xfA.angle
            d.linearHertz = max(0, num("hertz") ?? 6)
            d.angularHertz = d.linearHertz
            d.dampingRatio = max(0, num("damping") ?? 0.7)
            d.maxForce = max(0, num("force") ?? 100 * massB * gravity)
            d.maxTorque = max(0, num("torque") ?? 100 * massB * gravity)
            if let motor = num("motor") { d.angularOffset = motor * .pi / 180 }
        case "mouse":
            d = P2JointDef(type: .mouse, bodyA: -1, bodyB: B)
            d.localAnchorB = at
            d.target = pA
            d.hertz = max(0, num("hertz") ?? 6)
            d.dampingRatio = max(0, num("damping") ?? 0.7)
            d.maxForce = max(0, num("force") ?? 1000 * massB * gravity)
        case "gear", "pulley":
            guard target >= 0, world.bodyType(A) == .dynamic || world.bodyType(B) == .dynamic else { return false }
            let ratio = P2Spec.float(r["ratio"], 1, 0.05...20)
            let coupling: P2Coupling
            if kind == "gear" {
                coupling = .init(kind: .gear, ratio: ratio, reference: 0, angleA: xfA.angle, angleB: xfB.angle)
            } else {
                let guideA = (vec(r["anchor"]) ?? (xfA.p * s + V2(0, -100))) / s
                let guideB = (vec(r["pulleyAnchor"]) ?? (xfB.p * s + V2(0, -100))) / s
                let total = length(xfA.p - guideA) + ratio * length(xfB.p - guideB)
                coupling = .init(kind: .pulley(guideA, guideB), ratio: ratio, reference: total)
            }
            let threshold = P2Spec.float(r["breakImpulse"], 0, 0...1_000_000)
            records.append(JointRecord(owner: B, target: A, anchorId: "", follows: false, origin: .zero, joints: [],
                                       breakImpulse: threshold, coupling: coupling, slot: slot))
            stats.joints += 1
            hasCouplings = true
            hasBreakableJoints = hasBreakableJoints || threshold > 0
            return true
        default:
            d = P2JointDef(type: .distance, bodyA: A, bodyB: B)
            d.localAnchorA = xfA.invApply(pA)
            d.localAnchorB = at
            let len = num("length").map { max(0, $0) / s } ?? dist
            d.length = len
            switch kind {
            case "distance":
                if num("min") != nil || num("max") != nil {
                    d.enableSpring = true
                    d.hertz = 0
                }
            case "rope":
                d.enableSpring = true
                d.hertz = 0
                d.minLength = 0
                d.maxLength = num("max").map { max(0, $0) / s } ?? max(len, 0.01)
            default:
                d.enableSpring = true
                d.hertz = max(0, num("hertz") ?? 4)
                d.dampingRatio = max(0, num("damping") ?? 0.5)
            }
            if let mn = num("min") { d.minLength = max(0, mn) / s; d.enableLimit = true }
            if kind != "rope", let mx = num("max") { d.maxLength = max(d.minLength, mx / s) }
        }
        d.collideConnected = r["collide"]?.isTruthy ?? false
        var rec = JointRecord(owner: B, target: target, anchorId: target < 0 ? anchorId : "", follows: follows, origin: origin, joints: [])
        rec.slot = slot
        rec.breakImpulse = P2Spec.float(r["breakImpulse"], 0, 0...1_000_000)
        rec.localA = d.localAnchorA
        rec.base = d.localAnchorA
        let links = kind == "rope" ? Int(max(0, min(64, num("links") ?? 0))) : 0
        if links >= 2 {
            guard stats.joints + links + 2 <= limit, world.bodyCount + links <= config.maxBodies else { return false }
            buildChain(&rec, r, A: A, B: B, pA: pA, pB: pB, links: links, maxLength: d.maxLength)
        } else {
            let j = world.createJoint(d)
            guard j >= 0 else { return false }
            rec.joints = [j]
        }
        stats.joints += rec.count
        hasBreakableJoints = hasBreakableJoints || rec.breakImpulse > 0
        records.append(rec)
        return true
    }

    func buildChain(_ rec: inout JointRecord, _ r: LoomRecord, A: Int32, B: Int32, pA: V2, pB: V2, links: Int, maxLength: Float) {
        let s = config.scale
        let width = Float(max(1, min(40, r["width"]?.asDouble ?? 3))) / s
        let total = max(length(pB - pA), Float(links) * width)
        let u = length(pB - pA) > 0.001 ? normalize(pB - pA) : V2(0, 1)
        let half = total / Float(links) / 2
        let angle = atan2(u.y, u.x)
        var sd = P2ShapeDef(density: 0.5, friction: 0.4, restitution: 0)
        sd.categoryBits = 0x8000_0000
        sd.maskBits = ~UInt32(0x8000_0000)
        sd.events = false
        var prev = A
        var point = pA
        for k in 0..<links {
            let c = pA + u * (half * Float(2 * k + 1))
            var bd = P2BodyDef(type: .dynamic, position: c, angle: angle)
            bd.linearDamping = 0.1
            bd.angularDamping = 0.5
            let link = world.createBody(bd)
            world.addShape(link, .capsule(V2(-max(half - width / 2, 0.001), 0), V2(max(half - width / 2, 0.001), 0), radius: width / 2), sd)
            rec.links.append(link)
            var jd = P2JointDef(type: .revolute, bodyA: prev, bodyB: link)
            jd.localAnchorA = world.transform(prev).invApply(point)
            jd.localAnchorB = world.transform(link).invApply(point)
            jd.referenceAngle = world.angle(link) - world.angle(prev)
            let j = world.createJoint(jd)
            if j >= 0 { rec.joints.append(j) }
            prev = link
            point = c + u * half
        }
        var last = P2JointDef(type: .revolute, bodyA: prev, bodyB: B)
        last.localAnchorA = world.transform(prev).invApply(point)
        last.localAnchorB = world.transform(B).invApply(pB)
        last.referenceAngle = world.angle(B) - world.angle(prev)
        let j = world.createJoint(last)
        if j >= 0 { rec.joints.append(j) }
        var rope = P2JointDef(type: .distance, bodyA: A, bodyB: B)
        rope.localAnchorA = world.transform(A).invApply(pA)
        rope.localAnchorB = world.transform(B).invApply(pB)
        rope.enableSpring = true
        rope.hertz = 0
        rope.minLength = 0
        rope.maxLength = max(total, maxLength < .greatestFiniteMagnitude ? min(maxLength, total * 1.5) : total) * 1.01
        rope.length = rope.maxLength
        let rj = world.createJoint(rope)
        if rj >= 0 { rec.joints.insert(rj, at: 0) }
        rec.linkHalf = half
        rec.linkWidth = width * s
        rec.color = r["color"]
        rec.drawing = ropeDrawing(rec)
    }

    func linePoints(_ r: JointRecord, alpha: Float) -> [CGPoint] {
        let s = CGFloat(config.scale)
        let first = world.interpolatedTransform(r.target >= 0 ? r.target : world.groundBody, alpha: alpha).apply(r.localA)
        let ends = r.links.map { world.interpolatedTransform($0, alpha: alpha).apply(V2(r.linkHalf, 0)) }
        return ([first] + ends).map { CGPoint(x: CGFloat($0.x) * s, y: CGFloat($0.y) * s) }
    }
}

struct P2Coupling {
    enum Kind { case gear, pulley(V2, V2) }
    var kind: Kind
    var ratio: Float
    var reference: Float
    var angleA: Float = 0
    var angleB: Float = 0
    var impulse: Float = 0
}

extension LoomPhysicsSimulation {
    func solveCouplings(_ h: Float) {
        for i in records.indices {
            guard var c = records[i].coupling else { continue }
            let a = records[i].target, b = records[i].owner
            guard world.isAwake(a) || world.isAwake(b) else { continue }
            switch c.kind {
            case .gear:
                let a1 = world.angle(a), b1 = world.angle(b)
                let tau = 2 * Float.pi
                c.reference += (a1 - c.angleA).remainder(dividingBy: tau) + c.ratio * (b1 - c.angleB).remainder(dividingBy: tau)
                (c.angleA, c.angleB) = (a1, b1)
                let ia = world.inertia(a), ib = world.inertia(b)
                let weight = (ia > 0 ? 1 / ia : 0) + (ib > 0 ? c.ratio * c.ratio / ib : 0)
                guard weight > 0 else { continue }
                let speed = world.angularVelocity(a) + c.ratio * world.angularVelocity(b)
                let impulse = -(speed + min(max(c.reference * 0.16 / h, -20), 20)) / weight
                world.applyAngularImpulse(a, impulse)
                world.applyAngularImpulse(b, impulse * c.ratio)
                c.impulse = abs(impulse)
            case let .pulley(guideA, guideB):
                let da = world.position(a) - guideA, db = world.position(b) - guideB
                let la = length(da), lb = length(db)
                guard la > 0.001, lb > 0.001 else { continue }
                let ua = da / la, ub = db / lb
                let ma = world.mass(a), mb = world.mass(b)
                let weight = (ma > 0 ? 1 / ma : 0) + (mb > 0 ? c.ratio * c.ratio / mb : 0)
                guard weight > 0 else { continue }
                let speed = dot(world.linearVelocity(a), ua) + c.ratio * dot(world.linearVelocity(b), ub)
                let error = la + c.ratio * lb - c.reference
                let impulse = -(speed + min(max(error * 0.16 / h, -20), 20)) / weight
                world.applyLinearImpulse(a, ua * impulse)
                world.applyLinearImpulse(b, ub * (impulse * c.ratio))
                c.impulse = abs(impulse)
            }
            records[i].coupling = c
        }
    }
}
