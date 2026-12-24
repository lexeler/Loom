#if DEBUG && os(macOS)
import AppKit
import LoomCore
import XCTest
@testable import LoomUI

final class GPUIMirrorParticlesTests: XCTestCase {
    private func speckle() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        return try XCTUnwrap(context.makeImage())
    }

    private func assertMoved(_ rects: [CGRect], _ first: [CGRect], by dy: CGFloat, line: UInt = #line) {
        XCTAssertEqual(rects.count, first.count, line: line)
        for (rect, old) in zip(rects, first) {
            XCTAssertEqual(rect.minX, old.minX, accuracy: 0.001, line: line)
            XCTAssertEqual(rect.minY, old.minY + dy, accuracy: 0.001, line: line)
            XCTAssertEqual(rect.size, old.size, line: line)
        }
    }

    func testEmitterParticlesAreDrawnInTheSceneAndMoveWithTheirRow() throws {
        let root = CALayer()
        root.isGeometryFlipped = true
        root.frame = CGRect(x: 0, y: 0, width: 200, height: 200)
        let content = CALayer()
        content.delegate = LoomActionlessDelegate.shared
        content.frame = root.bounds
        root.addSublayer(content)
        let row = CALayer()
        row.delegate = LoomActionlessDelegate.shared
        row.frame = CGRect(x: 0, y: 20, width: 200, height: 60)
        content.addSublayer(row)
        let emitter = LoomEmitterLayer()
        emitter.frame = CGRect(x: 10, y: 10, width: 80, height: 40)
        emitter.emitterPosition = CGPoint(x: 40, y: 20)
        emitter.emitterSize = CGSize(width: 80, height: 40)
        emitter.emitterShape = .rectangle
        let cell = CAEmitterCell()
        cell.contents = try speckle()
        cell.birthRate = 20
        cell.lifetime = 1.5
        cell.velocity = 10
        cell.emissionRange = .pi * 2
        cell.color = CGColor(srgbRed: 1, green: 0.75, blue: 0.15, alpha: 1)
        emitter.emitterCells = [cell]
        row.addSublayer(emitter)
        let mirror = GPUIMirror()
        let sink = GPUIRecordingSink()
        func record(_ time: Double) -> [CGRect] {
            CATransaction.flush()
            return mirror.frame(root: root, size: root.bounds.size, scale: 2, time: time, sink: sink).natives
        }

        XCTAssertEqual(record(1), [])
        XCTAssertEqual(record(2), [])
        let first = sink.images.map(\.rect)
        XCTAssertGreaterThan(first.count, 10)
        XCTAssertLessThanOrEqual(first.count, 31)
        let area = CGRect(x: 10, y: 30, width: 80, height: 40).insetBy(dx: -20, dy: -20)
        XCTAssertTrue(first.allSatisfy { area.contains($0) })

        content.bounds.origin.y = 15
        XCTAssertEqual(record(2), [])
        assertMoved(sink.images.map(\.rect), first, by: -15)

        row.position.y += 7
        XCTAssertEqual(record(2), [])
        assertMoved(sink.images.map(\.rect), first, by: -8)

        cell.birthRate = 0
        emitter.emitterCells = [cell]
        XCTAssertEqual(record(2.5), [])
        XCTAssertFalse(sink.images.isEmpty)
        XCTAssertEqual(record(5), [])
        XCTAssertTrue(sink.images.isEmpty)
    }

    private func flipped(_ emitter: CAEmitterLayer) -> CALayer {
        let root = CALayer()
        root.isGeometryFlipped = true
        root.frame = CGRect(x: 0, y: 0, width: 200, height: 200)
        emitter.frame = root.bounds
        emitter.emitterPosition = CGPoint(x: 100, y: 100)
        root.addSublayer(emitter)
        return root
    }

    func testTheMirrorRestsOnceAStoppedEmitterIsEmptyAndWakesWhenItStartsAgain() throws {
        let emitter = LoomEmitterLayer()
        let cell = CAEmitterCell()
        cell.contents = try speckle()
        cell.birthRate = 20
        cell.lifetime = 1
        emitter.emitterCells = [cell]
        let root = flipped(emitter)
        let mirror = GPUIMirror()
        var time = 0.0
        func frame() -> GPUIMirrorFrame {
            time += 0.1
            return mirror.frame(root: root, size: root.bounds.size, scale: 2, time: time)
        }
        func rests() -> Bool {
            let rested = (0 ..< 200).contains { _ in !frame().animates }
            return rested && frame().isUnchanged
        }
        func assertRestsAndWakes(line: UInt = #line, stop: () -> Void, start: () -> Void) {
            XCTAssertTrue((0 ..< 30).allSatisfy { _ in frame().animates }, line: line)
            stop()
            XCTAssertTrue(frame().animates, line: line)
            XCTAssertTrue(rests(), line: line)
            start()
            XCTAssertTrue(frame().animates, line: line)
            XCTAssertTrue((0 ..< 5).contains { _ in !frame().isUnchanged }, line: line)
        }
        assertRestsAndWakes(stop: { emitter.birthRate = 0 }, start: { emitter.birthRate = 1 })
        assertRestsAndWakes(stop: { emitter.lifetime = 0 }, start: { emitter.lifetime = 1 })
        assertRestsAndWakes(stop: {
            cell.birthRate = 0
            emitter.emitterCells = [cell]
        }, start: {
            cell.birthRate = 20
            emitter.emitterCells = [cell]
        })
        assertRestsAndWakes(stop: { cell.birthRate = 0 }, start: { cell.birthRate = 20 })
        assertRestsAndWakes(stop: { cell.lifetime = 0 }, start: { cell.lifetime = 1 })
        assertRestsAndWakes(stop: { cell.isEnabled = false }, start: { cell.isEnabled = true })
    }

    func testAnEmitterThatStartsWhileHiddenIsDrawnOnceItShows() throws {
        let emitter = LoomEmitterLayer()
        let cell = CAEmitterCell()
        cell.contents = try speckle()
        cell.birthRate = 20
        cell.lifetime = 1
        emitter.emitterCells = [cell]
        let root = flipped(emitter)
        let mirror = GPUIMirror()
        var time = 0.0
        func frame() -> GPUIMirrorFrame {
            time += 0.1
            return mirror.frame(root: root, size: root.bounds.size, scale: 2, time: time)
        }
        XCTAssertTrue(frame().animates)
        cell.birthRate = 0
        XCTAssertTrue((0 ..< 200).contains { _ in !frame().animates })
        emitter.isHidden = true
        _ = frame()
        cell.birthRate = 20
        _ = frame()
        XCTAssertFalse(frame().animates)
        XCTAssertEqual(mirror.statistics.visited, 0)
        emitter.isHidden = false
        XCTAssertTrue(frame().animates)
        XCTAssertTrue((0 ..< 5).contains { _ in !frame().isUnchanged })
    }

    func testEveryBurstIsDrawnWhileTheBirthRateStaysAtZero() throws {
        let emitter = LoomEmitterLayer()
        let cell = CAEmitterCell()
        cell.contents = try speckle()
        cell.birthRate = 200
        cell.lifetime = 0.2
        emitter.birthRate = 0
        emitter.emitterCells = [cell]
        let root = flipped(emitter)
        let window = NSWindow(contentRect: root.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = NSView(frame: root.bounds)
        view.wantsLayer = true
        window.contentView = view
        try XCTUnwrap(view.layer).addSublayer(root)
        defer { window.close() }
        let mirror = GPUIMirror()
        func frame() -> GPUIMirrorFrame { mirror.frame(root: root, size: root.bounds.size, scale: 2, time: CACurrentMediaTime()) }
        func reaches(_ condition: (GPUIMirrorFrame) -> Bool) -> Bool {
            let deadline = Date(timeIntervalSinceNow: 10)
            while Date() < deadline {
                CATransaction.flush()
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.005))
                if condition(frame()) { return true }
            }
            return false
        }
        for _ in 0 ..< 2 {
            XCTAssertTrue(reaches { !$0.animates && $0.isUnchanged })
            let burst = CABasicAnimation(keyPath: "birthRate")
            burst.fromValue = 1
            burst.toValue = 1
            burst.duration = 60
            emitter.add(burst, forKey: "burst")
            XCTAssertTrue(frame().animates)
            XCTAssertTrue(reaches { !$0.isUnchanged })
            XCTAssertEqual(emitter.birthRate, 0)
            emitter.removeAnimation(forKey: "burst")
        }
        XCTAssertTrue(reaches { !$0.animates && $0.isUnchanged })
    }

    func testColorsOverLifeReachTheParticles() throws {
        let emitter = LoomEmitterLayer()
        let cell = CAEmitterCell()
        cell.birthRate = 10
        cell.lifetime = 1
        let frames = [
            LoomParticleColorKeyframe(time: 0, red: 1, green: 0, blue: 0, alpha: 0),
            LoomParticleColorKeyframe(time: 1, red: 1, green: 1, blue: 0, alpha: 1),
        ]
        LoomParticleColors.start(frames, on: [cell])
        emitter.emitterCells = [cell]
        XCTAssertTrue(LoomParticleColors.apply(frames, to: emitter))
        let source = GPUIParticleSource(emitter)
        XCTAssertEqual(source.cells.first?.curves.count, 4)
        let particles = source.particles(from: 0, until: nil, at: 3.05)
        XCTAssertEqual(particles.count, 10)
        for (index, particle) in particles.enumerated() {
            let age = 0.95 - Double(index) / 10
            XCTAssertEqual(Double(particle.opacity), age, accuracy: 0.001)
            XCTAssertEqual(Double(particle.tint >> 16 & 0xFF), age * 255, accuracy: 0.6)
            XCTAssertEqual(particle.tint & 0xFF00_FFFF, 0xFF00_00FF)
        }
    }

    func testParticleRunsAreDeterministic() {
        let emitter = CAEmitterLayer()
        let cell = CAEmitterCell()
        cell.birthRate = 10
        cell.lifetime = 1
        cell.velocity = 30
        emitter.emitterCells = [cell]
        let source = GPUIParticleSource(emitter)
        let a = source.particles(from: 0, until: nil, at: 3)
        XCTAssertEqual(a, source.particles(from: 0, until: nil, at: 3))
        XCTAssertEqual(a.count, 10)
        XCTAssertTrue(source.particles(from: 0, until: 1, at: 3).isEmpty)
    }
}
#endif
