import Foundation
import LoomBenchSupport
import LoomUI

enum LoomProcessLoad {
    static func footprintKB() -> Double { LoomBenchCounters.footprintKB() }
    static func cpuMilliseconds() -> Double { Double(clock()) * 1000 / Double(CLOCKS_PER_SEC) }
    static func commitFrame() { LoomLayerTransaction.flush() }
}
