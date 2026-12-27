import Foundation
import LoomCompiler
import LoomCore
@testable import LoomTools
import XCTest

final class FrameWorkCheckTests: XCTestCase {
    private func lines(_ source: String) throws -> [Int] {
        FrameWorkCheck.sites(try LoomCompiler.compile(source), source: source).map(\.line)
    }

    func testListWorkThatFollowsTheScrollOffsetWarns() throws {
        XCTAssertEqual(try lines("""
        state y = 0
        state items = [3, 1, 2]
        VStack {
            ScrollView(offset: $y) {
                Text(str(sort(items)[0] + y))
            }
            Text(join(unique(items), ",") + str(y))
        }
        """), [5, 7])
    }

    func testWorkInAFuncOrALambdaOfAnExpressionThatReadsTheOffsetWarns() throws {
        XCTAssertEqual(try lines("""
        state y = 0
        state items = [3, 1, 2]
        func top(list, off) { sort(list)[0] + off }
        func near(list, off) {
            sortBy(list, it => it - off)
        }
        VStack {
            ScrollView(offset: $y) { Text(str(top(items, y))) }
            Text(str(near(items, y)[0]))
        }
        """), [3, 5])
    }

    func testATickHandlerThatFiltersWarns() throws {
        XCTAssertEqual(try lines("""
        state source = [3, 1, 2]
        state shown = []
        Text(str(len(shown)))
        on tick(dt) {
            shown = filter(source, it => it > 1)
        }
        """), [5])
        XCTAssertEqual(try lines("""
        state source = [3, 1, 2]
        state shown = []
        func ordered(list) { unique(list) }
        Text(str(len(shown)))
        on tick(dt) {
            shown = ordered(source)
        }
        """), [5])
    }

    func testAScrollOrDragBlockThatSortsWarns() throws {
        XCTAssertEqual(try lines("""
        state source = [3, 1, 2]
        state items = []
        VStack {
            Text("a").onScroll { items = sort(source) }
            Text("b").onDrag { items = unique(source) }
        }
        """), [4, 5])
    }

    func testAListThatTheHandlerKeepsItselfDoesNotWarn() throws {
        XCTAssertEqual(try lines("""
        state bursts = [1, 2, 3]
        state carried = [4, 5]
        func alive(list, now) { filter(list, b => b > now) }
        Text(str(len(bursts) + len(carried)))
        on tick(dt) {
            bursts = filter(bursts, b => b > dt)
            carried = alive(carried, dt)
        }
        Text("x").onDrag { carried = sort(carried) }
        """), [])
    }

    func testAnExpressionThatReadsASlotSetEveryFrameWarns() throws {
        XCTAssertEqual(try lines("""
        state t = 0.0
        state items = [3, 1, 2]
        Text(join(sort(items), ",") + str(t))
        on tick(dt) { t = t + dt }
        """), [3])
    }

    func testWorkThatDoesNotFollowTheFrameDoesNotWarn() throws {
        XCTAssertEqual(try lines("""
        state y = 0
        state t = 0.0
        state items = [3, 1, 2]
        func top(list) { sort(list)[0] }
        VStack {
            ScrollView(offset: $y) {
                VStack {
                    Text(str(sort(items)[0]))
                    Text(join(items, ",")).opacity(y / 100)
                    Text(str(top(items)))
                    Text("x").onTap { items = sort(items) }
                }
            }
            Text("a").onScroll { t = t + 1 }
            Text(str(len(items))).opacity(t)
        }
        on tick(dt) {
            t = t + dt
            if t > 3 { items = sort(items) }
        }
        """), [])
    }

    func testAGeometryPositionInAScrollViewWarnsButItsSizeOrAFixedPlaceDoesNot() throws {
        XCTAssertEqual(try lines("""
        state g = nil
        state fixed = nil
        state items = [3, 1, 2]
        VStack {
            ScrollView { Text("a").geometry($g) }
            Text("b").geometry($fixed)
            Text(str(sort(items)[0] + g.rootY))
            Text(str(sort(items)[0] + g.width))
            Text(str(sort(items)[0] + fixed.rootY))
        }
        """), [7])
    }

    func testTheSameWorkReachedTwiceWarnsOnce() throws {
        XCTAssertEqual(try lines("""
        state y = 0
        state items = [3, 1, 2]
        component Row() { Text(str(sort(items)[0] + y)) }
        ScrollView(offset: $y) { VStack { Row(); Row() } }
        """), [3])
    }

    func testOnlyCheckReportsIt() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("frame-work-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("state y = 0\nstate items = [3, 1, 2]\nScrollView(offset: $y) {\n    Text(str(sort(items)[0] + y))\n}\n".utf8).write(to: folder.appendingPathComponent("screen.loom"))
        let check = LoomPortableCommandLine.run(["loomc", "check", "screen.loom", "--json"], currentDirectory: folder)
        XCTAssertEqual(check.exitCode, 0, check.stdout + check.stderr)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(check.stdout.utf8)) as? [String: Any])
        let issues = try XCTUnwrap(payload["issues"] as? [[String: Any]]).filter { $0["message"] as? String == FrameWorkCheck.message }
        XCTAssertEqual(issues.map { $0["line"] as? Int }, [4])
        XCTAssertEqual(issues.first?["severity"] as? String, "warning")
        let compile = LoomPortableCommandLine.run(["loomc", "screen.loom", "-o", "screen.loomb"], currentDirectory: folder)
        XCTAssertEqual(compile.exitCode, 0, compile.stdout + compile.stderr)
        XCTAssertFalse((compile.stdout + compile.stderr).contains("on every frame of a scroll"))
    }
}
