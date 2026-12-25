@testable import LoomDesktop
@testable import LoomRenderer
import CLoomHost
import LoomCompiler
import LoomCore
import XCTest

final class ImageSamplingTests: XCTestCase {
    private func shot(_ view: String) throws -> Data {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAIAAAB7QOjdAAAAD0lEQVR4nGNgYGD4//8/AAYBAv4CsjmuAAAAAElFTkSuQmCC")).write(to: folder.appendingPathComponent("two.png"))
        try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAEAAAABACAIAAAAlC+aJAAAAfElEQVR4nO2PoQ0AMBCEfv+lr6o7QAIKCbftPkZHRDRgdkREA2ZHRDRgdkREA2ZHRDRgdkREA2ZHRDRgdkREA2ZHRDRgdkREA2ZHRDRgdkREA2ZHRDRgdkREA2ZHRDRgdkREA2ZHRDRgdkREA2ZHRDRgdkREA2ZHRDRg9gdj6/SmZrPn8AAAAABJRU5ErkJggg==")).write(to: folder.appendingPathComponent("stripes.png"))
        try Data(#"{"two": "two.png", "stripes": "stripes.png"}"#.utf8).write(to: folder.appendingPathComponent("media.json"))
        try Data("ZStack { \(view) }.fillWidth().fillHeight()".utf8).write(to: folder.appendingPathComponent("page.loom"))
        let picture = folder.appendingPathComponent("out.png")
        let options = try Options([folder.appendingPathComponent("page.loom").path, "--media", folder.appendingPathComponent("media.json").path,
                                   "--size", "64x32", "--scale", "1", "--wait", "0.1", "--shot", picture.path])
        XCTAssertTrue(try Desktop.run(Screen(options), options))
        return try Data(contentsOf: picture)
    }

    func testNearestKeepsTheEdgesOfAnEnlargedPicture() throws {
        for view in ["Image(\"two\")", "Media(\"two\")"] {
            let source = view + ".contentMode(\"stretch\").frame(width: 64, height: 32)"
            let nearest = try shot(source + ".sampling(\"nearest\")"), linear = try shot(source)
            XCTAssertNotEqual(nearest, linear)
            XCTAssertEqual(try shot(source + ".sampling(\"linear\")"), linear)
            XCTAssertEqual(try shot(source + ".sampling(\"trilinear\")"), linear)
            XCTAssertEqual(nearest, try shot("HStack(spacing: 0) { Rect().fill(\"#000000\").frame(width: 32, height: 32); Rect().fill(\"#ffffff\").frame(width: 32, height: 32) }"))
        }
    }

    func testTrilinearAveragesASmallPicture() throws {
        let source = "Image(\"stripes\").contentMode(\"stretch\").frame(width: 16, height: 16)"
        XCTAssertEqual(try shot(source + ".sampling(\"trilinear\")"), try shot("Rect().fill(\"#404040\").frame(width: 16, height: 16)"))
        XCTAssertNotEqual(try shot(source), try shot(source + ".sampling(\"trilinear\")"))
    }

    func testNearestAtNonPowerOfTwoAndShrunkSizesHasOnlySourceColors() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAIAAAB7QOjdAAAAD0lEQVR4nGNgYGD4//8/AAYBAv4CsjmuAAAAAElFTkSuQmCC")).write(to: folder.appendingPathComponent("two.png"))
        try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAEAAAABACAIAAAAlC+aJAAAAfElEQVR4nO2PoQ0AMBCEfv+lr6o7QAIKCbftPkZHRDRgdkREA2ZHRDRgdkREA2ZHRDRgdkREA2ZHRDRgdkREA2ZHRDRgdkREA2ZHRDRgdkREA2ZHRDRgdkREA2ZHRDRgdkREA2ZHRDRgdkREA2ZHRDRgdkREA2ZHRDRg9gdj6/SmZrPn8AAAAABJRU5ErkJggg==")).write(to: folder.appendingPathComponent("stripes.png"))
        try Data(#"{"two": "two.png", "stripes": "stripes.png"}"#.utf8).write(to: folder.appendingPathComponent("media.json"))
        let cases: [(String, Int, Int, Set<UInt32>)] = [
            ("Image(\"two\").contentMode(\"stretch\").frame(width: 90, height: 30).sampling(\"nearest\")", 90, 30, [0x000000ff, 0xffffffff]),
            ("Media(\"two\").contentMode(\"stretch\").frame(width: 90, height: 30).sampling(\"nearest\")", 90, 30, [0x000000ff, 0xffffffff]),
            ("Image(\"stripes\").contentMode(\"stretch\").frame(width: 30, height: 30).sampling(\"nearest\")", 30, 30, [0x000000ff, 0xffffffff]),
        ]
        for (index, item) in cases.enumerated() {
            let page = folder.appendingPathComponent("case\(index).loom")
            let picture = folder.appendingPathComponent("case\(index).png")
            try Data("ZStack { \(item.0) }.fillWidth().fillHeight()".utf8).write(to: page)
            let options = try Options([page.path, "--media", folder.appendingPathComponent("media.json").path,
                                       "--size", "\(item.1)x\(item.2)", "--scale", "1", "--wait", "0", "--shot", picture.path])
            XCTAssertTrue(try Desktop.run(Screen(options), options))
            let decoded = try XCTUnwrap(TestPNG.decode(try Data(contentsOf: picture)))
            var found: Set<UInt32> = []
            for i in stride(from: 0, to: decoded.rgba.count, by: 4) {
                let rgba = UInt32(decoded.rgba[i]) << 24 | UInt32(decoded.rgba[i + 1]) << 16 | UInt32(decoded.rgba[i + 2]) << 8 | UInt32(decoded.rgba[i + 3])
                found.insert(rgba)
            }
            XCTAssertEqual(found, item.3)
        }
    }
}

final class DerivedImageLifetimeTests: XCTestCase {
    private let original: [UInt8] = [0, 255, 0, 255, 0, 0, 0, 255, 0, 0, 0, 255, 0, 255, 0, 255]

