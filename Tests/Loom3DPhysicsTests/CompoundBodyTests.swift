@testable import Loom3DPhysics
import LoomSIMD
import XCTest

final class CompoundBodyTests: XCTestCase {
    private typealias Part = (geometry: P3Geometry, definition: P3ShapeDef)
    private var random = SplitMix(seed: 0x10C4)

    private struct SplitMix {
        var seed: UInt64
        mutating func next() -> UInt64 {
            seed &+= 0x9E37_79B9_7F4A_7C15
            var z = seed
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func below(_ n: Int) -> Int { Int(next() % UInt64(n)) }
        mutating func float(_ range: ClosedRange<Float>) -> Float { range.lowerBound + (range.upperBound - range.lowerBound) * Float(next() >> 40) / Float(1 << 24) }
        mutating func vector(_ size: Float) -> V3 { V3(float(-size...size), float(-size...size), float(-size...size)) }
        mutating func rotation() -> Quat { Quat(vector: SIMD4(vector(1), float(-1...1))) }
    }

    private func part(meshes: Bool) -> Part {
        var d = P3ShapeDef(density: random.float(0.01...5))
        d.position = random.below(30) == 0 ? random.vector(1e6) : random.vector(2)
        if random.below(2) == 0 { d.rotation = random.rotation() }
        d.isSensor = random.below(6) == 0
        d.enableEvents = random.below(2) == 0
        if random.below(25) == 0 { d.density = [Float.nan, .infinity, -1, 0, 1e-30][random.below(5)] }
        let odd = random.below(25) == 0 ? [Float.nan, .infinity, -1, 0, 1e13, 1e-20][random.below(6)] : nil
        switch random.below(meshes ? 10 : 8) {
        case 0, 1, 2: return (.box(halfExtents: V3(odd ?? random.float(0.01...1), random.float(0.01...1), random.float(0.01...1))), d)
        case 3, 4: return (.sphere(radius: odd ?? random.float(0.05...0.8)), d)
        case 5: return (.capsule(halfHeight: odd ?? random.float(0...0.8), radius: random.float(0.05...0.4)), d)
        case 6: return (.hull(points: (0..<random.below(10) + 3).map { _ in odd.map { V3(repeating: $0) } ?? random.vector(0.8) }), d)
        case 7: return (.box(halfExtents: V3(1e-7, 1e-7, random.below(2) == 0 ? 1e-7 : 0.5)), d)
        case 8: return (.mesh(vertices: (0..<6).map { _ in random.vector(2) }, indices: [0, 1, 2, 3, 4, 5]), d)
        default: return (.heightfield(heights: (0..<9).map { _ in random.float(-0.2...0.2) }, rows: 3, columns: 3, cellSize: V3(1, 1, 1)), d)
        }
    }

    private func bits(_ world: P3World) -> [UInt32] {
        var out: [UInt32] = []
        func add(_ values: Float...) { out.append(contentsOf: values.map(\.bitPattern)) }
        func add(_ v: V3) { add(v.x, v.y, v.z) }
        func add(_ q: Quat) { add(q.vector.x, q.vector.y, q.vector.z, q.vector.w) }
        for i in 0..<world.sims.count {
            let sim = world.sims[i], state = world.states[i]
            for v in [sim.c, sim.c0, sim.localCenter, state.v, state.w, sim.invInertiaLocal[0], sim.invInertiaLocal[1], sim.invInertiaLocal[2]] { add(v) }
            add(sim.q)
            add(sim.mass, sim.invMass, sim.minExtent, sim.maxExtent, sim.sleepTime)
            out += [UInt32(bitPattern: sim.firstShape), UInt32(state.flags)]
        }
        for i in 0..<world.shapes.count where world.shapes[i].flags & P3ShapeFlags.alive != 0 {
            let shape = world.shapes[i]
            for v in [shape.fat.lower, shape.fat.upper, shape.tight.lower, shape.tight.upper, shape.worldTransform.p] { add(v) }
            add(shape.worldTransform.q)
            out += [UInt32(bitPattern: shape.next), UInt32(shape.flags), UInt32(bitPattern: shape.poly)]
        }
        for i in 0..<world.contacts.count { out += [UInt32(bitPattern: world.contacts[i].shapeA), UInt32(bitPattern: world.contacts[i].shapeB), UInt32(world.contacts[i].flags)] }
        for i in 0..<world.moveBuffer.count { out.append(UInt32(bitPattern: world.moveBuffer[i])) }
        return out + [UInt32(world.awakeBodyCount)]
    }

