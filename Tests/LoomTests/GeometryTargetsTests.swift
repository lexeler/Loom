import LoomCompiler
import LoomCore
import XCTest

final class GeometryTargetsTests: XCTestCase {
    func testScrollAndGeometryBindingsShareOneTarget() throws {
        let document = try LoomCompiler.compile("""
        state offset = 0
        state geometry = nil
        ScrollView(offset: $offset) {
            Text("Content")
        }.geometry($geometry)
        """)
        let runtime = LoomRuntime(document: document)

        XCTAssertEqual(runtime.geometryTargets.count, 1)
        let element = try XCTUnwrap(runtime.geometryTargets.first?.element)
        XCTAssertNotNil(element.style.scrollBinding)
        XCTAssertNotNil(element.style.geometryBinding)
    }

    func testBoundFieldUpdatesMatchMountWithoutRegisteringGeometryTwice() throws {
        let document = try LoomCompiler.compile("""
        state draft = ""
        state geometry = nil
        TextField("Message", text: $draft).geometry($geometry)
            .opacity(draft == "" ? 0.5 : 1).scale(draft == "" ? 1 : 1.25)
        """)
        let runtime = LoomRuntime(document: document)
        let field = try XCTUnwrap(runtime.geometryTargets.first?.element)
        for draft in ["hello", ""] {
            runtime.set("draft", .string(draft))
            _ = runtime.flush()
            let fresh = LoomRuntime(document: document, initialState: ["draft": .string(draft)])
            let mounted = try XCTUnwrap(fresh.geometryTargets.first?.element)
            XCTAssertEqual(field.style.text, draft)
            XCTAssertEqual(field.style.opacity, mounted.style.opacity)
            XCTAssertEqual(field.style.scale, mounted.style.scale)
            XCTAssertEqual(runtime.geometryTargets.count, 1)
            XCTAssertTrue(runtime.geometryTargets.first?.element === field)
        }
    }

    func testLazyRowsRegisterInOrderAndPruneAfterUnrealization() throws {
        let document = try LoomCompiler.compile(#"""
        state geometry = nil
        ScrollView {
            List {
                for i in range(10) key i {
                    Text("Item \(i)").geometry($geometry).id("item-\(i)")
                }
            }
        }
        """#)
        let runtime = LoomRuntime(document: document, trust: .app)
        let list = try XCTUnwrap(runtime.lazyForEaches.first)

        XCTAssertTrue(runtime.geometryTargets.isEmpty)
        XCTAssertNotNil(runtime.realize(list, row: 3))
        XCTAssertNotNil(runtime.realize(list, row: 8))
        XCTAssertEqual(runtime.geometryTargets.compactMap { $0.element?.style.id }, ["item-3", "item-8"])
        _ = runtime.flush()

        runtime.unrealize(list, row: 3)
        _ = runtime.flush()
        runtime.pruneGeometryTargets()
        XCTAssertEqual(runtime.geometryTargets.compactMap { $0.element?.style.id }, ["item-8"])

        XCTAssertNotNil(runtime.realize(list, row: 3))
        XCTAssertEqual(runtime.geometryTargets.compactMap { $0.element?.style.id }, ["item-8", "item-3"])
    }
}
