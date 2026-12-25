import LoomCore
import XCTest

final class ParticleRandomTests: XCTestCase {
    private func numbers(_ random: LoomParticleRandom) -> [Double] {
        var random = random
        return (0..<3).map { _ in random.unit() }
    }

    func testASeedAlwaysGivesTheSameNumbers() {
        XCTAssertEqual(numbers(LoomParticleRandom(0)), [0.8833108082136426, 0.43152799704850997, 0.026433771592597743])
        XCTAssertEqual(numbers(LoomParticleRandom(7, stream: 2, number: 5)), [0.15167847205180018, 0.9782839394476708, 0.05216669585440736])
    }

    func testEveryParticleOfEveryStreamHasItsOwnNumbers() {
        var seen: Set<Double> = []
        for stream in 0..<8 {
            for number in -50..<50 {
                let own = numbers(LoomParticleRandom(7, stream: stream, number: number))
                XCTAssertTrue(own.allSatisfy { (0..<1).contains($0) })
                XCTAssertTrue(seen.isDisjoint(with: own))
                seen.formUnion(own)
            }
        }
        XCTAssertEqual(numbers(LoomParticleRandom(7, number: 0)), numbers(LoomParticleRandom(7)))
    }

    func testTheSpreadCoversBothSidesOfZero() {
        var random = LoomParticleRandom(0)
        XCTAssertEqual(random.spread(), 0.8833108082136426 * 2 - 1)
        XCTAssertEqual(random.spread(), 0.43152799704850997 * 2 - 1)
    }
}
