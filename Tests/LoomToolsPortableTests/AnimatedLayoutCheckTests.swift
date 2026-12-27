import Foundation
import LoomCompiler
import LoomCore
@testable import LoomTools
import XCTest

final class AnimatedLayoutCheckTests: XCTestCase {
    private func lines(_ source: String) throws -> [Int] {
        AnimatedLayoutCheck.sites(try LoomCompiler.compile(source)).map(\.line)
    }

    func testAnimatedSizeOfALargeSubtreeWarns() throws {
        XCTAssertEqual(try lines("""
        state w = 100
        VStack {
            VStack {
                Text("1"); Text("2"); Text("3"); Text("4"); Text("5"); Text("6"); Text("7"); Text("8"); Text("9"); Text("10"); Text("11")
            }.frame(width: w)
            Button("Go") { withAnimation(0.3) { w = 300 } }
        }
        """), [3])
    }

    func testAnimatedPaddingWarnsAndAnOwnAnimationAloneDoesNot() throws {
        XCTAssertEqual(try lines("""
        state inset = 0
        state h = 80
        VStack {
            VStack { Text("1"); Text("2"); Text("3"); Text("4"); Text("5"); Text("6"); Text("7"); Text("8"); Text("9"); Text("10"); Text("11") }.padding(leading: inset)
            VStack { Text("1"); Text("2"); Text("3"); Text("4"); Text("5"); Text("6"); Text("7"); Text("8"); Text("9"); Text("10"); Text("11") }.frame(height: h).animation(0.3)
            Button("Go") { withAnimation(0.3) { inset = 20 } }
            Button("Tall") { h = 200 }
        }
        """), [4])
    }

    func testSmallViewsAndPlainChangesDoNotWarn() throws {
        XCTAssertEqual(try lines("""
        state w = 100
        state plain = 100
        VStack {
            Rect().fill(.accent).frame(width: w, height: 8)
            VStack { Text("1"); Text("2"); Text("3") }.frame(width: w)
            VStack { Text("1"); Text("2"); Text("3"); Text("4"); Text("5"); Text("6"); Text("7"); Text("8"); Text("9"); Text("10"); Text("11") }.frame(width: plain)
            VStack { Text("1"); Text("2"); Text("3"); Text("4"); Text("5"); Text("6"); Text("7"); Text("8"); Text("9"); Text("10"); Text("11") }.frame(width: 100)
            Button("Go") { withAnimation(0.3) { w = 300 }; plain = 300 }
        }
        """), [])
    }

    func testATransformAndASectionThatOpensDoNotWarn() throws {
        XCTAssertEqual(try lines("""
        state x = 0
        state open = false
        VStack {
            VStack { Text("1"); Text("2"); Text("3"); Text("4"); Text("5"); Text("6"); Text("7"); Text("8"); Text("9"); Text("10"); Text("11") }.offset(x: x)
            VStack {
                Text("Items")
                if open { VStack { Text("1"); Text("2"); Text("3"); Text("4"); Text("5"); Text("6"); Text("7"); Text("8"); Text("9"); Text("10") } }
            }.frame(height: open ? 200 : 40).clip()
            VStack { Text("Items"); if open { VStack { Text("1"); Text("2"); Text("3"); Text("4"); Text("5"); Text("6"); Text("7"); Text("8"); Text("9"); Text("10") } } }.frame(height: open ? 200 : 40)
            Button("Go") { withAnimation(0.3) { x = 20; open.toggle() } }
        }
        """), [])
    }

    func testAComponentUsedTwiceWarnsOnce() throws {
        XCTAssertEqual(try lines("""
        state w = 100
        component Panel() {
            VStack { Text("1"); Text("2"); Text("3"); Text("4"); Text("5"); Text("6"); Text("7"); Text("8"); Text("9"); Text("10"); Text("11") }.frame(width: w)
        }
        VStack { Panel(); Panel(); Button("Go") { withAnimation(0.3) { w = 300 } } }
        """), [3])
    }

    func testOnlyCheckReportsIt() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("animated-layout-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = """
        state w = 100
        VStack {
            VStack { Text("1"); Text("2"); Text("3"); Text("4"); Text("5"); Text("6"); Text("7"); Text("8"); Text("9"); Text("10"); Text("11") }.frame(width: w)
            Button("Go") { withAnimation(0.3) { w = 300 } }
        }

        """
        try Data(source.utf8).write(to: folder.appendingPathComponent("screen.loom"))
        let check = LoomPortableCommandLine.run(["loomc", "check", "screen.loom", "--json"], currentDirectory: folder)
        XCTAssertEqual(check.exitCode, 0, check.stdout + check.stderr)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(check.stdout.utf8)) as? [String: Any])
        let issues = try XCTUnwrap(payload["issues"] as? [[String: Any]]).filter { $0["message"] as? String == AnimatedLayoutCheck.message }
        XCTAssertEqual(issues.map { $0["line"] as? Int }, [3])
        XCTAssertEqual(issues.first?["severity"] as? String, "warning")
        let compile = LoomPortableCommandLine.run(["loomc", "screen.loom", "-o", "screen.loomb"], currentDirectory: folder)
        XCTAssertEqual(compile.exitCode, 0, compile.stdout + compile.stderr)
        XCTAssertFalse((compile.stdout + compile.stderr).contains("An animated size, padding or spacing"))
    }
}
