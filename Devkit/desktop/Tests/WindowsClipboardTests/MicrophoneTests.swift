#if os(Windows) && LOOM_PLATFORM_SERVICES
import CLoomHost
import Foundation
import PlatformServices
import PlatformWindows
import XCTest
@testable import WindowsClipboard

final class MicrophoneTests: XCTestCase {
    private final class Device {
        private let lock = NSLock()
        private var parts: [(samples: [Int16], end: UInt32, moved: Bool)] = []
        private var asked: [String] = []
        private var closings: [UInt32] = []
        private var id: UInt32 = 0
        var opened = LoomMicrophone(rate: 44_100, end: 0)

        var endpoints: [String] { lock.withLock { asked } }
        var closed: [UInt32] { lock.withLock { closings } }
        var line: MicrophoneLine {
            MicrophoneLine(open: { [self] id, endpoint in
                lock.withLock { (self.id, asked) = (id, asked + [endpoint]) }
                return opened
            }, read: { [self] _, samples in
                lock.withLock {
                    guard !parts.isEmpty else { return LoomRecorded(count: 0, end: 0, moved: false) }
                    let part = parts.removeFirst()
                    samples.replaceSubrange(0 ..< part.samples.count, with: part.samples)
                    return LoomRecorded(count: UInt32(part.samples.count), end: part.end, moved: part.moved)
                }
            }, close: { [self] id in lock.withLock { closings.append(id) } })
        }

        func send(_ samples: [Int16] = [], end: WindowsMicrophoneEnd? = nil, moved: Bool = false) {
            let id = lock.withLock {
                parts.append((samples, end?.rawValue ?? 0, moved))
                return self.id
            }
            HostMicrophone.ready(id)
        }
    }

    private let device = Device()
    private let queue = DispatchQueue(label: "microphone")
    private var events: [PlatformMicrophoneEvent] = []

    private func start(_ uniqueID: String? = nil, _ handler: ((PlatformMicrophoneEvent) -> Void)? = nil) throws -> PlatformMicrophone {
        try WindowsCaptureDevices(microphone: HostMicrophone(line: device.line)).startMicrophone(uniqueID: uniqueID, on: queue) { [self] event in
            events.append(event)
            handler?(event)
        }
    }

    func testThePlatformOpensTheMicrophoneOfTheHost() {
        let endpoint = "{0.0.1.00000000}.{none}"
        let saved = Platform.current
        defer { Platform.install(saved) }
        Platform.install(WindowsPlatform(FakeOwner(), microphone: HostMicrophone(line: device.line)))
        let devices = Platform.current.captureDevices
        XCTAssertNoThrow(try devices.startMicrophone(uniqueID: endpoint, on: queue) { _ in }.stop())
        XCTAssertEqual(device.endpoints, [endpoint])
        let opened = HostMicrophone.lastID
        XCTAssertThrowsError(try WindowsPlatform(FakeOwner()).captureDevices.startMicrophone(uniqueID: endpoint, on: queue) { XCTFail("\($0)") }) {
            XCTAssertTrue($0 is PlatformMicrophoneError)
        }
        XCTAssertEqual(HostMicrophone.lastID, opened + 1)
    }

    func testDeniedAccessAndAMissingDeviceAreDifferentErrors() {
        for (end, expected) in [(WindowsMicrophoneEnd.denied, PlatformMicrophoneError.denied), (.unavailable, .unavailable)] {
            device.opened = LoomMicrophone(rate: 0, end: end.rawValue)
            XCTAssertThrowsError(try start()) { XCTAssertEqual($0 as? PlatformMicrophoneError, expected) }
            XCTAssertNil(HostMicrophone.listeners[HostMicrophone.lastID])
        }
        device.send([1])
        queue.sync {}
        XCTAssertEqual(events, [])
        XCTAssertEqual(device.closed, [])
    }

    func testSoundIsLittleEndianAndAnotherDeviceComesBeforeItsSound() throws {
        let microphone = try start("chosen")
        device.send([1, -2, .min])
        device.send([256], moved: true)
        device.send(moved: true)
        queue.sync {}
        XCTAssertEqual(device.endpoints, ["chosen"])
        XCTAssertEqual(microphone.sampleRate, 44_100)
        XCTAssertEqual(events, [.sound([1, 0, 254, 255, 0, 128]), .routeChanged, .sound([0, 1]), .routeChanged])
        microphone.stop()
        XCTAssertEqual(device.closed.count, 1)
    }

