import LoomCompiler
import LoomCore
import LoomUI
import XCTest

final class GameKeysTests: XCTestCase {
    private func keys(_ handlers: String, hearsKeyUp: Bool = true) throws -> LoomGameKeys {
        LoomGameKeys(try LoomCompiler.compile(handlers + "\nRect()"), hearsKeyUp: hearsKeyUp)
    }

    func testAKeyIsOfferedOnceAndReleasedByTheNameOfItsPress() throws {
        let keys = try keys("on key(code, down) {}")
        var offers: [[Value]] = []
        func press(_ key: String, _ name: String, isRepeat: Bool = false) -> Bool {
            keys.press(key, name: name, isRepeat: isRepeat) {
                offers.append($0)
                return true
            }
        }
        XCTAssertTrue(press("18", "1"))
        XCTAssertTrue(press("0", "a"))
        for _ in 0..<3 { XCTAssertTrue(press("0", "a", isRepeat: true)) }
        XCTAssertFalse(press("1", "s", isRepeat: true))
        XCTAssertEqual(offers, [[.string("1"), .bool(true)], [.string("a"), .bool(true)]])
        XCTAssertEqual(keys.list, .list([.string("1"), .string("a")]))
        XCTAssertEqual(keys.pressed, ["0", "18"])
        let released = try XCTUnwrap(keys.release("18"))
        XCTAssertEqual(released.name, "1")
        XCTAssertEqual(released.events.map(\.name), ["key"])
        XCTAssertEqual(released.events.map(\.arguments), [[.string("1"), .bool(false)]])
        XCTAssertNil(keys.release("18"))
        XCTAssertTrue(keys.hasTaken)
        XCTAssertNotNil(keys.release("0"))
        XCTAssertFalse(keys.hasTaken)
        XCTAssertEqual(keys.list, .list([]))
    }

    func testAReleaseIsHeardOnlyByTheHandlersThatAskForIt() throws {
        func released(_ handlers: String, hearsKeyUp: Bool = true, drives: Bool = false) throws -> [String]? {
            let keys = try keys(handlers, hearsKeyUp: hearsKeyUp)
            _ = keys.press("0", name: "a", isRepeat: false, drives: drives) { _ in true }
            return keys.release("0")?.events.map(\.name)
        }
        XCTAssertEqual(try released("on key(code) {}"), [])
        XCTAssertEqual(try released("on key(code, down) {}"), ["key"])
        XCTAssertEqual(try released("on keyUp(code) {}"), ["keyUp"])
        XCTAssertEqual(try released("on key(code, down) {}\non keyUp(code) {}"), ["keyUp", "key"])
        XCTAssertEqual(try released("on key(code, down) {}\non keyUp(code) {}", hearsKeyUp: false), ["key"])
        XCTAssertEqual(try released("", drives: true), [])
        XCTAssertNil(try released(""))
    }

    func testAPassedKeyIsHeldButNotTaken() throws {
        let keys = try keys("on key(code, down) {}")
        XCTAssertFalse(keys.press("53", name: "escape", isRepeat: false) { _ in false })
        XCTAssertFalse(keys.press("53", name: "escape", isRepeat: true) { _ in true })
        XCTAssertEqual(keys.list, .list([.string("escape")]))
        XCTAssertNil(keys.release("53"))
        XCTAssertEqual(keys.list, .list([]))
        XCTAssertTrue(keys.press("53", name: "escape", isRepeat: false, drives: true) { _ in false })
        XCTAssertNotNil(keys.release("53"))
        XCTAssertFalse(try self.keys("on keyUp(code) {}").press("53", name: "escape", isRepeat: false) { _ in true })
    }

    func testAKeyReleasedByItsOwnHandlerIsNotTaken() throws {
        let keys = try keys("on key(code, down) {}")
        var released: LoomGameKeys.Release?
        XCTAssertTrue(keys.press("0", name: "a", isRepeat: false) { _ in
            released = keys.release("0")
            return true
        })
        XCTAssertEqual(released?.events.count, 1)
        XCTAssertFalse(keys.hasTaken)
        XCTAssertFalse(keys.press("0", name: "a", isRepeat: true) { _ in true })
    }
}
