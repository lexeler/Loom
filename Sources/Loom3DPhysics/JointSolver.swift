import Foundation
import LoomSIMD
import LoomWorkers

struct P3V3W {
    var x = FW(), y = FW(), z = FW()

    subscript(lane: Int) -> V3 {
        @inline(__always) get { V3(x[lane], y[lane], z[lane]) }
        @inline(__always) set { x[lane] = newValue.x; y[lane] = newValue.y; z[lane] = newValue.z }
    }

    @inline(__always) static func + (a: Self, b: Self) -> Self { Self(x: a.x + b.x, y: a.y + b.y, z: a.z + b.z) }
    @inline(__always) static func - (a: Self, b: Self) -> Self { Self(x: a.x - b.x, y: a.y - b.y, z: a.z - b.z) }
    @inline(__always) static func * (s: FW, v: Self) -> Self { Self(x: s * v.x, y: s * v.y, z: s * v.z) }
    @inline(__always) static prefix func - (v: Self) -> Self { Self(x: -v.x, y: -v.y, z: -v.z) }

    @inline(__always) func dot(_ b: Self) -> FW { x * b.x + y * b.y + z * b.z }
    @inline(__always) func cross(_ b: Self) -> Self { Self(x: y * b.z - z * b.y, y: z * b.x - x * b.z, z: x * b.y - y * b.x) }
    @inline(__always) func or(_ b: Self, where mask: SIMDMask<IW>) -> Self {
        Self(x: x.replacing(with: b.x, where: mask), y: y.replacing(with: b.y, where: mask), z: z.replacing(with: b.z, where: mask))
    }
}

struct P3M3W {
    var c0 = P3V3W(), c1 = P3V3W(), c2 = P3V3W()

    @inline(__always) static func * (m: Self, v: P3V3W) -> P3V3W { v.x * m.c0 + v.y * m.c1 + v.z * m.c2 }
}

struct P3QuatW {
    var v = P3V3W(), w = FW()

    init() {}
    @inline(__always) init(v: P3V3W, w: FW) { self.v = v; self.w = w }
    @inline(__always) init(_ rows: (FW, FW, FW, FW)) { v = P3V3W(x: rows.0, y: rows.1, z: rows.2); w = rows.3 }

    @inline(__always) mutating func set(_ lane: Int, _ q: Quat) { v[lane] = q.imag; w[lane] = q.real }
    @inline(__always) var conjugate: Self { Self(v: -v, w: w) }
    @inline(__always) static func * (a: Self, b: Self) -> Self {
        Self(v: a.w * b.v + b.w * a.v + a.v.cross(b.v), w: a.w * b.w - a.v.dot(b.v))
    }
    @inline(__always) func rotate(_ p: P3V3W) -> P3V3W {
        let t = FW(repeating: 2) * v.cross(p)
        return p + w * t + v.cross(t)
    }
}

struct P3JointKind {
    static let motor: Int32 = 1
    static let spring: Int32 = 2
    static let limit: Int32 = 4
    static let count: Int32 = 48

    static func key(_ j: P3Joint) -> Int32 {
        Int32(j.type.rawValue) << 3 | (j.motorEnabled ? motor : 0) | (j.hasSpring ? spring : 0) | (j.enableLimit ? limit : 0)
    }
}

struct P3JointSlot {
    static let linear = 0
    static let angular = 3
    static let axial = 6
    static let lower = 7
    static let upper = 8
    static let spring = 9
    static let count = 10
}

struct P3JointPlace {
    var joint: Int32 = -1
    var kind: Int32 = 0
    var level: Int32 = 0
}

