#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
import LoomNavigation
@_spi(LoomDesktop) @testable import LoomUI
import XCTest

final class InlineEmojiPlaybackTests: XCTestCase {
    private final class Media: LoomHostedArtwork {
        let tint: LoomColor
        var playback: [Bool] = []

        init(_ tint: LoomColor) {
            self.tint = tint
            super.init()
        }

        override func playbackChanged() { playback.append(isPlayable) }
    }

    private final class Source: LoomImageSource {
        var media: [Media] = []
        func handles(_ name: String) -> Bool { false }
        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? { nil }
        func inlineMedia(_ id: String, size: CGSize, tint: LoomColor) -> LoomInlineMedia? {
            guard id == "play" else { return nil }
            media.append(Media(tint))
            return media.last
        }
    }

    private let window = LoomViewWindow(size: CGSize(width: 100, height: 100)), source = Source()
    private let place = CGRect(x: 10, y: 10, width: 20, height: 20), green = LoomColor(red: 0, green: 1, blue: 0, alpha: 1)

    private func show() throws -> (view: LoomView, text: Element) {
        let page = """
        ScrollView {
            VStack(spacing: 0) {
                Text("a").color("#ff0000").frame(width: 100, height: 40).id("text")
                Rect().frame(width: 100, height: 400)
            }
        }.fillHeight().id("feed")
        """
        let view = LoomView(document: try LoomCompiler.compile(page), context: LoomUIContext(theme: .light, localize: { $0 }), frame: window.root.bounds, images: source, trust: .app)
        window.root.addSubview(view)
        view.updateNow()
        return (view, try XCTUnwrap(view.element(id: "text")))
    }

    func testAnEmojiPlaysWhileItIsDrawnInsideTheWindow() throws {
        let (view, text) = try show(), feed = try XCTUnwrap(view.element(id: "feed"))
        let emoji = view.mountEmoji([(place, "play", false)], of: text, at: .zero, tint: nil), media = try XCTUnwrap(source.media.first)
        func playsAfterAFrame(scrolledBy offset: CGFloat = 0, draws: Bool = true) -> Bool? {
            view.scroll(feed, toOffset: offset, animated: false)
            view.updateNow()
            if draws { view.keepEmoji(emoji) }
            view.didDrawEmoji()
            return media.playback.last
        }
        XCTAssertTrue(media.attachedHost === view)
        XCTAssertEqual(media.playback, [true])
        XCTAssertEqual(playsAfterAFrame(scrolledBy: 25), true)
        XCTAssertEqual(playsAfterAFrame(scrolledBy: 35), false)
        XCTAssertEqual(playsAfterAFrame(), true)
        XCTAssertEqual(playsAfterAFrame(draws: false), false)
        XCTAssertEqual(playsAfterAFrame(), true)
        view.playsHostedLayers = false
        XCTAssertEqual(media.playback.last, false)
        view.playsHostedLayers = true
        XCTAssertEqual(media.playback.last, true)
        view.removeFromSuperview()
        XCTAssertEqual(media.playback.last, false)
        XCTAssertEqual(source.media.count, 1)
    }

    func testATextThatIsNoLongerDrawnLetsItsEmojiGo() throws {
        let (view, text) = try show()
        _ = view.mountEmoji([(place, "play", false)], of: text, at: .zero, tint: nil)
        let media = try XCTUnwrap(source.media.first)
        for _ in 0..<200 where media.attachedHost != nil { view.didDrawEmoji() }
        XCTAssertNil(media.attachedHost)
        XCTAssertEqual(media.playback, [true, false])
        _ = view.mountEmoji([(place, "play", false)], of: text, at: .zero, tint: nil)
        XCTAssertEqual(source.media.count, 2)
    }

    func testANewThemeOrSourceOfPicturesIsAskedForTheEmoji() throws {
        let (view, text) = try show(), next = Source()
        var theme = view.theme
        func mount() -> [Int] {
            _ = view.mountEmoji([(place, "play", false)], of: text, at: .zero, tint: green)
            return [source.media.count, next.media.count]
        }
        XCTAssertEqual(mount(), [1, 0])
        view.theme = theme
        XCTAssertEqual(mount(), [1, 0])
        theme.isDark.toggle()
        view.theme = theme
        XCTAssertNil(source.media.first?.attachedHost)
        XCTAssertEqual(mount(), [2, 0])
        view.images = next
        XCTAssertNil(source.media.last?.attachedHost)
        XCTAssertEqual(mount(), [2, 1])
    }

