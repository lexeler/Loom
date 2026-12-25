@testable import LoomDesktop
import XCTest

final class SymbolFallbackTests: XCTestCase {
    func testAMissingSymbolDrawsItsFallbackInTheSymbolColor() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for (name, path) in [("optionLock", "M2 2H22V12H2Z"), ("star", "M2 2H12V22H2Z")] {
            try Data("<svg width=\"24\" height=\"24\" viewBox=\"0 0 24 24\"><path d=\"\(path)\" fill=\"#00aa44\"/></svg>".utf8).write(to: folder.appendingPathComponent("\(name).svg"))
        }
        func shot(_ image: String) throws -> Data {
            let page = folder.appendingPathComponent("page.loom"), file = folder.appendingPathComponent("shot.png")
            try Data("ZStack { \(image).frame(width: 24, height: 24) }".utf8).write(to: page)
            let options = try Options([page.path, "--icons", folder.path, "--size", "40,40", "--shot", file.path])
            XCTAssertTrue(try Desktop.run(Screen(options), options))
            return try Data(contentsOf: file)
        }
        let missing = "Image(\"no.such.symbol\").symbol(fallback: \"icon.optionLock\")", lock = "Image(\"icon.optionLock\")", blank = try shot("Rect()")
        let red = try shot("\(lock).tint(\"#FF0000\")")
        XCTAssertNotEqual(red, blank)
        XCTAssertNotEqual(red, try shot(lock))
        XCTAssertEqual(try shot("\(missing).color(\"#FF0000\")"), red)
        XCTAssertEqual(try shot("\(missing).color(\"#0000FF\").tint(\"#FF0000\")"), red)
        XCTAssertEqual(try shot(missing), try shot("\(lock).tint(.accent)"))
        XCTAssertEqual(try shot("Image(\"star\").symbol(fallback: \"icon.optionLock\")"), try shot("Image(\"star\")"))
        XCTAssertEqual(try shot("Image(\"no.such.symbol\").symbol(size: 12)"), blank)
        XCTAssertNotEqual(try shot("Image(\"no.such.symbol\")"), blank)
    }

    private func star(_ view: String, icon: String = "star", rightToLeft: Bool = false) throws -> Data {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("<svg width=\"24\" height=\"12\" viewBox=\"0 0 24 12\"><path d=\"M0 0H24V12H0Z\" fill=\"#00aa44\"/></svg>".utf8).write(to: folder.appendingPathComponent("\(icon).svg"))
        let page = folder.appendingPathComponent("page.loom"), file = folder.appendingPathComponent("shot.png")
        try Data("ZStack { \(view) }".utf8).write(to: page)
        var arguments = [page.path, "--icons", folder.path, "--size", "60,60", "--shot", file.path]
        if rightToLeft {
            let mock = folder.appendingPathComponent("mock.json")
            try Data("{\"direction\": \"rtl\"}".utf8).write(to: mock)
            arguments += ["--mock", mock.path]
        }
        let options = try Options(arguments)
        XCTAssertTrue(try Desktop.run(Screen(options), options))
        return try Data(contentsOf: file)
    }

    private func bar(_ width: Int, _ height: Int) -> String { "Rect().fill(\"#00aa44\").frame(width: \(width), height: \(height))" }

    func testASymbolHasItsSizeAndNotThatOfTheFrame() throws {
        let frame = ".frame(width: 40, height: 40)"
        XCTAssertEqual(try star("Image(\"star\")\(frame)"), try star(bar(40, 20)))
        XCTAssertEqual(try star("Image(\"star\").symbol(size: 12)\(frame)"), try star(bar(12, 6)))
        XCTAssertEqual(try star("Image(\"star\").symbol(size: 90)\(frame)"), try star(bar(40, 20)))
        XCTAssertEqual(try star("Image(\"star\").symbol(weight: .semibold)\(frame)"), try star(bar(40, 20)))
    }

    func testAContentModePlacesTheSymbolAsAPictureOfItsSize() throws {
        let frame = ".symbol(size: 12).frame(width: 40, height: 40)"
        XCTAssertEqual(try star("Image(\"star\").contentMode(\"center\")\(frame)"), try star(bar(12, 6)))
        XCTAssertEqual(try star("Image(\"star\").contentMode(\"fit\")\(frame)"), try star(bar(40, 20)))
        XCTAssertEqual(try star("Image(\"star\").contentMode(\"center\").symbol(size: 48).frame(width: 20, height: 40)"), try star(bar(20, 24)))
    }

    func testADocumentCanAskForASymbolOfTheIconSet() throws {
        let choice = { (name: String) in "if symbolAvailable(\"\(name)\") { \(self.bar(40, 20)) } else { \(self.bar(12, 6)) }" }
        XCTAssertEqual(try star(choice("star")), try star(bar(40, 20)))
        XCTAssertEqual(try star(choice("no.such.symbol")), try star(bar(12, 6)))
        XCTAssertEqual(try star(choice("Star/..")), try star(bar(12, 6)))
    }

    func testASymbolWithoutAFrameTakesItsOwnRoom() throws {
        XCTAssertEqual(try star("HStack { Image(\"star\").symbol(size: 12) \(bar(4, 4)) }"), try star("HStack { \(bar(12, 6)) \(bar(4, 4)) }"))
    }

    func testASystemSymbolIsDrawnInItsColorAtItsSize() throws {
        let frame = ".frame(width: 40, height: 40)", blank = try star("Rect().frame(width: 40, height: 40)")
        let small = try star("Image(\"lock.fill\").symbol(size: 12)\(frame)")
        XCTAssertNotEqual(small, blank)
        XCTAssertNotEqual(small, try star("Image(\"lock.fill\").symbol(size: 24)\(frame)"))
        XCTAssertNotEqual(small, try star("Image(\"lock.fill\").symbol(size: 12, weight: .black)\(frame)"))
        XCTAssertNotEqual(small, try star("Image(\"lock.fill\").symbol(size: 12).contentMode(\"fit\")\(frame)"))
        XCTAssertNotEqual(small, try star("Image(\"lock.fill\").symbol(size: 12).color(\"#FF0000\")\(frame)"))
        XCTAssertEqual(small, try star("Image(\"lock.fill\").symbol(size: 12, fallback: \"icon.star\")\(frame)"))
        let choice = { (name: String) in "if symbolAvailable(\"\(name)\") { \(self.bar(40, 20)) } else { \(self.bar(12, 6)) }" }
        XCTAssertEqual(try star(choice("lock.fill")), try star(bar(40, 20)))
    }

    func testAnIconOfTheSameNameIsDrawnInsteadOfTheSymbol() throws {
        XCTAssertEqual(try star("Image(\"lock.fill\").symbol(size: 12)", icon: "lock.fill"), try star(bar(12, 6)))
        XCTAssertNotEqual(try star("Image(\"lock.fill\").symbol(size: 12)", icon: "lock.fill"), try star("Image(\"lock.fill\").symbol(size: 12)"))
    }

    #if !os(macOS)
    func testANameWithoutAPictureStaysEmptyAndNotAvailable() throws {
        let blank = try star("Rect().frame(width: 40, height: 40)")
        for name in ["photo.artframe", "squareshape.split.3x3"] {
            XCTAssertEqual(try star("Image(\"\(name)\").symbol(size: 24).frame(width: 40, height: 40)"), blank, name)
            XCTAssertEqual(try star("if symbolAvailable(\"\(name)\") { \(bar(40, 20)) } else { \(bar(12, 6)) }"), try star(bar(12, 6)), name)
        }
    }
    #endif

    private func room(_ view: String, rightToLeft: Bool = false, column: Bool = false) throws -> Data {
        let stack = column ? "VStack(spacing: 0)" : "HStack(spacing: 0)"
        return try star("\(stack) { \(view) \(bar(4, 4)) }.frame(width: 60, height: 60)", rightToLeft: rightToLeft)
    }

    #if !os(macOS)
    func testASymbolTakesTheBoxOfTheMacWhatEverItsDrawingIs() throws {
        for (name, size, width, height) in [("lock.fill", 15, 14, 17), ("chevron.right", 19, 14, 20), ("star.fill", 24, 31, 29), ("laptopcomputer", 12, 20, 12), ("sidebar.left", 15, 22, 16)] {
            let symbol = "Image(\"\(name)\").symbol(size: \(size)).opacity(0)"
            XCTAssertEqual(try room(symbol), try room("Rect().frame(width: \(width), height: \(height)).opacity(0)"), name)
            XCTAssertEqual(try room(symbol, column: true), try room("Rect().frame(width: \(width), height: \(height)).opacity(0)", column: true), name)
        }
        XCTAssertNotEqual(try room("Image(\"lock.fill\").symbol(size: 15).opacity(0)", column: true), try room("Rect().frame(width: 14, height: 14).opacity(0)", column: true))
    }
    #endif

    func testTheBoxOfASymbolFollowsItsWeight() throws {
        XCTAssertEqual(try room("Image(\"minus\").symbol(size: 24).opacity(0)", column: true), try room("Rect().frame(width: 26, height: 6).opacity(0)", column: true))
        XCTAssertEqual(try room("Image(\"minus\").symbol(size: 24, weight: .bold).opacity(0)", column: true), try room("Rect().frame(width: 27, height: 8).opacity(0)", column: true))
    }

    func testTheBoxStaysTheSameInALayoutFromRightToLeft() throws {
        for rightToLeft in [false, true] {
            XCTAssertEqual(try room("Image(\"chevron.right\").symbol(size: 19).opacity(0)", rightToLeft: rightToLeft), try room("Rect().frame(width: 14, height: 20).opacity(0)", rightToLeft: rightToLeft))
        }
        let drawn = "Image(\"chevron.right\").symbol(size: 19)"
        XCTAssertNotEqual(try room(drawn), try room(drawn, rightToLeft: true))
        XCTAssertNotEqual(try room("\(drawn).flipsForRightToLeft()", rightToLeft: true), try room(drawn, rightToLeft: true))
    }

    func testTheComposedSymbolsAreDrawn() throws {
        let frame = ".frame(width: 40, height: 40)", blank = try star("Rect().frame(width: 40, height: 40)")
        for name in ["lock.shield.fill", "lock.shield", "xmark.octagon.fill", "xmark.diamond", "checkmark.diamond", "square.dashed", "rectangle.bottomthird.inset.filled"] {
            XCTAssertNotEqual(try star("Image(\"\(name)\").symbol(size: 24)\(frame)"), blank, name)
            XCTAssertEqual(try star("if symbolAvailable(\"\(name)\") { \(bar(40, 20)) } else { \(bar(12, 6)) }"), try star(bar(40, 20)), name)
        }
        XCTAssertNotEqual(try star("Image(\"lock.shield.fill\").symbol(size: 24)\(frame)"), try star("Image(\"lock.shield.fill\").symbol(size: 24, weight: .bold)\(frame)"))
    }
}
