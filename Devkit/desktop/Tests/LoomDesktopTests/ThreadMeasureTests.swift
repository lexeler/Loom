#if os(Linux) || os(Windows)
import CLoomHost
import Foundation
import LoomCore
import LoomNavigation
@_spi(LoomTools) import LoomUI
import XCTest
@testable import LoomDesktop

final class ThreadMeasureTests: XCTestCase {
    private static let texts: [(name: String, text: String)] = [
        ("Latin", "See you at the station at half past seven, bring the tickets and an umbrella."),
        ("Russian", "Встретимся на вокзале в половине восьмого, возьми билеты и зонт, обещали дождь."),
        ("emoji", "Happy birthday 🎂🎉 from all of us 👨‍👩‍👧"),
        ("long", "The new version is out. It opens large chats at once, keeps the place where you stopped reading, and sends photos in the background.\nРаспакуй архив, запусти программу и напиши, если что-то пойдёт не так.\nMMMMM WWWWW iiiii lllll 0123456789")
    ]

    private struct Measured: Equatable {
        let size: CGSize
        let ends: [Int]
    }

    override func setUp() {
        super.setUp()
        prepareDesktopText()
        DesktopStage.install()
    }

    override func tearDown() {
        LoomView.makeSurface = nil
        LoomTextShapers.reset()
        LoomHostMotion.now = { LoomHostClock.now }
        LoomHostMotion.onNeedsFrame = nil
        super.tearDown()
    }

    private func layout(_ text: String) -> LoomHostTextLayout? {
        LoomCoreTextBackend.Label(text, font: .systemFont(ofSize: 14), color: .black).layout(width: 320)?.withFixedColors()
    }

    private func measured(_ layout: LoomHostTextLayout?) -> Measured? {
        layout.map { Measured(size: $0.size, ends: $0.lines.map { NSMaxRange($0.characterRange) }) }
    }

    private func elsewhere<T>(_ body: @escaping () -> T) -> T {
        let done = DispatchSemaphore(value: 0)
        var result: T!
        DispatchQueue(label: "rows").async { result = body(); done.signal() }
        done.wait()
        return result
    }

    func testATextHasOneMeasureOnEveryThread() throws {
        for (name, text) in Self.texts {
            let here = try XCTUnwrap(measured(layout(text))), there = try XCTUnwrap(elsewhere { self.measured(self.layout(text)) })
            XCTAssertEqual(here, there, name)
        }
    }

    private func faces() -> [Face] {
        [Face(family: Palette.system, size: 13, weight: 400), Face(family: Palette.system, size: 17, weight: 600), Face(family: Palette.monospaced, size: 12, weight: 400)]
    }

    private func here(_ text: String, _ face: Face, italic: Bool = false, kern: Double = 0) -> [LoomGlyphCluster] {
        let shaper = HostTextShaper()
        return shaper.clusters(of: text, style: shaper.style(face, italic: italic, kern: kern))
    }

    func testEveryFaceHasTheSameLettersOnAQueue() {
        let shaper = QueueShaper()
        var special = Face(family: Palette.system, size: 14, weight: 400)
        special.tabular = true
        for face in faces() + [special] {
            for (name, text) in Self.texts {
                for (italic, kern) in [(false, 0.0), (true, 0), (false, 1.5)] {
                    let expected = here(text, face, italic: italic, kern: kern)
                    XCTAssertFalse(expected.isEmpty)
                    XCTAssertEqual(elsewhere { shaper.clusters(of: text, face, italic: italic, kern: kern) }, expected, name)
                }
            }
        }
    }

    func testManyQueuesMeasureWhileTheWindowDoes() {
        let faces = faces(), shaper = QueueShaper(), group = DispatchGroup(), lock = NSLock()
        let texts = Self.texts.map(\.text) + (0..<40).map { "message number \($0) — сообщение \($0) 🎉" }
        let expected = faces.map { face in texts.map { here($0, face) } }
        var wrong = 0
        for queue in 0..<8 {
            DispatchQueue(label: "rows \(queue)").async(group: group) {
                for step in 0..<texts.count * faces.count {
                    let at = (step * 7 + queue * 13) % (texts.count * faces.count), (text, face) = (at % texts.count, at / texts.count)
                    if shaper.clusters(of: texts[text], faces[face], italic: false, kern: 0) != expected[face][text] { lock.withLock { wrong += 1 } }
                }
            }
        }
        for (face, texts) in zip(faces, expected).map({ ($0, zip(texts, $1)) }) {
            for (text, expected) in texts { XCTAssertEqual(here(text, face), expected) }
        }
        XCTAssertEqual(group.wait(timeout: .now() + 120), .success)
        XCTAssertEqual(wrong, 0)
    }