    func testAnUnpluggedDeviceIsLostOnceAfterItsLastSound() throws {
        let microphone = try start()
        device.send([7])
        device.send(end: .lost)
        queue.sync {}
        device.send([8])
        queue.sync {}
        XCTAssertEqual(events, [.sound([7, 0]), .lost])
        microphone.stop()
        XCTAssertEqual(device.closed.count, 1)
    }

    func testStoppingInsideTheHandlerIsTheLastEvent() throws {
        var microphone: PlatformMicrophone?
        microphone = try start { _ in microphone?.stop() }
        queue.sync {
            device.send([1])
            device.send([2])
        }
        queue.sync {}
        XCTAssertEqual(events, [.sound([1, 0])])
        XCTAssertEqual(device.closed.count, 1)
    }

    func testTwoRecordingsDoNotHearEachOther() throws {
        let other = Device()
        let first = try start()
        let second = try WindowsCaptureDevices(microphone: HostMicrophone(line: other.line)).startMicrophone(uniqueID: nil, on: queue) { XCTFail("\($0)") }
        device.send([3])
        first.stop()
        queue.sync {}
        device.send([4])
        queue.sync {}
        XCTAssertLessThanOrEqual(events.count, 1)
        XCTAssertEqual(other.closed, [])
        second.stop()
        XCTAssertEqual(other.closed.count, 1)
        XCTAssertNotEqual(device.closed, other.closed)
    }

    func testThirtyTwoRecordingsAndRapidRestartsCloseEachLineOnce() throws {
        let devices = (0 ..< 32).map { _ in Device() }
        let captures = devices.map { WindowsCaptureDevices(microphone: HostMicrophone(line: $0.line)) }
        let unexpected: (PlatformMicrophoneEvent) -> Void = { XCTFail("event arrived after stop: \($0)") }
        try queue.sync {
            let recordings = try captures.map { try $0.startMicrophone(uniqueID: nil, on: queue, unexpected) }
            for device in devices { device.send([1]) }
            for recording in recordings { recording.stop() }
            for _ in 0 ..< 32 {
                let recording = try captures[0].startMicrophone(uniqueID: nil, on: queue, unexpected)
                devices[0].send([2])
                recording.stop()
            }
        }
        queue.sync {}
        XCTAssertEqual(devices.map { $0.closed.count }, [33] + Array(repeating: 1, count: 31))
        XCTAssertEqual(Set(devices.flatMap { $0.closed }).count, 64)
        XCTAssertTrue(devices.flatMap { $0.closed }.allSatisfy { HostMicrophone.listeners[$0] == nil })
    }

    func testTenSecondsOfTheMicrophoneAreRecorded() throws {
        guard ProcessInfo.processInfo.environment["LOOM_MICROPHONE_SMOKE"] == "1" else { throw XCTSkip("LOOM_MICROPHONE_SMOKE=1 records ten seconds of the default microphone and keeps only its length and loudness") }
        let devices = WindowsPlatform(FakeOwner()).captureDevices
        var started: Date?, count = 0, peak = 0, sum = 0.0
        let lost = expectation(description: "the device is lost")
        lost.isInverted = true
        let microphone = try devices.startMicrophone(uniqueID: nil, on: queue) { event in
            switch event {
            case let .sound(bytes):
                started = started ?? Date()
                for index in stride(from: 0, to: bytes.count, by: 2) {
                    let level = abs(Int(Int16(bitPattern: UInt16(bytes[index]) | UInt16(bytes[index + 1]) << 8)))
                    (count, peak, sum) = (count + 1, max(peak, level), sum + Double(level * level))
                }
            case .routeChanged: print("another default device")
            case .lost: lost.fulfill()
            }
        }
        wait(for: [lost], timeout: 10)
        microphone.stop()
        let elapsed = try queue.sync { try -XCTUnwrap(started).timeIntervalSinceNow }
        let length = Double(count) / Double(microphone.sampleRate)
        print("rate \(microphone.sampleRate), \(length) s, peak \(peak), mean \((sum / Double(max(count, 1))).squareRoot())")
        XCTAssertEqual(length, elapsed, accuracy: 0.3)
        XCTAssertGreaterThan(peak, 0)
    }
}
#endif
