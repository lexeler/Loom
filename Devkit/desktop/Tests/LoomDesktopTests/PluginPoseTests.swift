#if os(Linux) || os(Windows)
@testable import LoomDesktop
import LoomCompiler
import LoomCore
import LoomGeometry
import LoomUI
import XCTest

final class PluginPoseTests: XCTestCase {
    private let size = CGSize(width: 140, height: 120)
    private var events: [String] = []

    private func page(_ b: String = ".margin(leading: 50, top: 0)", _ shape: String = "frame(width: 40, height: 40)", rightToLeft: Bool = false) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile("""
        ZStack(alignment: .topLeading) {
            Rect().fill("#ff0000").frame(width: 40, height: 40).margin(leading: 0, top: 0).id("a")
            Rect().fill("#00ff00").\(shape)\(b).id("b").accessibilityLabel("B").onTap { emit("b") }
            Rect().fill("#0000ff").frame(width: 40, height: 40).margin(leading: 100, top: 0).id("c")
        }.fillWidth().fillHeight()
        """), title: "", size: size, state: [:], rightToLeft: rightToLeft)
        screen.emitted = { name, _ in
            self.events.append(name)
            return true
        }
        return screen
    }

    private func move(_ id: String = "b", x: CGFloat = 0, y: CGFloat = 60, owns: Bool = false, hit: Bool = true) -> (Element) -> LoomPluginPose? {
        let t = CGAffineTransform(translationX: x, y: y)
        return { $0.style.id == id ? LoomPluginPose(transform: t, ownsTransform: owns, hit: hit ? t : nil, ownsHit: owns) : nil }
    }

    private func shot(_ screen: Screen, scale: Int = 1, theme: String = "Day", _ steps: [String] = []) throws -> TestPNG.Picture {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["page.loom", "--scale", "\(scale)", "--theme", theme] + steps + ["--shot", file.path])))
        return try XCTUnwrap(TestPNG.decode(Data(contentsOf: file)))
    }

    private func isGreen(_ picture: TestPNG.Picture, _ x: Int, _ y: Int, scale: Int = 1) -> Bool {
        let c = picture.rgb(x * scale, y * scale)
        return c.g > 200 && c.r < 60 && c.b < 60
    }

    func testAViewMovedByAPluginIsDrawnAndClickedWhereItWent() throws {
        for scale in [1, 2] {
            for theme in ["Day", "Night"] {
                let screen = try page()
                screen.pluginPoses = move()
                let picture = try shot(screen, scale: scale, theme: theme, ["--click", "70,80", "--click", "70,20"])
                XCTAssertEqual(picture.width, 140 * scale)
                XCTAssertTrue(isGreen(picture, 70, 80, scale: scale), "\(scale) \(theme)")
                XCTAssertFalse(isGreen(picture, 70, 20, scale: scale), "\(scale) \(theme)")
                XCTAssertEqual(picture.rgb(20 * scale, 20 * scale).r, 255)
                XCTAssertEqual(picture.rgb(120 * scale, 20 * scale).b, 255)
                XCTAssertEqual(events, ["b"], "\(scale) \(theme)")
                events = []
            }
        }
    }

    func testAMoveOnlyForTheEyesLeavesTheClickWhereTheViewWas() throws {
        let screen = try page()
        let t = CGAffineTransform(translationX: 0, y: 60)
        screen.pluginPoses = { $0.style.id == "b" ? LoomPluginPose(transform: t, hit: CGAffineTransform.identity) : nil }
        let picture = try shot(screen, ["--click", "70,20", "--click", "70,80"])
        XCTAssertTrue(isGreen(picture, 70, 80))
        XCTAssertEqual(events, ["b"])
    }

    func testAPluginThatOwnsThePoseReplacesTheTurnOfTheView() throws {
        let turned = try page(".rotation(90).margin(leading: 50, top: 0)", "frame(width: 40, height: 20)")
        turned.pluginPoses = move(owns: false)
        let kept = try shot(turned)
        XCTAssertTrue(isGreen(kept, 70, 85))
        XCTAssertFalse(isGreen(kept, 55, 70))
        let owned = try page(".rotation(90).margin(leading: 50, top: 0)", "frame(width: 40, height: 20)")
        owned.pluginPoses = move(owns: true)
        let replaced = try shot(owned)
        XCTAssertTrue(isGreen(replaced, 55, 70))
        XCTAssertFalse(isGreen(replaced, 70, 85))
    }

    func testAViewTurnedInPerspectiveKeepsItsTurnWhenAPluginMovesIt() throws {
        let turn = ".rotation3D(50, axis: \"y\", perspective: 80).margin(leading: 50, top: 10)"
        func rows(_ picture: TestPNG.Picture, _ x: Int) -> [Int] { (0..<120).filter { isGreen(picture, x, $0) } }
        let still = try shot(page(turn)), moved = try page(turn)
        moved.pluginPoses = move(y: 50)
        let picture = try shot(moved, ["--click", "70,80"])
        let columns = (50..<90).filter { !rows(still, $0).isEmpty }
        XCTAssertGreaterThan(abs(rows(still, columns[1]).count - rows(still, columns[columns.count - 2]).count), 4)
        for x in 45..<95 { XCTAssertEqual(rows(picture, x), rows(still, x).map { $0 + 50 }, "\(x)") }
        XCTAssertEqual(events, ["b"])
        let owned = try page(turn)
        owned.pluginPoses = move(y: 50, owns: true)
        let flat = try shot(owned)
        XCTAssertEqual([51, 88].map { rows(flat, $0).count }, [40, 40])
    }

    func testAMirroredPageKeepsThePluginsMoveInScreenDirections() throws {
        for rightToLeft in [false, true] {
            let screen = try page(".margin(leading: 20, top: 0)", rightToLeft: rightToLeft)
            screen.pluginPoses = move(x: -30)
            let picture = try shot(screen, ["--click", rightToLeft ? "70,80" : "10,80"])
            XCTAssertEqual([isGreen(picture, 70, 80), isGreen(picture, 10, 80)], rightToLeft ? [true, false] : [false, true], "\(rightToLeft)")
            XCTAssertEqual(events, ["b"], "\(rightToLeft)")
            events = []
        }
    }

    func testAMoveThatIsHugeCoversThePageAndOneThatIsNotANumberChangesNothing() throws {
        let huge = try page()
        let t = CGAffineTransform(scaleX: 400, y: 400)
        huge.pluginPoses = { $0.style.id == "b" ? LoomPluginPose(transform: t) : nil }
        XCTAssertTrue(isGreen(try shot(huge), 5, 100))
        let broken = try page()
        broken.pluginPoses = { $0.style.id == "b" ? LoomPluginPose(transform: CGAffineTransform(translationX: .nan, y: .infinity), hit: CGAffineTransform(translationX: 0, y: .nan)) : nil }
        let picture = try shot(broken, ["--click", "70,20"])
        XCTAssertTrue(isGreen(picture, 70, 20))
        XCTAssertEqual(events, ["b"])
    }

    func testAPageWithNothingToMoveIsDrawnAsBefore() throws {
        let plain = try shot(page())
        let nothing = try page()
        nothing.pluginPoses = move("missing")
        let same = try shot(nothing)
        XCTAssertEqual(plain.rgba, same.rgba)
        let empty = try Screen(document: LoomCompiler.compile("VStack { }"), title: "", size: size, state: [:])
        empty.pluginPoses = move()
        XCTAssertEqual(try shot(empty).width, 140)
    }

    func testAMoveChosenAfterTheFirstFrameAndChangingEveryFrameIsFollowed() throws {
        let screen = try page()
        screen.frame(size, scale: 1, time: 0)
        var shift: CGFloat = 0
        screen.pluginPoses = { $0.style.id == "b" ? LoomPluginPose(transform: CGAffineTransform(translationX: 0, y: shift)) : nil }
        func greenRows() -> [Int] {
            screen.frame(size, scale: 1, time: 0.1)
            guard let image = screen.snapshot(scale: 1) else { return [] }
            return (0..<Int(size.height)).filter { image.pixels[$0 * image.bytesPerRow + 70 * 4 + 1] > 200 && image.pixels[$0 * image.bytesPerRow + 70 * 4 + 2] < 60 }
        }
        XCTAssertEqual(greenRows().first, 0)
        shift = 30
        XCTAssertEqual(greenRows().first, 30)
        shift = 55
        XCTAssertEqual(greenRows().first, 55)
        screen.pluginPoses = nil
        XCTAssertEqual(greenRows().first, 0)
    }

    func testAScreenReaderFindsAMovedViewWhereItIsDrawn() throws {
        for scale in [1.0, 2.0] {
            let screen = try page()
            screen.frame(size, scale: scale, time: 0)
            let before = try XCTUnwrap(screen.accessNodes().first { $0.label == "B" }).frame
            screen.pluginPoses = move()
            screen.frame(size, scale: scale, time: 0)
            let after = try XCTUnwrap(screen.accessNodes().first { $0.label == "B" }).frame
            XCTAssertEqual(after.minY - before.minY, 60, accuracy: 0.5)
            XCTAssertEqual(after.minX, before.minX, accuracy: 0.5)
            XCTAssertEqual(after.size, before.size)
        }
    }
}
#endif
