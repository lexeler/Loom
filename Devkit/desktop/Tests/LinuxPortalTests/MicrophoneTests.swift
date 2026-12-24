import Foundation
import PlatformLinux
import PlatformServices
import XCTest
@testable import LinuxPortal

final class MicrophoneTests: XCTestCase {
    private let queue = DispatchQueue(label: "microphone")
    private var devices: PlatformCaptureDevices {
        let idle = LinuxIdleTime(isWaylandSession: false, mutter: { nil }, screenSaver: { nil })
        return LinuxPlatform(portal: nil, notifications: nil, monitors: nil, idle: idle).captureDevices
    }

    func testARefusingSoundServerIsADenial() throws {
        try XCTSkipIf(geteuid() == 0, "root may read every folder")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), before = ProcessInfo.processInfo.environment["PULSE_SERVER"]
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0])
        setenv("PULSE_SERVER", folder.appendingPathComponent("native").path, 1)
        defer {
            if let before { setenv("PULSE_SERVER", before, 1) } else { unsetenv("PULSE_SERVER") }
            try? FileManager.default.removeItem(at: folder)
        }
        XCTAssertThrowsError(try devices.startMicrophone(uniqueID: nil, on: queue) { _ in }) { XCTAssertEqual($0 as? PlatformMicrophoneError, .denied) }
        XCTAssertThrowsError(try devices.startMicrophone(uniqueID: "missing", on: queue) { _ in }) { XCTAssertEqual($0 as? PlatformMicrophoneError, .unavailable) }
    }

    func testTheMicrophoneOnTheDevice() throws {
        guard let path = ProcessInfo.processInfo.environment["LOOM_MICROPHONE_SMOKE"] else { throw XCTSkip("LOOM_MICROPHONE_SMOKE names no file for the recording") }
        var sound: [UInt8] = [], others: [PlatformMicrophoneEvent] = []
        let isFull = expectation(description: "ten seconds are recorded"), started = Date()
        isFull.assertForOverFulfill = false
        let microphone = try devices.startMicrophone(uniqueID: nil, on: queue) { event in
            if case let .sound(bytes) = event { sound += bytes } else { others.append(event) }
            if sound.count >= 960_000 || !others.isEmpty { isFull.fulfill() }
        }
        wait(for: [isFull], timeout: 15)
        microphone.stop()
        try queue.sync {
            try Data(sound).write(to: URL(fileURLWithPath: path))
            XCTAssertEqual(others, [])
            XCTAssertEqual(microphone.sampleRate, 48_000)
            XCTAssertEqual(Date().timeIntervalSince(started), 10, accuracy: 0.5)
            XCTAssertGreaterThan(sound.enumerated().map { $0.offset % 2 == 1 ? Int8(bitPattern: $0.element).magnitude : 0 }.max() ?? 0, 1)
        }
    }
}