    private func checkMass(_ world: P3World, _ body: Int32, _ message: String) {
        let sim = world.sims[body]
        var parts: [P3MassData] = [], mass: Float = 0, center = V3.zero, solid = false, s = sim.firstShape
        while s != -1 {
            let shape = world.shapes[s]
            solid = solid || (shape.kind != .triangle && shape.kind != .heightfield)
            if shape.flags & P3ShapeFlags.sensor == 0 {
                let part = world.shapeMass(s)
                parts.append(part)
                mass += part.mass
                center += part.mass * part.center
            }
            s = shape.next
        }
        guard solid else { return }
        var inverse = M3(0)
        if sim.type != .dynamic {
            mass = 0
            center = .zero
        } else if mass.isFinite && mass >= Float.leastNormalMagnitude {
            center /= mass
            var inertia = M3(0)
            for p in parts { inertia += P3Mass.shift(p.inertia, mass: p.mass, offset: p.center - center) }
            let scale = 1 / (inertia[0][0] + inertia[1][1] + inertia[2][2]), unit = inertia * scale, determinant = unit.determinant
            if determinant.isFinite && determinant > 1e-12 && world.states[body].flags & P3BodyFlags.fixedRotation == 0 {
                let found = unit.inverse * scale
                if (found[0][0] + found[1][1] + found[2][2]).isFinite { inverse = found }
            }
        } else {
            mass = 1
            center = .zero
        }
        XCTAssertEqual(sim.mass.bitPattern, mass.bitPattern, message)
        for k in 0..<3 {
            XCTAssertEqual(sim.localCenter[k].bitPattern, center[k].bitPattern, message)
            for row in 0..<3 { XCTAssertEqual(sim.invInertiaLocal[k][row].bitPattern, inverse[k][row].bitPattern, message) }
        }
    }

    func testAddingShapesTogetherMakesTheSameBodyAsOneByOne() {
        for round in 0..<60 {
            let worlds = [P3World(), P3World()]
            for world in worlds {
                world.watchdog.enabled = false
                world.def.workers = 1
                P3Scenes.ground(world, halfSize: 30)
            }
            for step in 0..<4 {
                var d = P3BodyDef(type: [.dynamic, .dynamic, .dynamic, .static, .kinematic][random.below(5)], position: random.vector(3) + V3(0, 3, 0))
                d.rotation = random.rotation()
                d.angularVelocity = random.vector(5)
                d.linearVelocity = random.vector(5)
                d.fixedRotation = random.below(5) == 0
                d.awake = random.below(4) > 0
                let bodies = worlds.map { $0.createBody(d) }
                for count in [[0, 1, 2, 3, 10, 40][random.below(6)], random.below(4)] {
                    let meshes = random.below(8) == 0, parts = (0..<count).map { _ in part(meshes: meshes) }
                    let together = worlds[0].addShapes(bodies[0], parts), single = parts.map { worlds[1].addShape(bodies[1], $0.geometry, $0.definition) }
                    XCTAssertEqual(together, single, "round \(round) step \(step)")
                    XCTAssertEqual(bits(worlds[0]), bits(worlds[1]), "round \(round) step \(step)")
                    checkMass(worlds[0], bodies[0], "round \(round) step \(step)")
                }
                for world in worlds { for _ in 0..<2 { world.step(1 / 60, substeps: 4) } }
                XCTAssertEqual(bits(worlds[0]), bits(worlds[1]), "round \(round) after step \(step)")
            }
        }
    }

    func testRefusedShapesDoNotWeighAnything() {
        let world = P3World(), body = world.createBody(P3BodyDef(type: .dynamic))
        let shapes = world.addShapes(body, (0..<5).map { i in
            var d = P3ShapeDef(density: i == 3 ? .nan : 1)
            d.position = V3(Float(i), 0, 0)
            return (geometry: .box(halfExtents: V3(repeating: i == 1 ? -1 : 0.5)), definition: d)
        })
        XCTAssertEqual(shapes.map { $0 >= 0 }, [true, false, true, false, true])
        XCTAssertEqual(world.mass(body), 3, accuracy: 1e-5)
        XCTAssertEqual(world.sims[body].localCenter.x, 2, accuracy: 1e-5)
        XCTAssertEqual(world.addShapes(99, [(.sphere(radius: 1), P3ShapeDef()), (.sphere(radius: 1), P3ShapeDef())]), [-1, -1])
        XCTAssertEqual(world.addShapes(body, []), [])
    }
}