struct P3JointBundle {
    var a = IW(), b = IW()
    var joint = IW(repeating: -1)
    var writeA: UInt32 = 0
    var writeB: UInt32 = 0
    var type = P3JointType.ball
    var hasMotor = false
    var hasSpring = false
    var hasLimit = false
    var lanes: Int32 = 0
    var firstRow: Int32 = 0
    var endRow: Int32 = 0
    var mA = FW(), mB = FW()
    var IA = P3M3W(), IB = P3M3W()
    var rA0 = P3V3W(), rB0 = P3V3W(), axisA0 = P3V3W(), axisB0 = P3V3W(), dCenter = P3V3W()
    var qA0 = P3QuatW(), qB0 = P3QuatW(), rest = P3QuatW(), localAxis = P3V3W()
    var length = FW(), lower = FW(), upper = FW(), speed = FW(), force = FW()
    var springRate = FW(), springMass = FW(), springImpulse = FW()
    var armA = P3V3W(), armB = P3V3W(), axis = P3V3W(), u1 = P3V3W(), u2 = P3V3W()
    var pushA = P3V3W(), turnA = P3V3W(), pushB = P3V3W(), turnB = P3V3W()

    @inline(__always) var hasPoint: Bool { type == .ball || type == .hinge || type == .fixed }
}

struct P3JointGain {
    var bias = FW(), gain = FW(), decay = FW()
}

struct P3JointRow {
    var line: P3V3W
    var angularA: P3V3W
    var angularB: P3V3W
    var responseA: P3V3W
    var responseB: P3V3W
    var biased: P3JointGain
    var relaxed: P3JointGain
    var target: FW
    var lower: FW
    var upper: FW
    var impulse: Int
}

struct P3JointLine {
    var line: P3V3W
    var angularA: P3V3W
    var angularB: P3V3W
    var responseA: P3V3W
    var responseB: P3V3W
    var mass: FW

    @inline(__always) init(_ on: P3JointBundle, _ line: P3V3W, _ angularA: P3V3W, _ angularB: P3V3W) {
        self.line = line
        self.angularA = angularA
        self.angularB = angularB
        responseA = on.IA * angularA
        responseB = on.IB * angularB
        let k = on.mA + on.mB + angularA.dot(responseA) + angularB.dot(responseB)
        mass = FW().replacing(with: 1 / k, where: k .> 1e-12)
    }

    @inline(__always) mutating func flip() {
        line = -line
        angularA = -angularA
        angularB = -angularB
        responseA = -responseA
        responseB = -responseB
    }
}

struct P3JointRows {
    var rows: P3Buffer<P3JointRow>
    var impulses = 0
    let soft: P3Softness
    let h: Float

    @inline(__always) private mutating func append(_ line: P3JointLine, _ slot: Int, _ biased: P3JointGain, _ relaxed: P3JointGain, target: FW = FW(), lower: FW = FW(repeating: -.infinity), upper: FW = FW(repeating: .infinity)) {
        rows.append(P3JointRow(line: line.line, angularA: line.angularA, angularB: line.angularB, responseA: line.responseA, responseB: line.responseB,
                               biased: biased, relaxed: relaxed, target: target, lower: lower, upper: upper, impulse: impulses + slot))
    }

    @inline(__always) private func softened(_ C: FW, _ mass: FW) -> P3JointGain {
        P3JointGain(bias: C * soft.biasRate, gain: -soft.massScale * mass, decay: FW(repeating: soft.impulseScale).replacing(with: 0, where: mass .== 0))
    }

    @inline(__always) mutating func hold(_ slot: Int, _ line: P3JointLine, _ C: FW) {
        append(line, slot, softened(C, line.mass), P3JointGain(gain: -line.mass))
    }

    @inline(__always) mutating func drive(_ on: P3JointBundle, _ line: P3JointLine) {
        let gain = P3JointGain(gain: -line.mass)
        append(line, P3JointSlot.axial, gain, gain, target: on.speed, lower: -on.force, upper: on.force)
    }

    @inline(__always) mutating func spring(_ on: P3JointBundle, _ line: P3JointLine, _ C: FW) {
        let gain = P3JointGain(bias: C * on.springRate, gain: -on.springMass * line.mass, decay: on.springImpulse.replacing(with: 0, where: line.mass .== 0))
        append(line, P3JointSlot.spring, gain, gain)
    }

