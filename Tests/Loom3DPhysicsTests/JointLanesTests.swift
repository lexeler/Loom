import XCTest
import LoomSIMD
@testable import Loom3DPhysics

final class JointLanesTests: XCTestCase {
    private static let kinds = 48

    private func world(_ workers: Int = 1) -> P3World {
        let world = P3World(P3WorldDef())
        world.def.workers = workers
        world.def.enableSleep = false
        return world
    }

    private func joint(_ kind: Int, _ a: Int32, _ b: Int32) -> P3JointDef {
        var joint = P3JointDef(type: P3JointType(rawValue: UInt8(kind % 6))!, bodyA: a, bodyB: b)
        joint.worldAxis = V3(0.2, 1, 0.3)
        joint.enableLimit = kind / 6 & 1 != 0
        joint.lower = -0.3
        joint.upper = 0.4
        joint.enableMotor = kind / 6 & 2 != 0
        joint.motorSpeed = 3
        joint.maxMotorForce = 20
        joint.enableSpring = kind / 6 & 4 != 0
        joint.hertz = 4
        joint.dampingRatio = 0.5
        return joint
    }

    private func body(_ world: P3World, _ type: P3BodyType, _ position: V3, density: Float = 1) -> Int32 {
        let body = world.createBody(P3BodyDef(type: type, position: position))
        var shape = P3ShapeDef(density: density)
        shape.mask = 0
        world.addShape(body, .box(halfExtents: V3(0.3, 0.1, 0.2)), shape)
        return body
    }

    private func hang(_ world: P3World, _ kind: Int, _ variant: Int) -> [Int32] {
        let places = [V3(0, 3, 0), V3(0.7, 2.8, 0.1), V3(1.4, 2.6, 0.2)].map { $0 + V3(0, 0, Float(variant)) }
        let bodies = places.indices.map { body(world, $0 == 0 ? .static : .dynamic, places[$0], density: Float(1 + variant)) }
        for k in 1..<bodies.count {
            var joint = joint(kind, bodies[k - 1], bodies[k])
            joint.lower -= 0.1 * Float(variant)
            joint.motorSpeed += Float(variant)
            joint.hertz += Float(variant)
            joint.worldAnchor = (places[k - 1] + places[k]) * 0.5
            XCTAssertGreaterThanOrEqual(world.createJoint(joint), 0)
        }
        return Array(bodies.dropFirst())
    }

    private func motion(_ world: P3World, _ bodies: [Int32]) -> [UInt32] {
        bodies.flatMap { body -> [UInt32] in
            let p = world.position(body), q = world.rotation(body).vector, v = world.linearVelocity(body), w = world.angularVelocity(body)
            return [p.x, p.y, p.z, q.x, q.y, q.z, q.w, v.x, v.y, v.z, w.x, w.y, w.z].map(\.bitPattern)
        }
    }

    func testJointsSolvedTogetherMoveLikeJointsSolvedAlone() {
        let links = (0..<Self.kinds * 3).map { ($0 % Self.kinds, $0 / Self.kinds) }
        let alone = links.map { kind, variant -> [UInt32] in
            let world = world(), bodies = hang(world, kind, variant)
            for _ in 0..<20 { world.step(1 / 60, substeps: 2) }
            return motion(world, bodies)
        }
        XCTAssertGreaterThan(Set(alone).count, 60)
        for workers in [1, 4] {
            let world = world(workers), bodies = links.map { hang(world, $0, $1) }
            for _ in 0..<20 { world.step(1 / 60, substeps: 2) }
            for k in links.indices { XCTAssertEqual(motion(world, bodies[k]), alone[k], "\(links[k]), \(workers) workers") }
        }
    }

    func testABodyIsInOneLaneAndItsJointsKeepTheirOrder() {
        let world = world(), count = 64
        let bodies = (0..<count).map { k -> Int32 in
            let column = k % 8, place = V3(Float(column), Float(k / 8), 0)
            return body(world, column == 0 ? .static : .dynamic, place)
        }
        var pairs: [Int32: (Int32, Int32)] = [:]
        for k in 0..<200 {
            let a = bodies[(k * 7 + k / 5) % count], b = bodies[(k * 11 + 3) % count]
            guard a != b else { continue }
            let id = world.createJoint(joint(k % 3, a, b))
            if id >= 0 { pairs[id] = (a, b) }
        }
        XCTAssertGreaterThan(pairs.count, 150)
        world.step(1 / 60, substeps: 1)
        var last: [Int32: Int32] = [:], solved: [Int32] = [], widest = 0
        for k in 0..<world.jointBundles.count {
            let bundle = world.jointBundles[k], joints = (0..<Int(bundle.lanes)).map { bundle.joint[$0] }
            widest = max(widest, joints.count)
            solved += joints
            let moved = joints.flatMap { [pairs[$0]!.0, pairs[$0]!.1] }.filter { world.sims[$0].type == .dynamic }
            XCTAssertEqual(Set(moved).count, moved.count)
            for joint in joints {
                for body in [pairs[joint]!.0, pairs[joint]!.1] where world.sims[body].type == .dynamic {
                    XCTAssertLessThan(last[body] ?? -1, joint)
                    last[body] = joint
                }
            }
        }
        XCTAssertEqual(solved.sorted(), pairs.keys.filter { world.sims[pairs[$0]!.0].type == .dynamic || world.sims[pairs[$0]!.1].type == .dynamic }.sorted())
        XCTAssertEqual(widest, 4)
    }

    func testFlagsShareTheVelocityWithoutSlowNumbers() {
        var state = P3BodyState()
        XCTAssertEqual(state.flags, 0)
        XCTAssertTrue(state.v4.w.isNormal)
        state.v = V3(1, 2, 3)
        for flags in [P3BodyFlags.awake, P3BodyFlags.dynamic, P3BodyFlags.awake | P3BodyFlags.dynamic, 0x7F_FFFF, 0] {
            state.flags = flags
            XCTAssertEqual(state.flags, flags)
            XCTAssertTrue(state.v4.w.isNormal)
            state.v4 += SIMD4(1, 1, 1, 0)
            state.v -= V3(1, 1, 1)
            XCTAssertEqual(state.flags, flags)
            XCTAssertEqual(state.v, V3(1, 2, 3))
        }
    }
}
