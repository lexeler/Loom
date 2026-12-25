#if DEBUG || os(Linux) || os(Windows)
import Foundation
import LoomGeometry
@testable import LoomUI
import XCTest

final class GPUIParticleSourceTests: XCTestCase {
    private func source(_ shape: GPUIParticleSource.Shape, outline: Bool = false) throws -> GPUIParticleSource {
        var cell = GPUIParticleCell()
        cell.birthRate = 2
        cell.lifetime = 1
        cell.lifetimeRange = 0.25
        cell.velocity = 30
        cell.velocityRange = 8
        cell.longitude = 0.5
        cell.range = 1.5
        cell.acceleration = CGPoint(x: 4, y: 10)
        cell.scale = 2
        cell.scaleRange = 0.5
        cell.scaleSpeed = -0.5
        cell.color = SIMD4(0.75, 0.5, 0.25, 1)
        cell.colorRange = SIMD4(0.25, 0.5, 0, 0)
        cell.colorSpeed = SIMD4(0, 0, 0.5, 0)
        cell.curves = [try XCTUnwrap(GPUIParticleCurve(keyPath: "color.alpha", values: [0.2, 1, 0.4], locations: [0, 0.5, 1], additive: false))]
        var source = GPUIParticleSource()
        source.cells = [cell]
        source.position = CGPoint(x: 50, y: 40)
        source.size = CGSize(width: 80, height: 20)
        source.shape = shape
        source.outline = outline
        source.seed = 7
        return source
    }

    private func steady(rate: CGFloat, lifetime: CGFloat) -> GPUIParticleSource {
        var cell = GPUIParticleCell()
        cell.birthRate = rate
        cell.lifetime = lifetime
        var source = GPUIParticleSource()
        source.cells = [cell]
        return source
    }

    func testEveryShapeKeepsItsRecordedParticles() throws {
        typealias Recorded = (x: CGFloat, y: CGFloat, side: CGFloat, tint: UInt32)
        let recorded: [(GPUIParticleSource.Shape, Bool, [Recorded])] = [
            (.point, false, [(66.9976885801112, 50.104295874419016, 1.237021925250296, 0xF78B_9FFF), (53.546306879052004, 45.837759943706565, 2.0318049291788314, 0xF132_60FF)]),
            (.line, false, [(65.12150054705586, 40.515798112097684, 2.0588625655919834, 0xC57A_9FFF), (85.72901599237805, 41.32199908917662, 2.2652300647831844, 0x9825_60FF)]),
            (.rectangle, false, [(75.03898563256618, 32.15648362010201, 1.669170197997143, 0xBD58_9FFF), (84.38514499763771, 41.38381397655907, 1.5691992733299935, 0x9287_60FF)]),
            (.rectangle, true, [(108.82084375290762, 41.26744009746827, 2.0588625655919834, 0xC57A_9FFF), (29.33994001782181, 51.32199908917662, 2.2652300647831844, 0x9825_60FF)]),
            (.circle, false, [(102.29913310399095, 53.616967921792906, 1.669170197997143, 0xBD58_9FFF), (56.91718876894318, 83.14311986984912, 1.5691992733299935, 0x9287_60FF)]),
            (.circle, true, [(30.497336616465653, 51.97480333781779, 2.0588625655919834, 0xC57A_9FFF), (80.51577685909147, 8.13273067323761, 2.2652300647831844, 0x9825_60FF)]),
        ]
        for (shape, outline, expected) in recorded {
            let particles = try source(shape, outline: outline).particles(from: 0, until: nil, at: 3.25)
            XCTAssertEqual(particles.count, expected.count, "\(shape)")
            for (particle, opacity) in zip(particles, [0.55933785, 0.52631056]) {
                XCTAssertEqual(Double(particle.opacity), opacity, accuracy: 1e-6, "\(shape)")
            }
            for (particle, want) in zip(particles, expected) {
                XCTAssertEqual(particle.rect.midX, want.x, accuracy: 1e-9, "\(shape)")
                XCTAssertEqual(particle.rect.midY, want.y, accuracy: 1e-9, "\(shape)")
                XCTAssertEqual(particle.rect.width, want.side, accuracy: 1e-9, "\(shape)")
                XCTAssertEqual(particle.tint, want.tint, "\(shape)")
            }
        }
    }