    func testAnEmojiTakesTheInkOfItsTextOrOfItsHost() throws {
        let (view, text) = try show()
        _ = view.mountEmoji([(place, "play", false)], of: text, at: .zero, tint: nil)
        _ = view.mountEmoji([(place, "play", false)], of: text, at: .zero, tint: green)
        XCTAssertEqual(source.media.map { $0.tint.components }, [[1, 0, 0, 1], [0, 1, 0, 1]])
    }

    func testTheLayerOfAnEmojiHasItsPlaceInTheWindowAndAsksForFramesWhileItIsShown() throws {
        let (view, text) = try show(), asked = LoomHostMotion.onNeedsFrame
        defer { LoomHostMotion.onNeedsFrame = asked }
        window.backingScaleFactor = 3
        view.scroll(try XCTUnwrap(view.element(id: "feed")), toOffset: 5, animated: false)
        view.updateNow()
        _ = view.mountEmoji([(place, "play", false)], of: text, at: CGPoint(x: 2, y: 3), tint: nil)
        let layer = try XCTUnwrap(source.media.first?.inlineLayer)
        XCTAssertTrue(layer.owningHost === view)
        XCTAssertEqual(layer.contentsScale, 3)
        XCTAssertEqual(layer.convert(CGPoint.zero, to: nil), CGPoint(x: 12, y: 8))
        var frames = 0
        func framesAfterANewPicture() -> Int {
            frames = 0
            layer.contents = nil
            return frames
        }
        LoomHostMotion.onNeedsFrame = { frames += 1 }
        XCTAssertEqual(framesAfterANewPicture(), 1)
        view.removeFromSuperview()
        XCTAssertEqual(framesAfterANewPicture(), 0)
        window.root.addSubview(view)
        XCTAssertEqual(framesAfterANewPicture(), 1)
    }

    func testAnEmojiOfADocumentInALayerPlaysWhenItsHostPlaysMedia() throws {
        let host = LoomLayerHost(document: try LoomCompiler.compile(#"Text("a").id("text")"#), size: CGSize(width: 40, height: 40), images: source, trust: .app)
        window.root.addSubview(LoomLayerView(host.layer))
        _ = host.view.mountEmoji([(place, "play", false)], of: try XCTUnwrap(host.element(id: "text")), at: .zero, tint: nil)
        let media = try XCTUnwrap(source.media.first)
        XCTAssertEqual(media.playback, [])
        host.playsMedia = true
        XCTAssertEqual(media.playback, [true])
        host.playsMedia = false
        XCTAssertEqual(media.playback, [true, false])
    }

    func testALayerWithAnEdgeOrChildrenBecomesOnePicture() throws {
        let (view, text) = try show(), items = [(rect: place, id: "play", spoiler: false), (rect: place.offsetBy(dx: 30, dy: 0), id: "none", spoiler: false)]
        let emoji = view.mountEmoji(items, of: text, at: CGPoint(x: 2, y: 3), tint: nil), layer = try XCTUnwrap(source.media.first?.inlineLayer)
        XCTAssertEqual(emoji.pictures.map { $0 == nil }, [false, true])
        XCTAssertNil(try XCTUnwrap(emoji.pictures[0]).image)
        let still = try XCTUnwrap(LoomBitmap.image([0, 0, 255, 255, 0, 0, 255, 255], width: 2, height: 1, bytesPerRow: 8, space: LoomRasterSpace.sRGB))
        layer.contents = still
        let plain = try XCTUnwrap(emoji.pictures[0])
        XCTAssertTrue(plain.image === still)
        XCTAssertEqual(plain.frame, place.offsetBy(dx: 2, dy: 3))
        layer.contentsGravity = .resizeAspectFill
        XCTAssertEqual(try XCTUnwrap(emoji.pictures[0]).frame, plain.frame.insetBy(dx: -10, dy: 0))
        layer.masksToBounds = true
        XCTAssertEqual(try XCTUnwrap(emoji.pictures[0]).frame, plain.frame)
        let child = SimpleLayer()
        child.frame = CGRect(x: 0, y: 0, width: 20, height: 20)
        child.backgroundColor = green
        layer.addSublayer(child)
        let whole = try XCTUnwrap(emoji.pictures[0]), image = try XCTUnwrap(whole.image)
        XCTAssertFalse(image === still)
        XCTAssertEqual(whole.frame, plain.frame)
        XCTAssertTrue(try XCTUnwrap(emoji.pictures[0]).image === image)
        _ = view.mountEmoji([(place, "play", true)], of: text, at: .zero, tint: nil)
        XCTAssertNil(try XCTUnwrap(emoji.pictures[0]).image)
    }
}
#endif