    private func read(_ id: UInt32, byteCount: Int) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: byteCount)
        return loom_image_copy(id, &pixels, byteCount) ? pixels : nil
    }

    private func verifyCopies<Owner: AnyObject>(_ makeOwner: () -> Owner, byteCount: Int, picture: (Owner, UInt32) throws -> UInt32) throws {
        let source = loom_image_create()
        defer { loom_image_close(source) }
        XCTAssertTrue(loom_image_show(source, 2, 2, original, original.count))

        let survivingCopy: UInt32
        do {
            let survivor = makeOwner()
            survivingCopy = try picture(survivor, source)
            XCTAssertNotEqual(survivingCopy, source)
            let survivingPixels = try XCTUnwrap(read(survivingCopy, byteCount: byteCount))

            let releasedCopy: UInt32
            do {
                let owner = makeOwner()
                releasedCopy = try picture(owner, source)
                XCTAssertNotEqual(releasedCopy, source)
                XCTAssertNotEqual(releasedCopy, survivingCopy)
                XCTAssertEqual(try picture(owner, source), releasedCopy)
                XCTAssertEqual(read(releasedCopy, byteCount: byteCount), survivingPixels)
                withExtendedLifetime(owner) {}
            }

            XCTAssertNil(read(releasedCopy, byteCount: byteCount))
            XCTAssertEqual(read(survivingCopy, byteCount: byteCount), survivingPixels)
            XCTAssertEqual(try picture(survivor, source), survivingCopy)
            withExtendedLifetime(survivor) {}
        }
        XCTAssertNil(read(survivingCopy, byteCount: byteCount))
        XCTAssertEqual(read(source, byteCount: original.count), original)
    }

    func testGrayCopiesFollowTheirOwnersLifetime() throws {
        try verifyCopies(GrayImages.init, byteCount: original.count) { try XCTUnwrap($0.picture($1)) }
    }

    func testNearestCopiesFollowTheirOwnersLifetime() throws {
        try verifyCopies(SampledImages.init, byteCount: 7 * 5 * 4) {
            $0.picture($1, .nearest, shown: CGSize(width: 7, height: 5))
        }
    }

    func testTrilinearCopiesFollowTheirOwnersLifetime() throws {
        try verifyCopies(SampledImages.init, byteCount: 4) {
            $0.picture($1, .trilinear, shown: CGSize(width: 1, height: 1))
        }
    }
}