    func testRectanglesAreFilledInProportionToTheirArea() {
        var source = steady(rate: 400, lifetime: 1)
        source.shape = .rectangles
        source.rects = [CGRect(x: 0, y: 0, width: 10, height: 10), CGRect(x: 100, y: 0, width: 30, height: 10)]
        let centers = source.particles(from: 0, until: nil, at: 2).map { CGPoint(x: $0.rect.midX, y: $0.rect.midY) }
        XCTAssertTrue(centers.allSatisfy { point in source.rects.contains { $0.contains(point) } })
        XCTAssertEqual(Double(centers.filter { $0.x >= 100 }.count) / Double(centers.count), 0.75, accuracy: 0.1)
    }

    func testCurvesHoldTheirEndsAndMeetTheirKeys() throws {
        let curve = try XCTUnwrap(GPUIParticleCurve(keyPath: "color.red", values: [0.2, 1, 0.4], locations: [0.25, 0.5, 1], additive: false))
        for (progress, value) in [(0, 0.2), (0.25, 0.2), (0.375, 0.6), (0.5, 1), (0.75, 0.7), (1, 0.4), (2, 0.4)] as [(CGFloat, CGFloat)] {
            XCTAssertEqual(curve.value(at: progress), value, accuracy: 1e-12)
        }
        let even = try XCTUnwrap(GPUIParticleCurve(keyPath: "color.red", values: [0, 1, 0], locations: [0], additive: false))
        XCTAssertEqual(even.locations, [0, 0.5, 1])
        XCTAssertEqual(GPUIParticleCurve(keyPath: "color.blue", values: [0.5], locations: [], additive: false)?.value(at: 0.7), 0.5)
        XCTAssertNil(GPUIParticleCurve(keyPath: "color.red", values: [], locations: [], additive: false))
        XCTAssertNil(GPUIParticleCurve(keyPath: "scale", values: [1], locations: [], additive: false))
        XCTAssertNil(GPUIParticleCurve(keyPath: "color.red", values: Array(repeating: 1, count: GPUIParticleCurve.most + 1), locations: [], additive: false))
    }

    func testAnAdditiveCurveAddsToTheColorOfTheCell() throws {
        var source = steady(rate: 1, lifetime: 2)
        source.cells[0].color = SIMD4(0.25, 0, 0, 1)
        source.cells[0].curves = [try XCTUnwrap(GPUIParticleCurve(keyPath: "color.red", values: [0.5], locations: [], additive: true))]
        XCTAssertEqual(source.particles(from: 0, until: nil, at: 0.5).map(\.tint), [0xBF00_00FF])
    }

    func testAFloodOfParticlesIsThinned() {
        var source = steady(rate: 100_000, lifetime: 5)
        source.cells.append(source.cells[0])
        let particles = source.particles(from: 0, until: nil, at: 60)
        for cell in 0 ... 1 {
            XCTAssertEqual(Double(particles.filter { $0.cell == cell }.count), Double(GPUIParticleSource.most) / 2, accuracy: 2)
        }
    }

    func testABrokenCurveColorsNothing() throws {
        var source = steady(rate: 1, lifetime: 2)
        source.cells[0].curves = [try XCTUnwrap(GPUIParticleCurve(keyPath: "color.red", values: [.nan], locations: [], additive: false))]
        XCTAssertEqual(source.particles(from: 0, until: nil, at: 0.5).map { $0.tint >> 24 }, [0])
    }

