import Foundation
import LoomSIMD

public enum P3JointType: UInt8 {
    case ball = 0
    case hinge = 1
    case fixed = 2
    case slider = 3
    case distance = 4
    case wheel = 5
}

public struct P3JointDef {
    public var type: P3JointType
    public var bodyA: Int32
    public var bodyB: Int32
    public var worldAnchor: V3?
    public var worldAnchorB: V3?
    public var worldAxis: V3?
    public var localAnchorA = V3.zero
    public var localAnchorB = V3.zero
    public var localAxisA = V3(0, 1, 0)
    public var collideConnected = false
    public var enableLimit = false
    public var lower: Float = 0
    public var upper: Float = 0
    public var enableMotor = false
    public var motorSpeed: Float = 0
    public var maxMotorForce: Float = 0
    public var enableSpring = false
    public var hertz: Float = 0
    public var dampingRatio: Float = 0
    public var length: Float = -1
    public init(type: P3JointType, bodyA: Int32, bodyB: Int32) {
        self.type = type
        self.bodyA = bodyA
        self.bodyB = bodyB
    }
}

struct P3Joint {
    var type: P3JointType
    var alive: Bool
    var collideConnected: Bool
    var bodyA: Int32
    var bodyB: Int32
    var nextA: Int32 = -1
    var nextB: Int32 = -1
    var localA: V3
    var localB: V3
    var localAxisA: V3
    var localAxisB: V3
    var refQ: Quat
    var enableLimit: Bool
    var lower: Float
    var upper: Float
    var motorEnabled: Bool
    var motorSpeed: Float
    var maxMotorForce: Float
    var enableSpring: Bool
    var hertz: Float
    var dampingRatio: Float
    var length: Float

    var hasSpring: Bool { enableSpring && hertz > 0 }

    func allows(_ angle: Float) -> Bool {
        let tolerance: Float = 1e-4
        return !enableLimit || (lower - tolerance <= angle && angle <= upper + tolerance)
    }
}

extension P3World {
    @discardableResult
    public func createJoint(_ d: P3JointDef) -> Int32 {
        guard isValid(d.bodyA), isValid(d.bodyB), d.bodyA != d.bodyB, jointCount < def.limits.maxJoints else { return rejectAdmission("Invalid joint definition, body reference or joint limit reached") }
        guard sims[d.bodyA].type == .dynamic || sims[d.bodyB].type == .dynamic else { return rejectAdmission("Invalid joint definition, body reference or joint limit reached") }
        let a = sims[d.bodyA], b = sims[d.bodyB]
        let xfA = a.transform, xfB = b.transform
        guard d.worldAnchor.map({ p3Valid($0) }) ?? true,
              d.worldAnchorB.map({ p3Valid($0) }) ?? true,
              d.worldAxis.map({ p3Valid($0) }) ?? true else { return rejectAdmission("Invalid joint definition, body reference or joint limit reached") }
        var localA = d.localAnchorA, localB = d.localAnchorB
        if let w = d.worldAnchor {
            localA = xfA.invApply(w)
            localB = xfB.invApply(d.worldAnchorB ?? w)
        } else if let wb = d.worldAnchorB {
            localB = xfB.invApply(wb)
        }
        guard p3Valid(localA), p3Valid(localB), p3Valid(d.localAxisA) else { return rejectAdmission("Invalid joint definition, body reference or joint limit reached") }
        var axisA = norm3(d.localAxisA)
        if let w = d.worldAxis, p3Valid(w), lenSq3(w) > 1e-12 { axisA = invRotate(a.q, norm3(w)) }
        if lenSq3(axisA) < 0.5 { axisA = V3(0, 1, 0) }
        let axisB = invRotate(b.q, rotate(a.q, axisA))
        var length = d.length
        if d.type == .distance && !(length >= 0) {
            length = len3(xfB.apply(localB) - xfA.apply(localA))
        }
        @inline(__always) func clean(_ x: Float, _ lo: Float, _ hi: Float) -> Float { x.isFinite ? min(max(x, lo), hi) : 0 }
        let big: Float = 1e6
        var lower = clean(d.lower, -big, big), upper = clean(d.upper, -big, big)
        if lower > upper { swap(&lower, &upper) }
        let j = P3Joint(type: d.type, alive: true, collideConnected: d.collideConnected, bodyA: d.bodyA, bodyB: d.bodyB,
                        localA: localA, localB: localB, localAxisA: axisA, localAxisB: axisB,
                        refQ: a.q.conjugate * b.q, enableLimit: d.enableLimit, lower: lower, upper: upper,
                        motorEnabled: d.enableMotor, motorSpeed: clean(d.motorSpeed, -1000, 1000), maxMotorForce: clean(d.maxMotorForce, 0, 1e9),
                        enableSpring: d.enableSpring, hertz: clean(d.hertz, 0, 1000), dampingRatio: clean(d.dampingRatio, 0, 100), length: clean(length, 0, big))
        let index: Int32
        if freeJoints.count > 0 {
            index = freeJoints[freeJoints.count - 1]
            freeJoints.removeLast()
            joints[index] = j
        } else {
            index = Int32(joints.count)
            joints.append(j)
            jointImpulses.resize(joints.count * P3JointSlot.count, 0)
        }
        for slot in 0..<P3JointSlot.count { jointImpulses[Int(index) * P3JointSlot.count + slot] = 0 }
        joints[index].nextA = sims[d.bodyA].firstJoint
        sims[d.bodyA].firstJoint = index
        joints[index].nextB = sims[d.bodyB].firstJoint
        sims[d.bodyB].firstJoint = index
        jointCount += 1
        if !d.collideConnected {
            let listed = listedContacts(of: d.bodyA)
            for i in (listed ?? []).reversed() where contacts[i].bodyA == d.bodyB || contacts[i].bodyB == d.bodyB {
                destroyContact(Int(i), report: false)
            }
            var i = listed == nil ? contacts.count - 1 : -1
            while i >= 0 {
                let c = contacts[i]
                if (c.bodyA == d.bodyA && c.bodyB == d.bodyB) || (c.bodyA == d.bodyB && c.bodyB == d.bodyA) { destroyContact(i, report: false) }
                i -= 1
            }
        }
        wake(d.bodyA)
        wake(d.bodyB)
        return index
    }

