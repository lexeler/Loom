#if os(Windows) && LOOM_PLATFORM_SERVICES
import Foundation
import PlatformServices
import PlatformWindows
import WinSDK
import XCTest
@testable import WindowsClipboard

final class TextReaderTests: XCTestCase {
    private let host = HostTextReader()

    private func picture(_ lines: [String], width: Int = 700, height: Int = 200) throws -> PlatformImage {
        let context = CreateCompatibleDC(nil), bitmap = CreateBitmap(Int32(width), Int32(height), 1, 32, nil)
        let font = CreateFontW(-40, 0, 0, 0, 400, 0, 0, 0, DWORD(DEFAULT_CHARSET), DWORD(OUT_DEFAULT_PRECIS), DWORD(CLIP_DEFAULT_PRECIS), DWORD(ANTIALIASED_QUALITY), 0,
                               Array("Arial".utf16) + [0])
        let old = [SelectObject(context, bitmap), SelectObject(context, font)]
        defer {
            old.forEach { SelectObject(context, $0) }
            DeleteObject(bitmap)
            DeleteObject(font)
            DeleteDC(context)
        }
        PatBlt(context, 0, 0, Int32(width), Int32(height), DWORD(WHITENESS))
        for (row, line) in lines.enumerated() { TextOutW(context, 50, Int32(30 + row * 80), Array(line.utf16), Int32(line.utf16.count)) }
        var bytes: [UInt8] = []
        for y in 0 ..< height {
            for x in 0 ..< width {
                let value = UInt8(truncatingIfNeeded: GetPixel(context, Int32(x), Int32(y)) >> 8)
                bytes += [value, value, value, 255]
            }
        }
        return try XCTUnwrap(PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: Data(bytes))))
    }

    func testDrawnTextIsReadInItsPlace() throws {
        let reader = WindowsTextReader(host: host)
        for (language, lines) in [("en", ["The quick brown fox", "jumps over 13 lazy dogs"]), ("ru", ["Привет, это проверка", "Открыть Settings 2026"])] {
            guard host.languages.contains(where: { $0.hasPrefix(language) }) else { continue }
            try reader.read(in: reader.open(picture(lines)))
            let texts = try XCTUnwrap(reader.texts)
            XCTAssertEqual(texts.map(\.text), lines)
            for (row, text) in texts.enumerated() {
                XCTAssertEqual(Double(text.topLeft.x), 50.0 / 700, accuracy: 0.02)
                XCTAssertEqual(Double(text.boundingBox.midY), 1 - Double(52 + row * 80) / 200, accuracy: 0.06)
            }
        }
        try reader.read(in: reader.open(picture([])))
        XCTAssertEqual(reader.texts?.count, 0)
    }

    func testReadingsAtTheSameTimeStayApart() throws {
        try XCTSkipUnless(host.languages.contains { $0.hasPrefix("en") }, "needs the English recognition of Windows")
        let words = ["Orange", "Window", "Garden", "Monday"], pictures = try words.map { try picture([$0]) }
        let lock = NSLock()
        var found = [String?](repeating: nil, count: words.count)
        DispatchQueue.concurrentPerform(iterations: words.count) { index in
            let reader = WindowsTextReader(host: host)
            try? reader.read(in: reader.open(pictures[index]))
            lock.withLock { found[index] = reader.texts?.first?.text }
        }
        XCTAssertEqual(found, words)
    }

    func testWindowsDescribesItsReader() {
        XCTAssertEqual(Set(host.languages).count, host.languages.count)
        XCTAssertGreaterThanOrEqual(host.maximumSide, 1000)
    }
}
#endif
