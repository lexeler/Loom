import XCTest
@testable import WindowsClipboard

final class DropTests: XCTestCase {
    func testURLPriorityAndFallback() {
        let owner = FakeOwner(), url = "https://example.org/a%20b?x=1#c"
        let board = Clipboard(owner)
        XCTAssertTrue(board.copyURL("https://example.org/東京/🚀"))
        XCTAssertEqual(board.url, "https://example.org/東京/🚀")
        XCTAssertTrue(board.copyURL(url))
        XCTAssertEqual(board.url, url)
        XCTAssertEqual(board.text, url)
        owner.offers[.text] = WindowsFormat.text("another label")
        XCTAssertEqual(board.url, url)
        XCTAssertEqual(board.text, "another label")
        owner.offers[.url] = [0xff, 0xda, 0, 0]
        XCTAssertNil(board.url)
        owner.offers[.text] = WindowsFormat.text("tg://resolve?domain=swift")
        XCTAssertEqual(board.url, "tg://resolve?domain=swift")
        XCTAssertFalse(board.copyURL("file:///C:/photo.jpg"))
        XCTAssertFalse(board.copyURL("relative"))
        XCTAssertFalse(board.copyURL("https://"))
        owner.fail = .url
        XCTAssertFalse(board.copyURL(url))
        XCTAssertTrue(owner.offers.isEmpty)
    }

    func testDrivePathsStayPlainText() {
        let board = Clipboard(FakeOwner())
        for path in [#"C:\Users\A\report.txt"#, "d:/photos/東京.png"] {
            XCTAssertTrue(board.copy(path))
            XCTAssertNil(board.url)
            XCTAssertEqual(board.text, path)
        }
        XCTAssertTrue(board.copy("x://example.org/path"))
        XCTAssertEqual(board.url, "x://example.org/path")
        XCTAssertTrue(board.copyURL("x:/resource"))
        XCTAssertEqual(board.url, "x:/resource")
    }

    func testDriveRelativeDotSegmentsStayPlainTextUnlessExplicitlyCopiedAsAURL() {
        let board = Clipboard(FakeOwner())
        for path in ["C:../reports/notes.txt", "d:./notes.txt", #"C:..\notes.txt"#, "C:.", "d:.."] {
            XCTAssertTrue(board.copy(path))
            XCTAssertNil(board.url, path)
            XCTAssertEqual(board.text, path)
        }
        for link in ["x://example.org/a", "x:opaque", "x:.well-known", "x:.../path", "xy:../value"] {
            XCTAssertTrue(board.copy(link))
            XCTAssertEqual(board.url, link)
        }
        XCTAssertTrue(board.copyURL("x:../explicit"))
        XCTAssertEqual(board.url, "x:../explicit")
    }

    func testUNCDropPreservesCombiningMarksAtComponentStarts() throws {
        let cases = [
            (#"\\host\share\two.txt"#, "file://host/share/two.txt"),
            ("\\\\host\\\u{0301}share", "file://host/%CC%81share"),
            ("\\\\host\\\u{0301}share\\\u{0308}e\u{0301}.txt", "file://host/%CC%81share/%CC%88e%CC%81.txt"),
        ]
        for (path, expectedURL) in cases {
            XCTAssertEqual(WindowsFormat.fileURL(path)?.absoluteString, expectedURL)
            let url = try XCTUnwrap(URL(string: expectedURL))
            XCTAssertEqual(WindowsFormat.path(url).map { Array($0.utf16) }, Array(path.utf16))
        }

        let board = Clipboard(FakeOwner())
        let paths = cases.map(\.0)
        XCTAssertTrue(board.copyPaths(paths))
        XCTAssertEqual(board.paths?.map { Array($0.utf16) }, paths.map { Array($0.utf16) })
    }

    func testLocalFileURLRoundTripPreservesLeadingCombiningMark() throws {
        let path = "C:\\\u{0301}file"
        let url = try XCTUnwrap(WindowsFormat.fileURL(path))
        XCTAssertEqual(url.absoluteString, "file:///C:/%CC%81file")
        XCTAssertEqual(WindowsFormat.path(url).map { Array($0.utf16) }, Array(path.utf16))
    }

    func testDropOrderAndCorruptLists() throws {
        let owner = FakeOwner()
        let board = Clipboard(owner)
        let paths = [#"D:\my #1\🎨.png"#, #"\\host\共享\two.txt"#, #"D:\my #1\🎨.png"#]
        let urls = paths.compactMap(WindowsFormat.fileURL)
        XCTAssertEqual(urls.compactMap(WindowsFormat.path), paths)
        XCTAssertEqual(WindowsFormat.path(try XCTUnwrap(URL(string: "file://localhost/C:/photo.jpg"))), #"C:\photo.jpg"#)
        XCTAssertEqual(WindowsFormat.path(try XCTUnwrap(URL(string: "file://LOCALHOST/D:/dir/a%20b.txt"))), #"D:\dir\a b.txt"#)
        XCTAssertEqual(WindowsFormat.path(try XCTUnwrap(URL(string: "file://localhost/share/two.txt"))), #"\\localhost\share\two.txt"#)
        XCTAssertEqual(urls.first?.absoluteString, "file:///D:/my%20%231/%F0%9F%8E%A8.png")
        XCTAssertTrue(board.copyPaths(paths))
        XCTAssertEqual(board.paths, paths)
        let bytes = try XCTUnwrap(owner.offers[.files])
        for index in bytes.indices {
            XCTAssertNil(WindowsFormat.paths(Array(bytes.prefix(index))))
        }
        for (offset, value) in [(0, 2), (0, 21), (3, 255), (16, 0), (21, 216)] {
            var bad = bytes
            bad[offset] = UInt8(value)
            XCTAssertNil(WindowsFormat.paths(bad))
        }
        let invalidPaths = [
            "", "relative", "C:local", "C:\\x\0bad", #"\\.\pipe\name"#, #"\\host"#,
            "\\\\?\\\u{0301}share\\file", "\\\\.\\\u{0301}pipe\\name", "\\\\host\\\\\u{0301}name",
        ]
        for path in invalidPaths {
            XCTAssertFalse(board.copyPaths([path]), path)
        }
        XCTAssertFalse(board.copyPaths(Array(repeating: paths[0], count: 4097)))
        XCTAssertEqual(board.paths, paths)
        XCTAssertTrue(board.copy("replaced"))
        XCTAssertNil(board.paths)
    }
}
