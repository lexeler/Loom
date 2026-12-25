@testable import LoomDesktop
@testable import LoomRenderer
import LoomCore
import XCTest

final class PopoverAnchorTrackingTests: DocumentsCase {
    func testTrackingAndDismissalInDay() throws { try checkTracking(dark: false) }

    func testTrackingAndDismissalInNight() throws { try checkTracking(dark: true) }

    private func checkTracking(dark: Bool) throws {
        size = CGSize(width: 320, height: 240)
        try write("page", """
        import scroll
        on shift(points) { scroll.toOffset("strip", points, false) }
        ZStack(alignment: .topLeading) {
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    Rect().fill(.accent).frame(width: 40, height: 40)
                        .onTap { emit("open", "popover") }.id("anchor")
                    Rect().frame(width: 200, height: 40)
                }
            }.frame(width: 100, height: 100).margin(leading: 96, top: 80).id("strip")
        }.fillWidth().fillHeight()
        """)
        try #"{"theme":"\#(dark ? "dark" : "light")"}"#.write(to: folder.appendingPathComponent("page.mock.json"), atomically: true, encoding: .utf8)
        try write("popover", """
        meta presentation = "popover"
        meta width = 60
        meta height = 50
        meta autoclose = false
        Rect().fillWidth().fillHeight()
        """)
        try start()
        let page = try XCTUnwrap(page)
        func shift(to points: Double) {
            XCTAssertTrue(page.send("shift", [.double(points)]))
            draw(after: 1.0 / 60)
            draw(after: 1.0 / 60)
        }

        let point = try page.tapPoint("anchor")
        XCTAssertEqual(point, CGPoint(x: 116, y: 100))
        click(point)
        let initialFrame = try XCTUnwrap(Desktop.card).box
        weak var popover = Desktop.card?.screen
        XCTAssertEqual(Desktop.layers.count, 2)
        XCTAssertEqual(popover?.type.palette.isDark, dark)
        XCTAssertEqual(initialFrame.size, CGSize(width: 60, height: 50))
        XCTAssertEqual(initialFrame.midX, point.x)
        XCTAssertEqual(initialFrame.minY, point.y + 24)

        shift(to: 20)
        XCTAssertEqual(try page.tapPoint("anchor").x, point.x - 10)
        XCTAssertTrue(Desktop.card?.screen === popover)
        XCTAssertEqual(Desktop.card?.box, initialFrame.offsetBy(dx: -10, dy: 0))

        var menuDismissals: [Value?] = []
        XCTAssertTrue(try XCTUnwrap(popover).showMenu([.record(["title": .string("Action")])]) { menuDismissals.append($0) })
        XCTAssertTrue(menuDismissals.isEmpty)

        shift(to: 52)
        XCTAssertTrue(page.hasElement("anchor"))
        XCTAssertThrowsError(try page.tapPoint("anchor"))
        XCTAssertNil(Desktop.card)
        rest()
        XCTAssertNil(popover)
        XCTAssertTrue(self.page === page)
        XCTAssertEqual(menuDismissals, [nil])

        shift(to: 0)
        XCTAssertEqual(try page.tapPoint("anchor"), point)
        XCTAssertNil(Desktop.card)
        XCTAssertEqual(Desktop.layers.count, 1)
        XCTAssertEqual(menuDismissals, [nil])
    }
}
