@testable import Loom3DPhysics
import LoomSIMD
import XCTest

final class BodyContactsTests: XCTestCase {
    private var seed: UInt64 = 0x51ED_270B

    private func below(_ n: Int) -> Int {
        seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int(seed >> 33) % n
    }

    private func float(_ range: ClosedRange<Float>) -> Float { range.lowerBound + (range.upperBound - range.lowerBound) * Float(below(1 << 20)) / Float(1 << 20) }

    private func check(_ world: P3World, _ message: String) {
        var expected = [[Int32]](repeating: [], count: world.sims.count)
        for i in 0..<world.contacts.count {
            let contact = world.contacts[i]
            expected[Int(contact.bodyA)].append(Int32(i))
            expected[Int(contact.bodyB)].append(Int32(i))
        }
        for body in 0..<world.sims.count {
            if world.listsContacts { XCTAssertEqual(world.contactEnds.contacts(of: Int32(body), limit: .max), expected[body], message) }
            if let listed = world.listedContacts(of: Int32(body)) { XCTAssertEqual(listed, expected[body], message) }
        }
    }

    private func crowd(_ count: Int) -> (world: P3World, bodies: [Int32]) {
        let world = P3World()
        world.watchdog.enabled = false
        world.def.workers = 1
        P3Scenes.ground(world, halfSize: 30)
        return (world, (0..<count).map { _ in add(world) })
    }

    private func add(_ world: P3World) -> Int32 {
        let body = world.createBody(P3BodyDef(type: below(6) == 0 ? .kinematic : .dynamic, position: V3(float(-2...2), float(0.3...3), float(-2...2))))
        for _ in 0...below(2) {
            var d = P3ShapeDef()
            d.position = V3(float(-0.3...0.3), 0, 0)
            d.isSensor = below(8) == 0
            world.addShape(body, below(2) == 0 ? .box(halfExtents: V3(repeating: 0.3)) : .sphere(radius: 0.3), d)
        }
        return body
    }

    func testTheContactsOfABodyAreFoundInOrderWhileTheWorldChanges() {
        var changes = 0
        for round in 0..<8 {
            var (world, bodies) = crowd([1, 12, 90, 180][round % 4])
            var active = world.listsContacts
            for change in 0..<40 {
                switch below(5) {
                case 0: bodies.append(add(world))
                case 1 where !bodies.isEmpty: world.destroyBody(bodies.remove(at: below(bodies.count)))
                case 2 where bodies.count > 1:
                    let a = bodies[below(bodies.count)], b = bodies[below(bodies.count)]
                    if a != b { world.createJoint(P3JointDef(type: .ball, bodyA: a, bodyB: b)) }
                default: world.step(1 / 60, substeps: 2)
                }
                check(world, "round \(round) change \(change)")
                if world.listsContacts != active { changes += 1 }
                active = world.listsContacts
            }
            for body in bodies {
                world.destroyBody(body)
                check(world, "round \(round) without \(body)")
            }
            XCTAssertFalse(world.listsContacts)
            XCTAssertEqual(world.contacts.count, 0)
        }
        XCTAssertGreaterThan(changes, 2)
    }

    func testAWorldThatEmptiesAndFillsAgainFindsItsContacts() {
        let (world, first) = crowd(180)
        var bodies = first
        for round in 0..<3 {
            for _ in 0..<20 { world.step(1 / 60, substeps: 2) }
            XCTAssertTrue(world.listsContacts)
            check(world, "round \(round) full")
            for body in bodies.dropLast(2) { world.destroyBody(body) }
            XCTAssertFalse(world.listsContacts)
            check(world, "round \(round) empty")
            bodies = bodies.suffix(2) + (0..<180).map { _ in add(world) }
        }
    }

    private func settled(_ world: P3World, _ index: Int) -> Int32 {
        let body = world.createBody(P3BodyDef(type: .dynamic, position: V3(Float(index % 30) * 2 - 29, 0.29, Float(index / 30) * 2 - 29)))
        world.addShape(body, .sphere(radius: 0.3))
        return body
    }

