#if os(Linux)
import Foundation
#endif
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

    private struct RetainedPictures: Codable {
        let count: Int
        let memory: SettledMemory
    }

    private func retainPictures() throws -> RetainedPictures {
        var kept: [[UInt8]] = []
        let memory = try play { kept.append(picture($0)) }
        return RetainedPictures(count: kept.count, memory: memory)
    }

    #if os(Linux)
    private static let resultPathKey = "LOOM_SETTLED_MEMORY_TEST_RESULT"

    private func retainPicturesInFreshProcess() throws -> RetainedPictures {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let resultURL = directory.appendingPathComponent("memory.json")
        let child = Process()
        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        child.arguments = ["LoomDesktopTests.SettledMemoryTests/testASceneThatKeepsEveryPictureGrows"]
        var environment = ProcessInfo.processInfo.environment
        environment[Self.resultPathKey] = resultURL.path
        child.environment = environment
        let output = Pipe()
        child.standardOutput = output
        child.standardError = output
        try child.run()
        let transcript = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        child.waitUntilExit()
        XCTAssertEqual(child.terminationReason, .exit, transcript)
        XCTAssertEqual(child.terminationStatus, 0, transcript)
        return try JSONDecoder().decode(RetainedPictures.self, from: Data(contentsOf: resultURL))
    }
    #endif

    func testASceneThatKeepsEveryPictureGrows() throws {
        #if os(Linux)
        let result: RetainedPictures
        if let path = ProcessInfo.processInfo.environment[Self.resultPathKey] {
            result = try retainPictures()
            try JSONEncoder().encode(result).write(to: URL(fileURLWithPath: path), options: .atomic)
        } else {
            result = try retainPicturesInFreshProcess()
        }
        #else
        let result = try retainPictures()
        #endif
        XCTAssertEqual(result.count, SettledMemory.frames)
        XCTAssertGreaterThan(result.memory.grownMegabytes, 100)
        XCTAssertGreaterThan(result.memory.peakMegabytes, result.memory.grownMegabytes)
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
