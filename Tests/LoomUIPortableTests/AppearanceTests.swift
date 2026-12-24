import LoomNavigation
@testable import LoomUI
import XCTest

final class AppearanceTests: XCTestCase {
    func testWorkForAfterAChangeWaitsForItAndMayAddMore() {
        var order: [String] = []
        LoomAppearance.afterChange { order.append("idle") }
        LoomAppearance.change {
            XCTAssertTrue(LoomAppearance.isChanging)
            LoomAppearance.afterChange {
                order.append("first")
                LoomAppearance.afterChange { order.append("added") }
            }
            LoomAppearance.change { order.append("nested") }
            order.append("changes")
        }
        XCTAssertFalse(LoomAppearance.isChanging)
        XCTAssertEqual(order, ["idle", "nested", "changes", "first", "added"])
    }

    func testTheDirectionIsAnnouncedOnlyWhenItChanges() {
        let before = LoomInterfaceDirection.isRightToLeft
        defer { LoomInterfaceDirection.isRightToLeft = before }
        var announced = 0
        let observer = NotificationCenter.default.addObserver(forName: LoomInterfaceDirection.didChange, object: nil, queue: nil) { _ in announced += 1 }
        defer { NotificationCenter.default.removeObserver(observer) }
        LoomInterfaceDirection.isRightToLeft = before
        LoomInterfaceDirection.isRightToLeft = !before
        LoomInterfaceDirection.isRightToLeft = !before
        XCTAssertEqual(announced, 1)
    }
}
