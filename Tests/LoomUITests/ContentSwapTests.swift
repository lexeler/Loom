import LoomCore
import QuartzCore
import XCTest
@testable import LoomUI

final class ContentSwapTests: XCTestCase {
    private let size = CGSize(width: 100, height: 80), place = CGRect(x: 35, y: 30, width: 30, height: 20)
    private let blue = CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1), red = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 0.5)

    private func stage() throws -> SurfacePixelProbe {
        let probe = try SurfacePixelProbe(size: size, scale: 1)
        probe.root.backgroundColor = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        probe.root.isGeometryFlipped = true
        return probe
    }

    private func still(_ sides: [(ink: CGColor, pose: LoomSwapMove.Pose?)]) throws -> [UInt8] {
        let probe = try stage()
        for side in sides {
            let layer = CALayer()
            layer.frame = place.offsetBy(dx: side.pose?.x ?? 0, dy: side.pose?.y ?? 0)
            layer.backgroundColor = side.ink
            layer.opacity = Float(side.pose?.opacity ?? 1)
            probe.root.addSublayer(layer)
        }
        return try probe.pixels()
    }

    private func mixed(_ old: [UInt8], _ new: [UInt8], _ progress: Double) -> [UInt8] {
        zip(old, new).map { (old: UInt8, new: UInt8) -> UInt8 in
            let value: Double = Double(old) * (1 - progress) + Double(new) * progress
            return UInt8(value.rounded())
        }
    }

    private func moments(of transition: LoomContentTransition, at shares: [Double]) throws -> [[UInt8]] {
        let probe = try stage(), layer = CALayer()
        (probe.root.speed, probe.root.timeOffset) = (0, 1)
        layer.frame = place
        layer.backgroundColor = blue
        probe.root.addSublayer(layer)
        _ = try probe.pixels()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.backgroundColor = red
        layer.add(CATransition(transition), forKey: kCATransition)
        CATransaction.commit()
        return try shares.map { share in
            probe.root.timeOffset = 1 + share * transition.duration
            return try probe.pixels()
        }
    }

    private func furthest(_ one: [UInt8], _ other: [UInt8]) -> Int { zip(one, other).lazy.map { abs(Int($0) - Int($1)) }.max() ?? 0 }

    func testCoreAnimationShowsTheSharedPoses() throws {
        let shares = [0.1, 0.3, 0.45, 0.8]
        let old = try still([(blue, nil)]), new = try still([(red, nil)])
        XCTAssertGreaterThan(furthest(old, new), 100)
        let texts = ["fade", "push", "pushUp"].compactMap { LoomContentTransition.text($0, from: "1", to: "2", reducesMotion: false) }
        let pages = ["fadeWithDefaultTiming", "pushFromLeft", "pushFromRight", "moveInFromTop"].map { LoomContentTransition.container($0, animation: 0, rightToLeft: false) }
        for transition in texts + pages {
            for (share, shown) in zip(shares, try moments(of: transition, at: shares)) {
                let progress = transition.progress(at: share * transition.duration), poses = transition.move.poses(at: progress, across: place.size)
                let expected: [UInt8]
                switch transition.move {
                case .fade: expected = mixed(old, new, progress)
                case .push: expected = try still([(red, poses.new), (blue, poses.old)])
                case .moveIn: expected = try still([(blue, poses.old), (red, poses.new)])
                }
                XCTAssertLessThanOrEqual(furthest(shown, expected), 2, "\(transition.move) \(share)")
            }
        }
    }
}