    @inline(__always) private mutating func stop(_ slot: Int, _ line: P3JointLine, _ C: FW) {
        let free = C .> 0, held = softened(C, line.mass)
        let ahead = P3JointGain(bias: FW().replacing(with: C / h, where: free), gain: -line.mass)
        append(line, slot, P3JointGain(bias: held.bias.replacing(with: ahead.bias, where: free), gain: held.gain.replacing(with: ahead.gain, where: free),
                                       decay: held.decay.replacing(with: 0, where: free)), ahead, lower: FW())
    }

    @inline(__always) mutating func limit(_ on: P3JointBundle, _ line: P3JointLine, _ position: FW) {
        var line = line
        stop(P3JointSlot.lower, line, position - on.lower)
        line.flip()
        stop(P3JointSlot.upper, line, on.upper - position)
    }
}

@inline(__always) private func tangentBasis(_ n: P3V3W) -> (P3V3W, P3V3W) {
    let zero = FW(), one = FW(repeating: 1), edge: Float = 0.57735
    let useX = simd_abs(n.x) .< edge, useY = simd_abs(n.y) .< edge
    let ex = zero.replacing(with: one, where: useX)
    let ey = zero.replacing(with: one, where: useY).replacing(with: zero, where: useX)
    let t1 = unit(n.cross(P3V3W(x: ex, y: ey, z: one - ex - ey)))
    return (t1, n.cross(t1))
}

@inline(__always) private func unit(_ v: P3V3W) -> P3V3W {
    let l = v.dot(v).squareRoot()
    return P3V3W(x: v.x / l, y: v.y / l, z: v.z / l)
}

@inline(__always) private func arc(_ y: FW, _ x: FW, lanes: Int32) -> FW {
    var out = FW()
    for lane in 0..<Int(lanes) { out[lane] = atan2(y[lane], x[lane]) }
    return out
}

extension P3World {
    func prepareJoints(h: Float, soft: P3Softness) {
        groupJoints()
        let joints = joints, states = states, sims = sims, impulses = jointImpulses, order = jointOrder
        var bundles = jointBundles
        bundles.removeAll()
        var k = 0
        while k < order.count {
            let first = order[k]
            var bundle = P3JointBundle()
            var lane = 0
            bundle.type = joints[first.joint].type
            bundle.hasMotor = first.kind & P3JointKind.motor != 0
            bundle.hasSpring = first.kind & P3JointKind.spring != 0
            bundle.hasLimit = first.kind & P3JointKind.limit != 0
            while lane < p3Lanes, k < order.count, order[k].level == first.level, order[k].kind == first.kind {
                prepareLane(&bundle, lane, order[k].joint, joints[order[k].joint], states, sims, h: h)
                lane += 1
                k += 1
            }
            bundle.lanes = Int32(lane)
            for empty in lane..<p3Lanes {
                bundle.a[empty] = bundle.a[0]
                bundle.b[empty] = bundle.b[0]
            }
            bundles.append(bundle)
        }
        jointBundles = bundles
        wideImpulses.removeAll()
        wideImpulses.resize(bundles.count * P3JointSlot.count, FW())
        let wide = wideImpulses
        for k in 0..<bundles.count {
            for lane in 0..<Int(bundles[k].lanes) {
                let base = Int(bundles[k].joint[lane]) * P3JointSlot.count
                for slot in 0..<P3JointSlot.count { wide[k * P3JointSlot.count + slot][lane] = impulses[base + slot] }
            }
        }
        placeJoints(h: h, soft: soft)
    }

