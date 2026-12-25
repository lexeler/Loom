@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import XCTest

final class RadialProgressShotTests: XCTestCase {
    private func shot(_ body: String) throws -> Data {
        let screen = try Screen(document: LoomCompiler.compile(body), title: "", size: CGSize(width: 60, height: 60), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["radial.loom", "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    func testTheBackgroundIsADiscWithoutARing() throws {
        XCTAssertEqual(try shot("RadialProgress(\"none\", progress: 0.4).background(.red)"), try shot("Circle().fill(.red).frame(width: 40, height: 40)"))
    }

    func testEveryStateDrawsItsOwnGlyph() throws {
        let states = ["none", "remote", "fetching", "impossible", "play", "success"]
        let shots = try states.map { try shot("RadialProgress(\"\($0)\", progress: 0.4, twist: false).background(.red).color(.black)") }
        XCTAssertEqual(Set(shots).count, states.count)
    }

    func testOnlyALoadingStateShowsTheProgress() throws {
        func drawn(_ state: String, _ progress: Double) throws -> Data {
            try shot("RadialProgress(\"\(state)\", progress: \(progress), twist: false).color(.black)")
        }
        XCTAssertEqual(try drawn("remote", 0.2), try drawn("remote", 0.7))
        XCTAssertNotEqual(try drawn("impossible", 0.2), try drawn("impossible", 0.7))
    }

    private func onStripes(_ progress: String) -> String {
        "ZStack { HStack(spacing: 0) { Rect().fill(.red).frame(width: 30, height: 60); Rect().fill(.blue).frame(width: 30, height: 60) }; \(progress) }.frame(width: 60, height: 60)"
    }

    func testACutoutShowsWhatLiesBehindTheDiscWhateverItsColorIs() throws {
        for state in ["play", "remote", "success"] {
            func drawn(_ arguments: String, _ color: String, _ background: String = "white") throws -> Data {
                try shot(onStripes("RadialProgress(\"\(state)\", progress: 0.4, twist: false\(arguments)).background(.\(background)).color(.\(color))"))
            }
            let cut = try drawn(", cutout: true", "white")
            XCTAssertEqual(cut, try drawn(", cutout: true", "black"), "the color of the glyph has no say, \(state)")
            XCTAssertNotEqual(cut, try drawn("", "white"), "a glyph in the color of the disc is seen, \(state)")
            XCTAssertNotEqual(cut, try drawn("", "red"), "both stripes are seen, \(state)")
            XCTAssertEqual(try drawn(", cutout: true", "white", "clear"), try shot(onStripes("Rect().fill(.clear).frame(width: 40, height: 40)")), "nothing is cut out of nothing, \(state)")
        }
    }

    func testNothingOfACutoutIsPaintedInTheColorOfTheGlyph() throws {
        func onWhite(_ progress: String) throws -> Data {
            try shot("ZStack { Rect().fill(.white).frame(width: 60, height: 60); \(progress) }.frame(width: 60, height: 60)")
        }
        let empty = try onWhite("Rect().fill(.clear).frame(width: 40, height: 40)")
        for state in ["play", "fetching", "impossible", "remote", "success"] {
            let progress = "RadialProgress(\"\(state)\", progress: 0.4, twist: false"
            XCTAssertNotEqual(try onWhite(progress + ").background(.white).color(.red)"), empty, state)
            XCTAssertEqual(try onWhite(progress + ", cutout: true).background(.white).color(.red)"), empty, state)
        }
    }

    func testABadgeIsClearedFromTheDiscAndTheRing() throws {
        func drawn(_ arguments: String) throws -> Data {
            try shot(onStripes("RadialProgress(\"none\", progress: 0.4\(arguments)).background(.white).color(.white)"))
        }
        XCTAssertNotEqual(try drawn(", badge: [24, 19, 22, 22]"), try drawn(""))
        XCTAssertEqual(try drawn(", badge: [24, 19, 22, 22]"), try drawn(", cutout: true, badge: [24, 19, 22, 22]"))
        let empty = try shot(onStripes("Rect().fill(.clear).frame(width: 40, height: 40)"))
        for state in ["none", "fetching"] {
            for cutout in [false, true] {
                XCTAssertEqual(try shot(onStripes("RadialProgress(\"\(state)\", progress: 0.4, cutout: \(cutout), badge: [-20, -20, 80, 80]).background(.white).color(.black)")), empty)
            }
        }
    }

    func testACutoutFadesAsAWhole() throws {
        func drawn(_ color: String) throws -> Data {
            try shot(onStripes("RadialProgress(\"play\", cutout: true, badge: [24, 19, 22, 22]).background(.white).color(.\(color)).opacity(0.5)"))
        }
        XCTAssertEqual(try drawn("white"), try drawn("black"))
        XCTAssertNotEqual(try drawn("white"), try shot(onStripes("RadialProgress(\"play\", cutout: true, badge: [24, 19, 22, 22]).background(.white)")))
    }
}