final class SampledImagesCacheTests: XCTestCase {
    private func picture(_ width: Int, _ height: Int) -> UInt32 {
        let pixels = [UInt8](repeating: 255, count: width * height * 4)
        return loom_image_made(pixels, pixels.count, UInt32(width))
    }

    func testNearestKeepsAtMostTwoSizesPerImageAcrossFrames() {
        let samples = SampledImages()
        let id = picture(8, 8)
        defer { loom_image_close(id) }
        XCTAssertGreaterThan(id, 0)
        var handles: [UInt32] = []
        for side in 9...40 {
            samples.beginFrame()
            let handle = samples.picture(id, .nearest, shown: CGSize(width: side, height: side))
            XCTAssertNotEqual(handle, id)
            XCTAssertGreaterThan(loom_image_width(handle), 0)
            handles.append(handle)
            XCTAssertLessThanOrEqual(samples.keptNearestCount(of: id), 3)
            samples.beginFrame()
            XCTAssertLessThanOrEqual(samples.keptNearestCount(of: id), 2)
            if handles.count > 2 { XCTAssertEqual(loom_image_width(handles[handles.count - 3]), 0) }
        }
        for handle in handles.suffix(2) { XCTAssertGreaterThan(loom_image_width(handle), 0) }
        samples.beginFrame()
        let again = samples.picture(id, .nearest, shown: CGSize(width: 40, height: 40))
        XCTAssertEqual(again, handles.last)
    }

    func testNearestSizesShownInOneFrameStayOpenUntilTheNextFrame() {
        let samples = SampledImages()
        let id = picture(8, 8)
        defer { loom_image_close(id) }
        samples.beginFrame()
        let first = samples.picture(id, .nearest, shown: CGSize(width: 40, height: 40))
        samples.beginFrame()
        var shown: [UInt32] = []
        for side in [10, 40, 20, 30, 40, 25] {
            shown.append(samples.picture(id, .nearest, shown: CGSize(width: side, height: side)))
        }
        XCTAssertEqual(shown[1], first)
        XCTAssertEqual(shown[4], first)
        for handle in shown { XCTAssertGreaterThan(loom_image_width(handle), 0) }
        XCTAssertEqual(samples.keptNearestCount(of: id), 5)
        samples.beginFrame()
        XCTAssertEqual(samples.keptNearestCount(of: id), 2)
        XCTAssertGreaterThan(loom_image_width(shown[5]), 0)
        XCTAssertGreaterThan(loom_image_width(shown[4]), 0)
        for handle in [shown[0], shown[2], shown[3]] { XCTAssertEqual(loom_image_width(handle), 0) }
    }

    func testNearestImagesAreBoundedSeparately() {
        let samples = SampledImages()
        let a = picture(8, 8), b = picture(6, 6)
        defer { loom_image_close(a); loom_image_close(b) }
        for side in 10...30 {
            samples.beginFrame()
            _ = samples.picture(a, .nearest, shown: CGSize(width: side, height: side))
            _ = samples.picture(b, .nearest, shown: CGSize(width: side, height: side + 1))
        }
        samples.beginFrame()
        XCTAssertLessThanOrEqual(samples.keptNearestCount(of: a), 2)
        XCTAssertLessThanOrEqual(samples.keptNearestCount(of: b), 2)
        XCTAssertEqual(samples.keptNearestCount, samples.keptNearestCount(of: a) + samples.keptNearestCount(of: b))
    }

    func testDiscardedSamplesStayOpenUntilTheNextFrame() {
        let samples = SampledImages()
        let source = picture(8, 8)
        defer { loom_image_close(source) }
        samples.beginFrame()
        let nearest = samples.picture(source, .nearest, shown: CGSize(width: 13, height: 11))
        let trilinear = samples.picture(source, .trilinear, shown: CGSize(width: 4, height: 4))
        XCTAssertEqual(loom_image_width(nearest), 13)
        XCTAssertEqual(loom_image_width(trilinear), 4)

        samples.discard(source)
        samples.discard(source)
        XCTAssertEqual(samples.keptNearestCount(of: source), 0)
        XCTAssertEqual(loom_image_width(nearest), 13)
        XCTAssertEqual(loom_image_width(trilinear), 4)
        samples.beginFrame()
        XCTAssertEqual(loom_image_width(nearest), 0)
        XCTAssertEqual(loom_image_width(trilinear), 0)
        XCTAssertEqual(loom_image_width(source), 8)
    }

