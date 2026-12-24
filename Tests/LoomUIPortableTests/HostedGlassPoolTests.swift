import LoomCore
@testable import LoomUI
import XCTest

final class HostedGlassPoolTests: XCTestCase {
    private final class Slot: LoomHostedGlassMember {
        let poolKey: String
        let spec: Int
        init(_ key: String, _ spec: Int = 0) {
            poolKey = key
            self.spec = spec
        }
    }

    private let pool = LoomHostedGlassPool<Slot>()
    private let disabled = Value.record(["reuse": .bool(false)])

    private func take(_ key: String, spec: Int = 0, backdrop: Value = .null) -> Slot? {
        pool.acquire(current: nil, key: key, backdrop: backdrop, blends: { _ in false },
                     matchesSpec: { $0.spec == spec }, matchesTint: { $0.spec / 10 == spec / 10 },
                     retire: { _ in XCTFail() }, make: { nil })?.slot
    }

    func testExactTintAndNewestAreConsumedOncePerKey() {
        let slots = [Slot("day", 11), Slot("day", 11), Slot("day", 12), Slot("day", 20), Slot("night", 11)]
        for slot in slots { pool.recycle(slot, backdrop: .null) }
        XCTAssertTrue(take("day", spec: 11) === slots[1])
        XCTAssertTrue(take("day", spec: 13) === slots[2])
        XCTAssertTrue(take("day", spec: 30) === slots[3])
        XCTAssertTrue(take("day", spec: 11) === slots[0])
        XCTAssertNil(take("day"))
        XCTAssertTrue(take("night") === slots[4])
    }

    func testBlendingReplacementStaysMountedWhenCreationFails() {
        let old = Slot("day")
        func replace() -> (slot: Slot, replaced: Slot?)? {
            pool.acquire(current: old, key: "night", backdrop: .null, blends: { _ in true },
                         matchesSpec: { _ in true }, matchesTint: { _ in true },
                         retire: { _ in XCTFail() }, make: { nil })
        }
        XCTAssertNil(replace())
        let next = Slot("night")
        pool.recycle(next, backdrop: .null)
        let result = replace()
        XCTAssertTrue(result?.slot === next)
        XCTAssertTrue(result?.replaced === old)
    }

    func testCurrentMemberWinsAndRetirementPrecedesCreation() {
        let old = Slot("day")
        var retired = false
        for key in ["day", "night"] {
            let result = pool.acquire(current: old, key: key, backdrop: disabled,
                                      blends: { _ in false }, matchesSpec: { _ in false }, matchesTint: { _ in false },
                                      retire: { slot in
                                          retired = true
                                          self.pool.recycle(slot, backdrop: .null)
                                      }, make: {
                                          XCTAssertTrue(retired)
                                          return nil
                                      })
            if key == "day" {
                XCTAssertTrue(result?.slot === old)
                XCTAssertFalse(retired)
            } else {
                XCTAssertNil(result)
                XCTAssertTrue(take("day") === old)
            }
        }
    }

    func testOverflowAndOptedOutMembersAreReleased() {
        for _ in 0..<8 { pool.recycle(Slot("day"), backdrop: .null) }
        weak var overflow: Slot?
        weak var excluded: Slot?
        do {
            let ninth = Slot("day"), optedOut = Slot("night")
            overflow = ninth
            excluded = optedOut
            pool.recycle(ninth, backdrop: .null)
            pool.recycle(optedOut, backdrop: disabled)
        }
        XCTAssertNil(overflow)
        XCTAssertNil(excluded)
        XCTAssertNil(take("day", backdrop: disabled))
        for _ in 0..<8 { XCTAssertNotNil(take("day")) }
        XCTAssertNil(take("day"))
    }
}