    private func groupJoints() {
        let joints = joints, states = states
        var active = activeJoints, sort = jointSort, levels: Int32 = 0
        jointLevels.resize(states.count, 0)
        let next = jointLevels
        active.removeAll()
        sort.removeAll()
        for j in 0..<joints.count where joints[j].alive {
            let a = joints[j].bodyA, b = joints[j].bodyB
            guard (states[a].flags | states[b].flags) & P3BodyFlags.awake != 0 else { continue }
            active.append(Int32(j))
            next[a] = 0
            next[b] = 0
        }
        for k in 0..<active.count {
            let a = joints[active[k]].bodyA, b = joints[active[k]].bodyB
            let level = max(next[a], next[b])
            if states[a].flags & P3BodyFlags.dynamic != 0 { next[a] = level + 1 }
            if states[b].flags & P3BodyFlags.dynamic != 0 { next[b] = level + 1 }
            levels = max(levels, level + 1)
            sort.append(P3JointPlace(joint: active[k], kind: P3JointKind.key(joints[active[k]]), level: level))
        }
        jointOrder.resize(sort.count, P3JointPlace())
        jointStarts.resize(Int(max(levels, P3JointKind.count)) + 1, 0)
        let order = jointOrder, starts = jointStarts
        @inline(__always) func spread(_ from: P3Buffer<P3JointPlace>, _ to: P3Buffer<P3JointPlace>, _ buckets: Int32, _ bucket: (P3JointPlace) -> Int32) {
            for i in 0...buckets { starts[i] = 0 }
            for i in 0..<from.count { starts[bucket(from[i]) + 1] += 1 }
            for i in 0..<buckets { starts[i + 1] += starts[i] }
            for i in 0..<from.count {
                let place = bucket(from[i])
                to[starts[place]] = from[i]
                starts[place] += 1
            }
        }
        spread(sort, order, P3JointKind.count) { $0.kind }
        spread(order, sort, levels) { $0.level }
        activeJoints = active
        jointSort = order
        jointOrder = sort
    }

    @inline(__always) private func prepareLane(_ bundle: inout P3JointBundle, _ lane: Int, _ joint: Int32, _ jt: P3Joint, _ states: P3Buffer<P3BodyState>, _ sims: P3Buffer<P3BodySim>, h: Float) {
        let a = jt.bodyA, b = jt.bodyB, qA = sims[a].q, qB = sims[b].q
        @inline(__always) func inertia(_ body: Int32) -> M3 {
            guard sims[body].type == .dynamic else { return M3(0) }
            return states[body].flags & P3BodyFlags.awake != 0 ? sims[body].invInertiaWorld : worldInertia(sims[body].q, sims[body].invInertiaLocal)
        }
        bundle.joint[lane] = joint
        bundle.a[lane] = a
        bundle.b[lane] = b
        if sims[a].type == .dynamic {
            bundle.writeA |= 1 << UInt32(lane)
            bundle.mA[lane] = sims[a].invMass
        }
        if sims[b].type == .dynamic {
            bundle.writeB |= 1 << UInt32(lane)
            bundle.mB[lane] = sims[b].invMass
        }
        let IA = inertia(a), IB = inertia(b)
        bundle.IA.c0[lane] = IA.columns.0
        bundle.IA.c1[lane] = IA.columns.1
        bundle.IA.c2[lane] = IA.columns.2
        bundle.IB.c0[lane] = IB.columns.0
        bundle.IB.c1[lane] = IB.columns.1
        bundle.IB.c2[lane] = IB.columns.2
        bundle.rA0[lane] = rotate(qA, jt.localA - sims[a].localCenter)
        bundle.rB0[lane] = rotate(qB, jt.localB - sims[b].localCenter)
        bundle.axisA0[lane] = rotate(qA, jt.localAxisA)
        bundle.axisB0[lane] = rotate(qB, jt.localAxisB)
        bundle.dCenter[lane] = sims[b].c - sims[a].c
        bundle.qA0.set(lane, qA)
        bundle.qB0.set(lane, qB)
        bundle.rest.set(lane, jt.refQ.conjugate)
        bundle.localAxis[lane] = jt.localAxisA
        bundle.length[lane] = jt.length
        bundle.lower[lane] = jt.lower
        bundle.upper[lane] = jt.upper
        bundle.speed[lane] = jt.motorSpeed
        bundle.force[lane] = jt.maxMotorForce * h
        let spring = P3Softness(hertz: jt.hertz, zeta: jt.dampingRatio, h: h)
        bundle.springRate[lane] = spring.biasRate
        bundle.springMass[lane] = spring.massScale
        bundle.springImpulse[lane] = spring.impulseScale
    }

