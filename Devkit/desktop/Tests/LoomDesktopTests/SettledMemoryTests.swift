import LoomBenchScenes
import XCTest

final class SettledMemoryTests: XCTestCase {
    private func play(_ frame: (Int) -> Void) throws -> SettledMemory {
        var footprints = [ProcessMemory.megabytes]
        try XCTSkipUnless(ProcessMemory.isReadable, "LoomDesktop reads its memory on Linux and Windows")
        for index in 1...SettledMemory.frames {
            frame(index)
            footprints.append(ProcessMemory.megabytes)
        }
        return SettledMemory(footprints)
    }

    private func picture(_ index: Int) -> [UInt8] { [UInt8](repeating: UInt8(index % 251 + 1), count: 1 << 18) }

    func testASceneThatKeepsEveryPictureGrows() throws {
        var filler: [[UInt8]] = [], kept: [[UInt8]] = [], fresh = 0
        while ProcessMemory.isReadable, fresh < 40, filler.count < 2_000 {
            let before = ProcessMemory.megabytes
            filler.append(picture(filler.count))
            fresh = ProcessMemory.megabytes - before < 0.2 ? 0 : fresh + 1
        }
        let memory = try play { kept.append(picture($0)) }
        XCTAssertEqual(kept.count, SettledMemory.frames)
        XCTAssertFalse(filler.isEmpty)
        XCTAssertGreaterThan(memory.grownMegabytes, 100)
        XCTAssertGreaterThan(memory.peakMegabytes, memory.grownMegabytes)
    }

    func testASceneThatReplacesItsPictureDoesNotGrow() throws {
        var shown: [UInt8] = []
        let memory = try play { shown = picture($0) }
        XCTAssertEqual(shown.count, 1 << 18)
        XCTAssertLessThan(memory.grownMegabytes, 5)
    }

    func testAPeakThatGoesAwayIsNotGrowth() {
        let memory = SettledMemory([100] + (1...600).map { $0 == 300 ? 180 : 101 })
        XCTAssertEqual(memory.peakMegabytes, 180)
        XCTAssertEqual(memory.grownMegabytes, 1)
        XCTAssertEqual(SettledMemory([100, 110, 120, 130]).grownMegabytes, 15)
        XCTAssertEqual(SettledMemory([100, 90, 80]).grownMegabytes, 0)
    }

    func testAFailedReadingLeavesNoResult() {
        let failed: [[Double]] = [[], [0, 100, 101], [100, 0, 101], [100, 101, 0]]
        for readings in failed {
            XCTAssertEqual(SettledMemory(readings).peakMegabytes, 0)
            XCTAssertEqual(SettledMemory(readings).grownMegabytes, 0)
        }
    }
}