    func testPendingNearestEvictionClosesWhenTheCacheIsReleased() {
        let source = picture(8, 8)
        defer { loom_image_close(source) }
        let first: UInt32
        do {
            let samples = SampledImages()
            samples.beginFrame()
            first = samples.picture(source, .nearest, shown: CGSize(width: 11, height: 11))
            let second = samples.picture(source, .nearest, shown: CGSize(width: 13, height: 13))
            samples.beginFrame()
            let third = samples.picture(source, .nearest, shown: CGSize(width: 15, height: 15))
            XCTAssertEqual(samples.keptNearestCount(of: source), 2)
            XCTAssertEqual(loom_image_width(first), 11)
            XCTAssertEqual(loom_image_width(second), 13)
            XCTAssertEqual(loom_image_width(third), 15)
            withExtendedLifetime(samples) {}
        }
        XCTAssertEqual(loom_image_width(first), 0)
        XCTAssertEqual(loom_image_width(source), 8)
    }
}

final class SampledLottieCacheTests: XCTestCase {
    func testClosingALottieSampleReleasesItAndKeepsTheOtherSamplesAndTheLottie() {
        let json = [UInt8](#"{"v":"5.7.4","fr":24,"ip":0,"op":1,"w":8,"h":8,"layers":[]}"#.utf8)
        let lottie = loom_image_load_lottie(json, json.count)
        let other = loom_image_load_lottie(json, json.count)
        defer { loom_image_close_lottie(lottie); loom_image_close_lottie(other) }
        XCTAssertNotEqual(lottie.id, 0)
        XCTAssertNotEqual(other.id, 0)
        XCTAssertNotEqual(lottie.id, other.id)
        let pixels = [UInt8](repeating: 255, count: 4 * 4 * 4)
        let samples = (0..<3).map { _ in loom_image_lottie_sample_made(lottie, pixels, pixels.count, 4) }
        XCTAssertFalse(samples.contains(0))
        XCTAssertEqual(Set(samples).count, 3)
        for sample in samples { XCTAssertEqual(loom_image_width(sample), 4) }
        loom_image_close(lottie.id)
        XCTAssertTrue(loom_image_lottie_exists(lottie))
        loom_image_close(samples[0])
        XCTAssertEqual(loom_image_width(samples[0]), 0)
        loom_image_close(samples[0])
        XCTAssertEqual(loom_image_width(samples[1]), 4)
        XCTAssertEqual(loom_image_width(samples[2]), 4)
        XCTAssertTrue(loom_image_lottie_exists(lottie))
        let reused = loom_image_lottie_sample_made(other, pixels, pixels.count, 4)
        XCTAssertEqual(reused, samples[0])
        let otherSample = loom_image_lottie_sample_made(other, pixels, pixels.count, 4)
        XCTAssertNotEqual(otherSample, reused)
        loom_image_close_lottie(lottie)
        loom_image_close_lottie(lottie)
        XCTAssertFalse(loom_image_lottie_exists(lottie))
        for sample in [samples[1], samples[2]] { XCTAssertEqual(loom_image_width(sample), 0) }
        XCTAssertTrue(loom_image_lottie_exists(other))
        for sample in [reused, otherSample] { XCTAssertEqual(loom_image_width(sample), 4) }
        loom_image_close_lottie(other)
        XCTAssertFalse(loom_image_lottie_exists(other))
        for sample in [reused, otherSample] { XCTAssertEqual(loom_image_width(sample), 0) }
    }

    func testClosingAPictureMadeFromPixelsReleasesItOnce() {
        let pixels = [UInt8](repeating: 255, count: 4 * 4 * 4)
        let made = loom_image_made(pixels, pixels.count, 4)
        XCTAssertEqual(loom_image_width(made), 4)
        loom_image_close(made)
        XCTAssertEqual(loom_image_width(made), 0)
        loom_image_close(made)
        XCTAssertEqual(loom_image_width(made), 0)
    }
}