    public func destroyJoint(_ j: Int32) {
        guard j >= 0, Int(j) < joints.count, joints[j].alive else { return }
        let jt = joints[j]
        unlink(j, from: jt.bodyA)
        unlink(j, from: jt.bodyB)
        joints[j].alive = false
        freeJoints.append(j)
        jointCount -= 1
        wake(jt.bodyA)
        wake(jt.bodyB)
        for body in [jt.bodyA, jt.bodyB] {
            var shape = sims[body].firstShape
            while shape != -1 {
                markMoved(shape)
                shape = shapes[shape].next
            }
        }
    }

    func unlink(_ j: Int32, from body: Int32) {
        var prev: Int32 = -1
        var cur = sims[body].firstJoint
        while cur != -1 {
            let next = joints[cur].bodyA == body ? joints[cur].nextA : joints[cur].nextB
            if cur == j {
                if prev == -1 {
                    sims[body].firstJoint = next
                } else if joints[prev].bodyA == body {
                    joints[prev].nextA = next
                } else {
                    joints[prev].nextB = next
                }
                return
            }
            prev = cur
            cur = next
        }
    }

    public func setMotorSpeed(_ j: Int32, _ speed: Float) {
        guard j >= 0, Int(j) < joints.count, joints[j].alive, p3Valid(speed) else { return }
        joints[j].motorSpeed = min(max(speed, -1000), 1000)
        wake(joints[j].bodyA)
        wake(joints[j].bodyB)
    }

    public func hingeAngle(_ j: Int32) -> Float {
        guard j >= 0, Int(j) < joints.count, joints[j].alive else { return 0 }
        let jt = joints[j]
        return twistAngle(jt, sims[jt.bodyA].q, sims[jt.bodyB].q)
    }

    public func jointImpulse(_ id: Int32) -> Float {
        guard id >= 0, Int(id) < joints.count, joints[id].alive else { return 0 }
        let j = jointImpulses(of: id)
        return max(simd_length(j.linear), simd_length(j.angular), abs(j.axial),
                   abs(j.lower), abs(j.upper), abs(j.spring))
    }

    public func sliderTranslation(_ j: Int32) -> Float {
        guard j >= 0, Int(j) < joints.count, joints[j].alive else { return 0 }
        let jt = joints[j]
        let a = sims[jt.bodyA], b = sims[jt.bodyB]
        let pA = a.transform.apply(jt.localA), pB = b.transform.apply(jt.localB)
        return dot3(rotate(a.q, jt.localAxisA), pB - pA)
    }

    @inline(__always) func twist(_ jt: P3Joint, _ qA: Quat, _ qB: Quat) -> (sine: Float, cosine: Float) {
        let rel = qA.conjugate * qB * jt.refQ.conjugate
        return (dot3(rel.imag, jt.localAxisA), rel.real)
    }

    @inline(__always) func twistAngle(_ jt: P3Joint, _ qA: Quat, _ qB: Quat) -> Float {
        let half = twist(jt, qA, qB)
        return 2 * atan2(half.sine, half.cosine)
    }

    func resetHingeTurns(of body: Int32) {
        var index = sims[body].firstJoint
        while index != -1 {
            let joint = joints[index]
            if joint.type == .hinge {
                let half = twist(joint, sims[joint.bodyA].q, sims[joint.bodyB].q)
                let isOpposite = half.cosine < 0 || (half.cosine == 0 && half.sine < 0)
                let sign: Float = isOpposite ? -1 : 1
                let shortAngle = 2 * atan2(sign * half.sine, sign * half.cosine)
                let longAngle = 2 * atan2(-sign * half.sine, -sign * half.cosine)
                let prefersLong = abs(shortAngle) > 1e-6 && !joint.allows(shortAngle) && joint.allows(longAngle)
                if isOpposite != prefersLong { joints[index].refQ = Quat(vector: -joint.refQ.vector) }
            }
            index = joint.bodyA == body ? joint.nextA : joint.nextB
        }
    }

    @inline(__always) private func jointImpulses(of joint: Int32) -> (linear: V3, angular: V3, axial: Float, lower: Float, upper: Float, spring: Float) {
        let i = jointImpulses, first = Int(joint) * P3JointSlot.count
        return (V3(i[first], i[first + 1], i[first + 2]), V3(i[first + 3], i[first + 4], i[first + 5]), i[first + 6], i[first + 7], i[first + 8], i[first + 9])
    }
}
