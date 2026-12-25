#if os(Linux)
@testable import LinuxPortal
import XCTest

final class LinuxDeviceModelTests: XCTestCase {
    private func name(_ fields: [String: String]) -> String { LinuxDeviceModel.name { fields[$0] } }

    func testTheNameOfTheMachineIsNeverEmpty() {
        XCTAssertEqual(name(["product_name": "ThinkPad  X1 Carbon\n"]), "ThinkPad X1 Carbon")
        XCTAssertEqual(name(["product_name": "To Be Filled By O.E.M.\n", "product_family": "System Product Name", "board_name": "B550M"]), "B550M")
        XCTAssertEqual(name(["product_name": "Default string", "chassis_type": "10\n"]), "Laptop")
        XCTAssertEqual(name(["chassis_type": "3"]), "Desktop")
        XCTAssertEqual(name([:]), "Linux")
        XCTAssertFalse(LinuxDeviceModel.current.isEmpty)
    }
}
#endif