    func placeJoints(h: Float, soft: P3Softness) {
        let states = states, bundles = jointBundles
        var out = P3JointRows(rows: jointRows, soft: soft, h: h)
        out.rows.removeAll()
        for k in 0..<bundles.count {
            bundles[k].firstRow = Int32(out.rows.count)
            out.impulses = k * P3JointSlot.count
            place(&bundles[k], states, &out)
            bundles[k].endRow = Int32(out.rows.count)
        }
        jointRows = out.rows
    }

    @inline(__always) private func place(_ on: inout P3JointBundle, _ states: P3Buffer<P3BodyState>, _ out: inout P3JointRows) {
        let a = on.a, b = on.b, zero = P3V3W()
        let dqA = P3QuatW(transpose(states[a[0]].dq, states[a[1]].dq, states[a[2]].dq, states[a[3]].dq))
        let dqB = P3QuatW(transpose(states[b[0]].dq, states[b[1]].dq, states[b[2]].dq, states[b[3]].dq))
        let (ax, ay, az, _) = transpose(states[a[0]].dp4, states[a[1]].dp4, states[a[2]].dp4, states[a[3]].dp4)
        let (bx, by, bz, _) = transpose(states[b[0]].dp4, states[b[1]].dp4, states[b[2]].dp4, states[b[3]].dp4)
        let rA = dqA.rotate(on.rA0), rB = dqB.rotate(on.rB0)
        let reach = on.dCenter + P3V3W(x: bx, y: by, z: bz) - P3V3W(x: ax, y: ay, z: az) + rB
        let d = reach - rA, arm = d + rA, slides = on.type == .slider || on.type == .wheel
        on.armA = slides ? reach : rA
        on.armB = rB
        if on.type == .hinge || slides {
            on.axis = dqA.rotate(on.axisA0)
            (on.u1, on.u2) = tangentBasis(on.axis)
        }
        switch on.type {
        case .ball, .fixed: break
        case .distance:
            let len = d.dot(d).squareRoot()
            let n = P3V3W(x: d.x / len, y: d.y / len, z: d.z / len)
            on.axis = n.or(zero, where: len .< 1e-12)
            let line = n.or(P3V3W(y: FW(repeating: 1)), where: len .<= 1e-6)
            let along = P3JointLine(on, line, rA.cross(line), rB.cross(line))
            if !on.hasSpring && !on.hasLimit { out.hold(P3JointSlot.linear, along, len - on.length) }
            if on.hasSpring { out.spring(on, along, len - on.length) }
            if on.hasLimit { out.limit(on, along, len) }
        case .hinge:
            guard on.hasMotor || on.hasSpring || on.hasLimit else { break }
            let around = P3JointLine(on, zero, on.axis, on.axis)
            if on.hasMotor { out.drive(on, around) }
            guard on.hasSpring || on.hasLimit else { break }
            let twist = (dqA * on.qA0).conjugate * (dqB * on.qB0) * on.rest
            let angle = 2 * arc(twist.v.dot(on.localAxis), twist.w, lanes: on.lanes)
            if on.hasSpring { out.spring(on, around, angle) }
            if on.hasLimit { out.limit(on, around, angle) }
        case .slider, .wheel:
            guard on.hasMotor || on.hasSpring || on.hasLimit else { break }
            let along = P3JointLine(on, on.axis, arm.cross(on.axis), rB.cross(on.axis)), position = on.axis.dot(d)
            if on.hasMotor { out.drive(on, on.type == .wheel ? P3JointLine(on, zero, on.axis, on.axis) : along) }
            if on.hasSpring { out.spring(on, along, position) }
            if on.hasLimit { out.limit(on, along, position) }
        }
        if on.type == .hinge || on.type == .wheel {
            let e = on.axis.cross(dqB.rotate(on.axisB0))
            out.hold(P3JointSlot.angular, P3JointLine(on, zero, on.u1, on.u1), on.u1.dot(e))
            out.hold(P3JointSlot.angular + 1, P3JointLine(on, zero, on.u2, on.u2), on.u2.dot(e))
        }
        let one = FW(repeating: 1), x = P3V3W(x: one), y = P3V3W(y: one), z = P3V3W(z: one)
        if on.type == .fixed || on.type == .slider {
            let qA = dqA * on.qA0, turn = qA.conjugate * (dqB * on.qB0) * on.rest
            let back = turn.w .< 0, v = turn.v.or(-turn.v, where: back), w = turn.w.replacing(with: -turn.w, where: back)
            let s = v.dot(v).squareRoot(), angle = 2 * arc(s, w, lanes: on.lanes)
            let e = qA.rotate((angle / s).replacing(with: 2, where: s .< 1e-7) * v)
            out.hold(P3JointSlot.angular, P3JointLine(on, zero, x, x), e.x)
            out.hold(P3JointSlot.angular + 1, P3JointLine(on, zero, y, y), e.y)
            out.hold(P3JointSlot.angular + 2, P3JointLine(on, zero, z, z), e.z)
        }
        if slides {
            out.hold(P3JointSlot.linear, P3JointLine(on, on.u1, arm.cross(on.u1), rB.cross(on.u1)), on.u1.dot(d))
            out.hold(P3JointSlot.linear + 1, P3JointLine(on, on.u2, arm.cross(on.u2), rB.cross(on.u2)), on.u2.dot(d))
        } else if on.hasPoint {
            out.hold(P3JointSlot.linear, P3JointLine(on, x, P3V3W(y: rA.z, z: -rA.y), P3V3W(y: rB.z, z: -rB.y)), d.x)
            out.hold(P3JointSlot.linear + 1, P3JointLine(on, y, P3V3W(x: -rA.z, z: rA.x), P3V3W(x: -rB.z, z: rB.x)), d.y)
            out.hold(P3JointSlot.linear + 2, P3JointLine(on, z, P3V3W(x: rA.y, y: -rA.x), P3V3W(x: rB.y, y: -rB.x)), d.z)
        }
    }