    func testListsStartAt512ContactsAndEndBelow256() {
        let world = P3World()
        world.watchdog.enabled = false
        world.def.workers = 1
        P3Scenes.ground(world, halfSize: 40)
        var bodies = (0..<511).map { settled(world, $0) }
        func expect(_ count: Int, active: Bool, line: UInt = #line) {
            world.step(1 / 60, substeps: 1)
            XCTAssertEqual(world.contacts.count, count, line: line)
            XCTAssertEqual(world.listsContacts, active, line: line)
            check(world, "\(count) contacts")
        }
        expect(511, active: false)
        for count in [512, 513] {
            bodies.append(settled(world, count - 1))
            expect(count, active: true)
        }
        for _ in 0..<4 {
            for _ in 0..<3 { world.destroyBody(bodies.removeLast()) }
            expect(510, active: true)
            for count in 511...513 { bodies.append(settled(world, count - 1)) }
            expect(513, active: true)
        }
        while bodies.count > 257 { world.destroyBody(bodies.removeLast()) }
        expect(257, active: true)
        world.destroyBody(bodies.removeLast())
        expect(256, active: true)
        world.destroyBody(bodies.removeLast())
        expect(255, active: false)
        for _ in 0..<4 {
            bodies.append(settled(world, 255))
            expect(256, active: false)
            world.destroyBody(bodies.removeLast())
            expect(255, active: false)
        }
        for index in 255..<512 { bodies.append(settled(world, index)) }
        expect(512, active: true)
    }

    func testABodyCanBeRemovedWhileItsContactsAreVisited() {
        let (world, bodies) = crowd(180)
        for _ in 0..<20 { world.step(1 / 60, substeps: 2) }
        for body in bodies {
            var touched: [Int32] = []
            world.visitTouching(body) { other, _, _, _ in
                touched.append(other)
                if other != 0 { world.destroyBody(other) }
            }
            check(world, "body \(body) touched \(touched)")
        }
    }

    func testAJointRemovesOnlyTheContactsBetweenItsBodies() {
        let (world, bodies) = crowd(180)
        for _ in 0..<20 { world.step(1 / 60, substeps: 2) }
        func pairs() -> [[Int32]] { (0..<world.contacts.count).map { [world.contacts[$0].shapeA, world.contacts[$0].shapeB, world.contacts[$0].bodyA, world.contacts[$0].bodyB] }.sorted { $0.lexicographicallyPrecedes($1) } }
        var removed = 0
        for body in bodies.prefix(60) {
            var touched: [Int32] = []
            world.visitTouching(body) { other, _, _, _ in touched.append(other) }
            guard let other = touched.last else { continue }
            let before = pairs(), expected = before.filter { !($0.contains(body, other)) }
            world.createJoint(P3JointDef(type: .ball, bodyA: body, bodyB: other))
            XCTAssertEqual(pairs(), expected)
            check(world, "joint \(body) \(other)")
            removed += before.count - expected.count
        }
        XCTAssertGreaterThan(removed, 20)
    }

    func testTheNeighboursOfARemovedBodyWakeUp() {
        for count in [12, 180] {
            let (world, bodies) = crowd(count)
            for _ in 0..<20 { world.step(1 / 60, substeps: 2) }
            XCTAssertEqual(world.listsContacts, count == 180)
            var woken = 0
            for body in bodies.prefix(20) where world.isValid(body) {
                var touched: [Int32] = []
                world.visitTouching(body) { other, _, _, _ in if world.bodyType(other) == .dynamic { touched.append(other) } }
                for other in touched { world.sleep(other) }
                XCTAssertTrue(touched.allSatisfy { world.states[$0].flags & P3BodyFlags.awake == 0 })
                world.destroyBody(body)
                XCTAssertTrue(touched.allSatisfy { world.states[$0].flags & P3BodyFlags.awake != 0 }, "\(count) \(body)")
                woken += touched.count
            }
            XCTAssertGreaterThan(woken, 0)
        }
    }
}

private extension [Int32] {
    func contains(_ a: Int32, _ b: Int32) -> Bool { (self[2] == a && self[3] == b) || (self[2] == b && self[3] == a) }
}
