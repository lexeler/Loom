@testable import LoomCore
import XCTest

final class KernelScopesTests: XCTestCase {
    func testScopesAnswerLikeAStackOfDictionaries() {
        var state: UInt64 = 0x9e37_79b9_7f4a_7c15
        func random(_ limit: Int) -> Int {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return Int(truncatingIfNeeded: state >> 33) % limit
        }
        for _ in 0..<200 {
            var scopes = KScopes<Int, Int>(), levels: [[Int: Int]] = [[:]]
            for step in 0..<120 {
                let key = random(6), known = levels.reversed().lazy.compactMap { $0[key] }.first
                switch random(8) {
                case 0:
                    scopes.push()
                    levels.append([:])
                case 1 where levels.count > 1:
                    scopes.pop()
                    levels.removeLast()
                case 2 where levels.count > 1:
                    scopes.clear()
                    levels[levels.count - 1] = [:]
                case 3 where known == nil:
                    scopes.keep(key, step)
                    levels[0][key] = step
                case 4...:
                    scopes.insert(key, step)
                    levels[levels.count - 1][key] = step
                default: break
                }
                for key in 0..<6 { XCTAssertEqual(scopes[key], levels.reversed().lazy.compactMap { $0[key] }.first) }
            }
        }
    }
}