    func testNewFontsReachTheQueues() {
        let lock = NSLock(), face = faces()[0], text = Self.texts[1].text, expected = here(text, face)
        var fonts: UInt32 = 1
        let shaper = QueueShaper { lock.withLock { fonts } }
        for _ in 0..<3 { XCTAssertEqual(elsewhere { shaper.clusters(of: text, face, italic: false, kern: 0) }, expected) }
        XCTAssertEqual(shaper.renewals, 1)
        lock.withLock { fonts = 2 }
        for _ in 0..<3 { XCTAssertEqual(elsewhere { shaper.clusters(of: text, face, italic: false, kern: 0) }, expected) }
        XCTAssertEqual(shaper.renewals, 2)
    }

    func testLongUseKeepsLittle() {
        let shaper = QueueShaper(byteLimit: 4096), face = faces()[0]
        for number in 0..<200 {
            let text = "message \(number) " + String(repeating: "word ", count: 20)
            XCTAssertEqual(shaper.clusters(of: text, face, italic: false, kern: 0), here(text, face))
        }
        XCTAssertGreaterThan(shaper.renewals, 4)
        let long = String(repeating: "long text ", count: 1000)
        XCTAssertEqual(shaper.clusters(of: long, face, italic: false, kern: 0), here(long, face))
    }

    func testManyShortTextsFromSeveralQueues() {
        let shaper = QueueShaper(), face = faces()[0], group = DispatchGroup(), lock = NSLock()
        var short = 0
        for queue in 0..<8 {
            DispatchQueue(label: "rows \(queue)").async(group: group) {
                for number in 0..<2500 where shaper.clusters(of: "\(queue) \(number)", face, italic: false, kern: 0).count < 3 { lock.withLock { short += 1 } }
            }
        }
        XCTAssertEqual(group.wait(timeout: .now() + 300), .success)
        XCTAssertEqual(short, 0)
    }

    func testAPictureOnTheSameThreadTakesNothingAway() {
        let text = Self.texts[3].text, expected = measured(layout(text))
        let both = elsewhere { () -> [Measured?] in
            let before = self.measured(self.layout(text))
            XCTAssertTrue(loom_ink_begin())
            let during = self.measured(self.layout(text))
            loom_ink_end()
            return [before, during, self.measured(self.layout(text))]
        }
        XCTAssertEqual(both, [expected, expected, expected])
    }

    func testCostOfAHistory() throws {
        guard let count = ProcessInfo.processInfo.environment["LOOM_MEASURE_HISTORY"].flatMap(Int.init) else { throw XCTSkip("only for a measurement") }
        let kind = ProcessInfo.processInfo.environment["LOOM_MEASURE_KIND"] ?? "chat"
        let texts = (0..<count).map { number -> String in
            switch kind {
            case "short": return number % 3 == 0 ? "OK" : number % 3 == 1 ? "\(number % 24):\(number % 60)" : "Name \(number)"
            case "lines": return "first line\nsecond line \(number % 10)\nthird line"
            default: return "\(number) " + Self.texts[number % Self.texts.count].text
            }
        }
        let done = DispatchSemaphore(value: 0), began = DispatchTime.now()
        var ended = began
        let queues = ProcessInfo.processInfo.environment["LOOM_MEASURE_QUEUES"].flatMap(Int.init) ?? 1, group = DispatchGroup(), lock = NSLock()
        var slowest = 0.0
        for queue in 0..<queues {
            DispatchQueue(label: "rows \(queue)").async(group: group) {
                for index in stride(from: queue, to: texts.count, by: queues) {
                    let start = DispatchTime.now()
                    _ = self.layout(texts[index])
                    let took = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e6
                    lock.withLock { slowest = max(slowest, took) }
                }
            }
        }
        group.notify(queue: DispatchQueue(label: "end")) {
            ended = .now()
            done.signal()
        }
        var waits: [Double] = []
        let shaper = HostTextShaper(), style = shaper.style(faces()[0])
        while done.wait(timeout: .now()) == .timedOut {
            let start = DispatchTime.now()
            _ = shaper.clusters(of: "line \(waits.count)", style: style)
            waits.append(Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e6)
            if ProcessInfo.processInfo.environment["LOOM_MEASURE_IDLE"] != nil { done.wait(); break }
            usleep(500)
        }
        waits.sort()
        if let status = try? String(contentsOfFile: "/proc/self/status", encoding: .utf8) {
            print("HISTORY memory", status.split(separator: "\n").filter { $0.hasPrefix("VmHWM") || $0.hasPrefix("VmRSS") }.joined(separator: " "))
        }
        print("HISTORY \(kind) \(count) messages on \(queues) queues, slowest message \(slowest) ms, all \(Double(ended.uptimeNanoseconds - began.uptimeNanoseconds) / 1e6) ms, main thread \(waits.count) lines, median \(waits.isEmpty ? 0 : waits[waits.count / 2]) ms, longest \(waits.last ?? 0) ms")
    }
}
#endif