    func warmStartJoints() {
        let states = states, bundles = jointBundles, impulses = wideImpulses
        for k in 0..<bundles.count {
            let i = k * P3JointSlot.count, axis = bundles[k].axis, u1 = bundles[k].u1, u2 = bundles[k].u2
            let linear = P3V3W(x: impulses[i], y: impulses[i + 1], z: impulses[i + 2])
            let angular = P3V3W(x: impulses[i + 3], y: impulses[i + 4], z: impulses[i + 5])
            let axial = impulses[i + P3JointSlot.axial], lower = impulses[i + P3JointSlot.lower]
            let upper = impulses[i + P3JointSlot.upper], spring = impulses[i + P3JointSlot.spring]
            var P = linear, L = P3V3W()
            switch bundles[k].type {
            case .ball: break
            case .fixed: L = angular
            case .hinge: L = angular.x * u1 + angular.y * u2 + (axial + lower - upper + spring) * axis
            case .distance: P = (linear.x + lower - upper + spring) * axis
            case .slider:
                P = linear.x * u1 + linear.y * u2 + (axial + lower - upper + spring) * axis
                L = angular
            case .wheel:
                P = linear.x * u1 + linear.y * u2 + (lower - upper + spring) * axis
                L = angular.x * u1 + angular.y * u2 + axial * axis
            }
            bundles[k].pushA = -bundles[k].mA * P
            bundles[k].turnA = bundles[k].IA * -(bundles[k].armA.cross(P) + L)
            bundles[k].pushB = bundles[k].mB * P
            bundles[k].turnB = bundles[k].IB * (bundles[k].armB.cross(P) + L)
        }
        for k in 0..<bundles.count {
            push(states, bundles[k].a, bundles[k].writeA, bundles[k].pushA, bundles[k].turnA)
            push(states, bundles[k].b, bundles[k].writeB, bundles[k].pushB, bundles[k].turnB)
        }
    }

