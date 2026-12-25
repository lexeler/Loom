import Foundation
@testable import LoomUI
import XCTest

final class TextMenuSelectionTests: XCTestCase {
    private let string: NSString = "Read the docs today"
    private let word = NSRange(location: 0, length: 4)
    private let link = NSRange(location: 9, length: 4)

    private func menu(_ kind: LoomTextMenuKind = .anywhere, selected: NSRange? = nil, link: NSRange? = nil, header: String? = nil,
                      selectionOnly: Bool = false, native: Bool = false, word: NSRange? = nil) -> LoomTextMenuSelection? {
        LoomTextMenuSelection(kind: kind, string: string, selected: selected, hasLink: link != nil || header != nil, linkRange: link, linkHeader: header,
                              selectionOnly: selectionOnly, nativeSelection: native, word: { word })
    }

    func testTheSelectionComesBeforeTheLinkAndTheWord() throws {
        let selected = NSRange(location: 5, length: 8)
        let menu = try XCTUnwrap(menu(selected: selected, link: link, word: word))
        XCTAssertEqual(menu.range, selected)
        XCTAssertEqual(menu.text, "the docs")
        XCTAssertEqual(menu.linkText, "docs")
        XCTAssertEqual(menu.attributedRange, selected)
        XCTAssertEqual(self.menu(link: link, word: word)?.text, "docs")
        XCTAssertEqual(self.menu(word: word)?.text, "Read")
    }

    func testASelectionOutsideTheTextIsLeftOut() {
        for selected in [NSRange(location: NSNotFound, length: 0), NSRange(location: 3, length: 0), NSRange(location: 15, length: 9), NSRange(location: 3, length: Int.max)] {
            XCTAssertEqual(menu(selected: selected, word: word)?.range, word)
            XCTAssertNil(menu(.linksOrSelection, selected: selected, word: word))
        }
        XCTAssertNil(menu(word: NSRange(location: 15, length: 9))?.range)
    }

    func testACopyRangeCannotSplitASurrogatePair() {
        let string: NSString = "a🙂b"
        func menu(_ range: NSRange) -> LoomTextMenuSelection? {
            LoomTextMenuSelection(kind: .anywhere, string: string, selected: range, hasLink: false, linkRange: nil, linkHeader: nil,
                                  selectionOnly: false, nativeSelection: false, word: { nil })
        }
        XCTAssertEqual(menu(NSRange(location: 1, length: 2))?.text, "🙂")
        XCTAssertNil(menu(NSRange(location: 1, length: 1)))
        XCTAssertNil(menu(NSRange(location: 2, length: 1)))
    }

    func testSelectableTextNeedsALinkOrASelection() {
        XCTAssertNil(menu(.linksOrSelection, word: word))
        XCTAssertEqual(menu(.linksOrSelection, link: link)?.range, link)
        XCTAssertEqual(menu(.linksOrSelection, selected: word)?.range, word)
    }

    func testAQuoteHeaderIsTheTextOfItsLink() throws {
        let menu = try XCTUnwrap(menu(header: "Source"))
        XCTAssertNil(menu.range)
        XCTAssertEqual(menu.text, "Source")
        XCTAssertEqual(menu.linkText, "Source")
        XCTAssertNil(menu.attributedRange)
    }

    func testWithoutARangeTheWholeTextIsMeant() {
        XCTAssertEqual(menu()?.text, string as String)
        XCTAssertEqual(menu()?.attributedRange, NSRange(location: 0, length: string.length))
        XCTAssertNil(menu(native: true)?.attributedRange)
        XCTAssertEqual(menu(selectionOnly: true, native: true)?.text, "")
    }
}
