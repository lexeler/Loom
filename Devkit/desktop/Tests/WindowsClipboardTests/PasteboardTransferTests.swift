#if LOOM_PLATFORM_SERVICES
import Foundation
import PlatformServices
import XCTest
@testable import WindowsClipboard

final class PasteboardTransferTests: XCTestCase {
    func testTelegramTextAndPlainFallbackShareOneOffer() {
        let owner = FakeOwner()
        let board = WindowsPasteboard(Clipboard(owner))
        let telegramText = PlatformPasteboardType("TelegramTextPboardType")
        let payload = Data([0, 0xff, 0, 1])
        board.declareTypes([telegramText, .string])
        XCTAssertNil(board.availableType(from: [telegramText]))
        XCTAssertTrue(board.setData(payload, forType: telegramText))
        XCTAssertTrue(board.setString("Hello 👋", forType: .string))
        let reader = WindowsPasteboard(Clipboard(owner))
        XCTAssertEqual(reader.availableType(from: [telegramText, .string]), telegramText)
        XCTAssertEqual(reader.data(forType: telegramText), payload)
        XCTAssertEqual(reader.string(forType: .string), "Hello 👋")
        XCTAssertTrue(reader.copyText("Another app"))
        XCTAssertFalse(board.setData(payload, forType: telegramText))
        XCTAssertNil(reader.data(forType: telegramText))
        XCTAssertEqual(reader.string(forType: .string), "Another app")
    }

    func testConcealedOfferSurvivesAPlainTextUpdate() {
        let owner = FakeOwner()
        let board = WindowsPasteboard(Clipboard(owner))
        board.declareTypes([.string])
        board.addTypes([.concealed])
        XCTAssertTrue(board.setString("private", forType: .string))
        let reader = WindowsPasteboard(Clipboard(owner))
        XCTAssertEqual(reader.availableType(from: [.concealed]), .concealed)
        XCTAssertTrue(board.copyText("public"))
        XCTAssertNil(reader.availableType(from: [.concealed]))
    }

    func testFailedConcealmentCannotPublishUnmarkedText() {
        let owner = FakeOwner()
        let board = WindowsPasteboard(Clipboard(owner))
        owner.contention = .max
        board.declareTypes([.string, .concealed])
        owner.contention = 0
        XCTAssertFalse(board.setString("private", forType: .string))
        XCTAssertNil(board.string(forType: .string))
        owner.fail = .concealed
        board.declareTypes([.string, .concealed])
        XCTAssertFalse(board.setString("private", forType: .string))
        XCTAssertNil(board.string(forType: .string))
        XCTAssertTrue(board.copyText("public"))
        XCTAssertEqual(board.string(forType: .string), "public")
    }
}
#endif