    @inline(__always) private func push(_ states: P3Buffer<P3BodyState>, _ bodies: IW, _ mask: UInt32, _ linear: P3V3W, _ angular: P3V3W) {
        let (v0, v1, v2, v3) = transpose(linear.x, linear.y, linear.z, FW()), (w0, w1, w2, w3) = transpose(angular.x, angular.y, angular.z, FW())
        if mask & 1 != 0 { states[bodies[0]].v4 += v0; states[bodies[0]].w4 += w0 }
        if mask & 2 != 0 { states[bodies[1]].v4 += v1; states[bodies[1]].w4 += w1 }
        if mask & 4 != 0 { states[bodies[2]].v4 += v2; states[bodies[2]].w4 += w2 }
        if mask & 8 != 0 { states[bodies[3]].v4 += v3; states[bodies[3]].w4 += w3 }
    }

    func solveJoints(useBias: Bool) {
        let states = states, bundles = jointBundles, rows = jointRows, impulses = wideImpulses
        for k in 0..<bundles.count {
            let a = bundles[k].a, b = bundles[k].b, mA = bundles[k].mA, mB = bundles[k].mB
            var A = gatherVelocities(states, a), B = gatherVelocities(states, b)
            for r in Int(bundles[k].firstRow)..<Int(bundles[k].endRow) {
                let line = rows[r].line, angularA = rows[r].angularA, angularB = rows[r].angularB
                let vx: FW = B.vx - A.vx, vy: FW = B.vy - A.vy, vz: FW = B.vz - A.vz
                let plane: FW = line.x * vx + line.y * vy
                let along: FW = plane + line.z * vz
                let turnB = angularB.x * B.wx + angularB.y * B.wy + angularB.z * B.wz
                let turnA = angularA.x * A.wx + angularA.y * A.wy + angularA.z * A.wz
                let use = useBias ? rows[r].biased : rows[r].relaxed
                let old = impulses[rows[r].impulse]
                let speed: FW = along + turnB - turnA
                let error: FW = speed - rows[r].target + use.bias
                let lambda: FW = use.gain * error - use.decay * old
                let new = vmin(vmax(old + lambda, rows[r].lower), rows[r].upper)
                let applied = new - old
                impulses[rows[r].impulse] = new
                let pushA = mA * applied, pushB = mB * applied
                A.vx -= pushA * line.x; A.vy -= pushA * line.y; A.vz -= pushA * line.z
                B.vx += pushB * line.x; B.vy += pushB * line.y; B.vz += pushB * line.z
                let responseA = rows[r].responseA, responseB = rows[r].responseB
                A.wx -= applied * responseA.x; A.wy -= applied * responseA.y; A.wz -= applied * responseA.z
                B.wx += applied * responseB.x; B.wy += applied * responseB.y; B.wz += applied * responseB.z
            }
            scatterVelocities(states, a, bundles[k].writeA, A)
            scatterVelocities(states, b, bundles[k].writeB, B)
        }
    }

    func storeJoints() {
        let bundles = jointBundles, wide = wideImpulses, impulses = jointImpulses
        for k in 0..<bundles.count {
            for lane in 0..<Int(bundles[k].lanes) {
                let base = Int(bundles[k].joint[lane]) * P3JointSlot.count
                for slot in 0..<P3JointSlot.count { impulses[base + slot] = wide[k * P3JointSlot.count + slot][lane] }
            }
        }
    }
}