    func testARunLivesUntilItsLastParticleDies() {
        var emitting = steady(rate: 10, lifetime: 1)
        emitting.cells.append(steady(rate: 0, lifetime: 600).cells[0])
        let stopped = steady(rate: 0, lifetime: 1)
        var run = GPUIParticleRun(at: 0)
        run.advance(stopped, to: 0)
        XCTAssertFalse(run.isLive(at: 0))
        run.advance(emitting, to: 1)
        XCTAssertTrue(run.isLive(at: 1))
        run.advance(emitting, to: 3)
        XCTAssertEqual(run.particles(at: 3).count, 10)
        run.advance(stopped, to: 3.5)
        XCTAssertTrue(run.isLive(at: 4))
        XCTAssertFalse(run.particles(at: 4).isEmpty)
        XCTAssertFalse(run.isLive(at: 4.6))
        XCTAssertTrue(run.particles(at: 4.6).isEmpty)
        run.advance(emitting, to: 6)
        XCTAssertEqual(run.start, 6)
        XCTAssertTrue(run.isLive(at: 6))
        run.advance(emitting, to: 2)
        XCTAssertEqual(run.start, 2)
    }

    func testARunStoppedBeforeItsFirstBirthIsOver() {
        var run = GPUIParticleRun(at: 0.1)
        run.advance(steady(rate: 1, lifetime: 60), to: 0.1)
        XCTAssertTrue(run.isLive(at: 0.1))
        run.advance(steady(rate: 0, lifetime: 60), to: 0.2)
        XCTAssertFalse(run.isLive(at: 0.2))
        XCTAssertTrue(run.particles(at: 0.2).isEmpty)
    }

