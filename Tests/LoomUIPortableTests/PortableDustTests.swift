#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation
@_spi(LoomDesktop) @testable import LoomUI
import XCTest

final class PortableDustTests: XCTestCase {
    private var clock = 0.0
    private let first = CGRect(x: 0, y: 2, width: 40, height: 12), second = CGRect(x: 50, y: 2, width: 20, height: 12), third = CGRect(x: 80, y: 2, width: 30, height: 12)
    private let dust = SpoilerDust.make()

    override func setUp() {
        super.setUp()
        clock = LoomHostClock.now + 100
        LoomHostMotion.now = { [unowned self] in clock }
    }

    override func tearDown() {
        LoomHostMotion.now = { LoomHostClock.now }
        LoomPortableInput.shared.reducesMotion = false
        super.tearDown()
    }

    private func cover(_ words: [CGRect], _ color: LoomColor = .white, rate: Float? = nil) {
        let area = words.reduce(Float(0)) { $0 + Float($1.width * $1.height) }
        SpoilerDust.update(dust, rect: CGRect(x: 1, y: 2, width: 120, height: 20), color: color, wordRects: words, birthRate: rate ?? area * Float(SpoilerDustPlan.wordDensity))
    }

    private var living: [LoomDustLayer.Word] { dust.words.filter { $0.until == .infinity } }

    func testOneWordFillsItsFrameWithTheDensityOfThePlan() throws {
        SpoilerDust.update(dust, rect: CGRect(x: 1, y: 2, width: 40, height: 12), color: .white)
        XCTAssertEqual(dust.frame, CGRect(x: 1, y: 2, width: 40, height: 12))
        let word = try XCTUnwrap(dust.words.first)
        XCTAssertEqual(dust.words.count, 1)
        XCTAssertEqual(word.rect, CGRect(x: 2, y: 2, width: 36, height: 8))
        XCTAssertEqual(word.births, 36 * 8 * 0.35, accuracy: 0.001)
        XCTAssertEqual(word.from, -.infinity)
    }

    func testANewColorKeepsTheWords() {
        cover([first, second])
        let words = dust.words
        clock += 3
        cover([first, second], LoomColor(red: 1, green: 0, blue: 0, alpha: 1))
        XCTAssertEqual(dust.words, words)
        XCTAssertEqual(dust.contentsTint, LoomColor(red: 1, green: 0, blue: 0, alpha: 1))
    }

    func testWordsThatStayKeepTheirParticlesAndTheOthersFade() {
        cover([first, second, third])
        let before = dust.words, longer = CGRect(x: 50, y: 2, width: 26, height: 12)
        clock += 5
        let changed = clock
        cover([first, longer, third])
        XCTAssertEqual(living.map(\.rect), [first, longer, third])
        XCTAssertEqual([living[0], living[2]], [before[0], before[2]])
        XCTAssertEqual(living[1].from, changed)
        XCTAssertFalse(before.map(\.seed).contains(living[1].seed))
        XCTAssertEqual(dust.words.filter { $0.until < .infinity }.map(\.rect), [second])
        XCTAssertEqual(dust.words.first { $0.rect == second }?.until, changed)
        clock += 1.5
        cover([first, third])
        XCTAssertEqual(dust.words.map(\.rect), [longer, first, third])
    }

    func testWordsReplacedBeforeTheyHadAParticleAreForgotten() {
        cover([first])
        clock += 2
        for step in 0 ..< 1000 {
            clock += 1e-6
            cover([first, CGRect(x: 50, y: 2, width: 20 + CGFloat(step % 40), height: 12)])
        }
        XCTAssertEqual(living.count, 2)
        XCTAssertLessThan(dust.words.count, 8)
    }

    func testDustWithoutBirthsRunsOut() {
        cover([first])
        clock += 1
        cover([first], rate: 0)
        XCTAssertTrue(living.isEmpty)
        XCTAssertEqual(dust.words.map(\.until), [clock])
    }

    func testAFrozenLayerGoesOnWhereItStopped() {
        cover([first])
        let start = dust.time()
        clock += 2
        SpoilerDust.freeze(dust, true)
        XCTAssertTrue(dust.isFrozen)
        clock += 10
        XCTAssertEqual(dust.time(), start + 2, accuracy: 1e-6)
        SpoilerDust.freeze(dust, false)
        XCTAssertEqual(dust.time(), start + 2, accuracy: 1e-6)
        clock += 1
        XCTAssertEqual(dust.time(), start + 3, accuracy: 1e-6)
        XCTAssertFalse(dust.isFrozen)
    }

    func testAFrozenLayerCoversNewWordsAtOnce() {
        SpoilerDust.freeze(dust, true)
        cover([first, second])
        let kept = dust.words[0]
        cover([first, third])
        XCTAssertEqual(dust.words.map(\.rect), [first, third])
        XCTAssertEqual(dust.words[0], kept)
        XCTAssertEqual(dust.words.map(\.from), [-.infinity, -.infinity])
    }

    func testReduceMotionHoldsTheDust() {
        cover([first])
        LoomPortableInput.shared.reducesMotion = true
        let held = dust.time()
        clock += 4
        XCTAssertEqual(dust.time(), held)
        SpoilerDust.freeze(dust, true)
        LoomPortableInput.shared.reducesMotion = false
        XCTAssertEqual(dust.time(), held)
        SpoilerDust.freeze(dust, false)
        clock += 1
        XCTAssertEqual(dust.time(), held + 1, accuracy: 1e-6)
    }

    func testAMillionBirthsStayWithinTheLimit() {
        cover([CGRect(x: 0, y: 0, width: 120, height: 9000)], rate: Float(SpoilerDustPlan.maxBirthRate))
        XCTAssertEqual(dust.words.reduce(0) { $0 + $1.births }, 6000, accuracy: 0.01)
    }
}
#endif