    func testARunStaysLiveWhenTimeStepsBackBeforeItsStop() {
        var run = GPUIParticleRun(at: 0.1)
        run.advance(steady(rate: 1, lifetime: 1), to: 0.1)
        run.advance(steady(rate: 0, lifetime: 1), to: 1.1)
        XCTAssertTrue(run.particles(at: 0.9).isEmpty)
        XCTAssertTrue(run.isLive(at: 0.9))
        XCTAssertEqual(run.particles(at: 1.05).count, 1)
    }
}

  final class GPUIParticleEmitterTests: XCTestCase {
    private final class Emitter {
      var active = false
    }

    private final class Texture: GPUIParticleTexture {
      let width: Int
      let height: Int

      init(_ width: Int = 8, _ height: Int = 4) {
        self.width = width
        self.height = height
      }
    }

    private let runs = GPUIParticleRuns<Emitter, Texture>()
    private var cache = GPUIParticleTintCache<Texture>()

    private func sample(_ images: [Texture?], rate: Float = 4) -> GPUIParticleSample<Texture> {
      var sample = GPUIParticleSample<Texture>(
        position: .zero, size: .zero, shape: "point", outline: false, rects: [], seed: 1)
      var cell = GPUIParticleCell(
        birthRate: rate, lifetime: 1, lifetimeRange: 0, emitterBirthRate: 1, emitterLifetime: 1)
      cell.colorSpeed.w = -1
      for image in images {
        sample.append(cell, image: image, contentsScale: 2, velocity: 1, scale: 1, curves: [])
      }
      return sample
    }

    func testInputAppliesEmitterScalesAndSharedCurvesBeforeCellCurves() throws {
      let rect = CGRect(x: 0, y: 1, width: 3, height: 4)
      var input = GPUIParticleSample<Texture>(
        position: .zero, size: .zero, shape: "cuboid", outline: true, rects: [.zero, rect], seed: 9)
      let shared = try XCTUnwrap(
        GPUIParticleCurve(keyPath: "color.alpha", values: [0.8], locations: [], additive: false))
      var cell = GPUIParticleCell(
        birthRate: -1, lifetime: -1, lifetimeRange: 0.25, emitterBirthRate: 2, emitterLifetime: 3)
      cell.curves = [
        try XCTUnwrap(
          GPUIParticleCurve(keyPath: "color.alpha", values: [0.5], locations: [], additive: false))
      ]
      cell.velocity = 5
      cell.velocityRange = 0.5
      cell.scaleRange = 0.25
      cell.scaleSpeed = -1
      input.append(
        cell, image: Texture(), contentsScale: 0, velocity: 3, scale: 2, curves: [shared])
      XCTAssertEqual(input.source.shape, .rectangle)
      XCTAssertTrue(input.source.outline)
      XCTAssertEqual(input.source.rects, [rect])
      let first = try XCTUnwrap(input.source.cells.first)
      XCTAssertEqual(first.lifetimeRange, 0.75)
      let active = GPUIParticleCell(
        birthRate: 7.3, lifetime: 1.11, lifetimeRange: 0.3, emitterBirthRate: 1.2,
        emitterLifetime: 0.9)
      XCTAssertEqual(active.birthRate, CGFloat(Float(7.3) * 1.2))
      XCTAssertEqual(active.lifetime, CGFloat(Float(1.11) * 0.9))
      XCTAssertEqual(first.size, CGSize(width: 800, height: 400))
      XCTAssertEqual(
        [first.birthRate, first.lifetime, first.velocity, first.velocityRange], [0, 0, 15, 1.5])
      XCTAssertEqual([first.scale, first.scaleRange, first.scaleSpeed], [2, 0.5, -2])
      XCTAssertEqual(first.curves.map { $0.value(at: 0) }, [0.8, 0.5])
    }

    func testStoppedRunFadesWithItsOriginalImagesAndMissingSlots() throws {
      let emitter = Emitter()
      let replacement = Texture()
      weak var original: Texture?
      do {
        let image = Texture()
        original = image
        let start = runs.particles(of: emitter, at: 0, sample: sample([nil, image]))
        XCTAssertEqual(start.particles.map(\.cell), [0, 1])
        XCTAssertEqual(start.particles.last?.rect.size, CGSize(width: 4, height: 2))
      }
      let stopped = sample([replacement], rate: 0)
      _ = runs.particles(of: emitter, at: 0.5, sample: stopped)
      do {
        let tail = runs.particles(of: emitter, at: 1.25, sample: stopped)
        XCTAssertTrue(tail.isLive)
        XCTAssertEqual(tail.particles.map(\.cell), [0, 1])
        XCTAssertEqual(tail.particles.map(\.opacity), [0.25, 0.25])
        XCTAssertEqual(tail.images.count, 2)
        XCTAssertNil(tail.images.first ?? nil)
        XCTAssertTrue(try XCTUnwrap(tail.images.last ?? nil) === original)
      }
      do {
        let empty = runs.particles(of: emitter, at: 2, sample: stopped)
        XCTAssertTrue(empty.particles.isEmpty)
        XCTAssertFalse(empty.isLive)
      }
      let next = runs.particles(of: emitter, at: 3, sample: sample([replacement]))
      XCTAssertNil(original)
      XCTAssertTrue((next.images.first ?? nil) === replacement)
      XCTAssertEqual(next.particles.count, 1)
    }

    func testOnlyStoppedEmittersWakeAndEachRestartIsReportedOnce() {
      let stopped = Emitter()
      let running = Emitter()
      _ = runs.particles(of: running, at: 0, sample: sample([nil]))
      _ = runs.particles(of: stopped, at: 0, sample: sample([]))
      func poll() -> [ObjectIdentifier] {
        runs.restarted {
          XCTAssertTrue($0 === stopped)
          return $0.active
        }
      }
      XCTAssertEqual(poll(), [])
      for _ in 0..<2 {
        stopped.active = true
        XCTAssertEqual(poll(), [ObjectIdentifier(stopped)])
        XCTAssertEqual(poll(), [])
        stopped.active = false
        XCTAssertEqual(poll(), [])
      }
      _ = runs.particles(of: stopped, at: 1, sample: sample([nil]))
      _ = runs.particles(of: stopped, at: 2, sample: sample([]))
      stopped.active = true
      XCTAssertEqual(poll(), [ObjectIdentifier(stopped)])
    }

    func testEmitterIsWeakAndOnlyDeadEntriesLoseTheirImagesEvery120Frames() {
      let live = Emitter()
      _ = runs.particles(of: live, at: 0, sample: sample([Texture()]))
      for _ in 0..<2 {
        weak var owner: Emitter?
        weak var held: Texture?
        do {
          let emitter = Emitter()
          let image = Texture()
          owner = emitter
          held = image
          _ = runs.particles(of: emitter, at: 0, sample: sample([image]))
          _ = runs.particles(of: emitter, at: 0.25, sample: sample([]))
        }
        XCTAssertNil(owner)
        XCTAssertTrue(
          runs.restarted { _ in
            XCTFail()
            return true
          }.isEmpty)
        for _ in 0..<119 { runs.beginFrame() }
        XCTAssertNotNil(held)
        runs.beginFrame()
        XCTAssertNil(held)
      }
      let tail = runs.particles(of: live, at: 0.5, sample: sample([]))
      XCTAssertEqual(tail.particles.count, 3)
    }

    func testReplacementDoesNotInheritThePreviousRunOrItsImages() {
      do {
        let first = Emitter()
        _ = runs.particles(of: first, at: 0, sample: sample([Texture()]))
      }
      let emitter = Emitter()
      let empty = runs.particles(of: emitter, at: 0.25, sample: sample([]))
      XCTAssertTrue(empty.images.isEmpty)
      XCTAssertFalse(empty.isLive)
      let next = runs.particles(of: emitter, at: 0.5, sample: sample([nil]))
      XCTAssertEqual(next.particles.count, 1)
    }

    func testWhiteBypassesDrawingAndTintHitsUseImageIdentityAndMaskedRGB() {
      let source = Texture()
      let result = Texture()
      var draws: [UInt32] = []
      func tint(_ image: Texture, _ color: UInt32) -> Texture? {
        cache.image(image, tinted: color) {
          draws.append($0)
          return result
        }
      }
      XCTAssertTrue(tint(source, 0xFFFF_FFFF) === source)
      XCTAssertTrue(tint(source, 0xF9A7_17FF) === result)
      XCTAssertTrue(tint(source, 0xFFA0_1000) === result)
      XCTAssertTrue(tint(Texture(), 0xFFA0_1000) === result)
      XCTAssertTrue(tint(source, 0xF7A0_1000) === result)
      XCTAssertEqual(draws, [0xF8A0_1000, 0xF8A0_1000, 0xF0A0_1000])
    }

    func testAreaLimitAndFailedDrawingLeaveNoEntry() {
      for image in [Texture(0, 1), Texture(1, -1), Texture(262_145, 1), Texture(.max, 2)] {
        XCTAssertNil(cache.image(image, tinted: 0) { _ in Texture() })
      }
      let source = Texture(512, 512)
      let made = Texture()
      var attempts = 0
      func draw(_ tint: UInt32) -> Texture? {
        attempts += 1
        return attempts == 1 ? nil : made
      }
      XCTAssertNil(cache.image(source, tinted: 0, draw: draw))
      XCTAssertTrue(cache.image(source, tinted: 0, draw: draw) === made)
      XCTAssertTrue(cache.image(source, tinted: 0, draw: draw) === made)
      XCTAssertEqual(attempts, 2)
    }

    func testTintCacheRetainsBothImagesAndEvictsInInsertionOrderOnEntry129() {
      weak var source: Texture?
      weak var result: Texture?
      do {
        let first = Texture()
        source = first
        result = cache.image(first, tinted: 0) { _ in Texture() }
        for _ in 1..<128 { _ = cache.image(Texture(), tinted: 0) { _ in Texture() } }
        XCTAssertTrue(cache.image(first, tinted: 0) { _ in nil } === result)
      }
      XCTAssertNotNil(source)
      XCTAssertNotNil(result)
      _ = cache.image(Texture(), tinted: 0) { _ in Texture() }
      XCTAssertNil(source)
      XCTAssertNil(result)
    }
  }
#endif
