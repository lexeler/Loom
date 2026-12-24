import Foundation
import LoomCore
@testable import LoomUI
import XCTest

final class SourceImageStateTests: XCTestCase {
    private final class Picture {}
    private typealias State = LoomSourceImageState<Picture>

    private func key(_ name: String = "photo", _ side: CGFloat = 40, scale: CGFloat = 2, blur: CGFloat = 0, space: LoomColorSpace? = nil, tint: UInt64? = nil, gray: Bool = false, greyTint: Bool = false) -> LoomSourceImageKey {
        LoomSourceImageKey(name: name, width: side, height: side, scale: scale, options: LoomImageOptions(blur: blur), space: space, tint: tint, gray: gray, greyTint: greyTint)
    }

    private func start(_ state: inout State, _ next: LoomSourceImageKey, hasPicture: Bool = true, sameContent: Bool = false, crossfade: Double? = nil) -> State.Change {
        let change = state.change(to: next, hasPicture: hasPicture, sameContent: sameContent, crossfade: crossfade)
        state.start(change)
        return change
    }

    private func shown(_ key: LoomSourceImageKey, crossfade: Double? = nil) -> State {
        var state = State()
        _ = start(&state, key, hasPicture: false, crossfade: crossfade)
        XCTAssertEqual(state.arrive(Picture(), animated: false, holdsFirst: false), .shown(fade: nil))
        return state
    }

    func testTheFirstPictureComesWithoutAFade() {
        var state = State()
        let change = start(&state, key(), hasPicture: false, crossfade: 0.4)
        XCTAssertTrue(change.keepsPicture && change.offersPicture && change.clearsWhilePending && change.endsFade)
        XCTAssertEqual(state.key, key())
        XCTAssertEqual(state.swapFade, 0)
        XCTAssertEqual(state.arrive(Picture(), animated: false, holdsFirst: false), .shown(fade: nil))
    }

    func testAnAnimatedDeliveryFadesAndAMissingOneClears() {
        var state = shown(key())
        XCTAssertEqual(state.arrive(Picture(), animated: true, holdsFirst: false), .shown(fade: 0.2))
        XCTAssertEqual(state.arrive(nil, animated: true, holdsFirst: false), .cleared)
    }

    func testAnotherPictureFadesOverTheOldOneOnce() {
        var state = shown(key("one"))
        let change = start(&state, key("two"), crossfade: 0.4)
        XCTAssertFalse(change.clearsWhilePending)
        XCTAssertEqual(state.swapFade, 0.4)
        XCTAssertFalse(state.canRelease)
        XCTAssertEqual(state.arrive(nil, animated: false, holdsFirst: false), .cleared)
        XCTAssertEqual(state.swapFade, 0.4)
        XCTAssertEqual(state.arrive(Picture(), animated: true, holdsFirst: false), .shown(fade: 0.4))
        XCTAssertEqual(state.swapFade, 0)
        XCTAssertEqual(state.arrive(Picture(), animated: false, holdsFirst: false), .shown(fade: nil))
    }

    func testAFadeThatWaitsSurvivesANewSizeOfTheSameName() {
        var state = shown(key("one"))
        _ = start(&state, key("two"), crossfade: 0.4)
        XCTAssertFalse(start(&state, key("two", 60), sameContent: true, crossfade: 0.7).clearsWhilePending)
        XCTAssertEqual(state.swapFade, 0.4)
        _ = start(&state, key("three", 60), sameContent: true, crossfade: 0.7)
        XCTAssertEqual(state.swapFade, 0.7)
    }

    func testTheSameContentUnderAnotherNameStaysWithoutAFade() {
        var state = shown(key("one"))
        let change = start(&state, key("alias"), sameContent: true, crossfade: 0.4)
        XCTAssertEqual(state.swapFade, 0)
        XCTAssertFalse(change.clearsWhilePending || change.endsFade)
    }

    func testNothingFadesWithoutAPictureOrTheModifier() {
        var state = shown(key("one"))
        XCTAssertTrue(start(&state, key("two")).clearsWhilePending)
        _ = start(&state, key("three"), hasPicture: false, crossfade: 0.4)
        XCTAssertEqual(state.swapFade, 0)
    }

    func testAnotherScaleKeepsThePictureUntilARealOneArrives() {
        var state = shown(key("one"))
        _ = start(&state, key("two"), crossfade: 0.4)
        _ = start(&state, key("two", scale: 1), sameContent: true, crossfade: 0.4)
        XCTAssertEqual(state.swapFade, 0)
        XCTAssertNil(state.accept(hasImage: false, animated: true))
        XCTAssertEqual(state.accept(hasImage: true, animated: true), false)
        XCTAssertEqual(state.accept(hasImage: true, animated: true), true)
        XCTAssertEqual(state.accept(hasImage: false, animated: false), false)
    }

    func testABakedBlurNeverStartsFromClearPixels() {
        var state = shown(key())
        let blurred = start(&state, key(scale: 1, blur: 8), sameContent: true)
        XCTAssertFalse(blurred.keepsPicture)
        XCTAssertTrue(blurred.endsFade)
        XCTAssertEqual(state.accept(hasImage: false, animated: true), true)
        XCTAssertTrue(start(&state, key(blur: 12), sameContent: true).keepsPicture)
        XCTAssertTrue(start(&state, key(), sameContent: true).keepsPicture)
    }

    func testAnotherShadeDoesNotOfferThePicture() {
        var state = shown(key())
        XCTAssertFalse(start(&state, key(gray: true), sameContent: true).offersPicture)
        XCTAssertFalse(start(&state, key(gray: true, greyTint: true), sameContent: true).offersPicture)
        XCTAssertTrue(start(&state, key(tint: 7, gray: true, greyTint: true), sameContent: true).offersPicture)
    }

    func testTheFirstPictureOfANameIsHeldThroughNewSizes() {
        var state = shown(key())
        let later = Picture()
        XCTAssertEqual(state.arrive(Picture(), animated: true, holdsFirst: true), .held)
        XCTAssertEqual(state.arrive(later, animated: true, holdsFirst: true), .held)
        _ = start(&state, key("photo", 60), sameContent: true)
        XCTAssertNil(state.letGo())
        XCTAssertEqual(state.arrive(later, animated: true, holdsFirst: true), .held)
        XCTAssertTrue(state.letGo()?.image === later)
        XCTAssertNil(state.letGo())
        XCTAssertEqual(state.arrive(nil, animated: false, holdsFirst: true), .held)
        let missing = state.letGo()
        XCTAssertNotNil(missing)
        XCTAssertNil(missing?.image)
    }

    func testANewNameTintShadeOrBlurIsNotHeld() {
        for next in [key("other"), key(tint: 7), key(gray: true), key(greyTint: true), key(blur: 8)] {
            var state = shown(key())
            _ = start(&state, next, sameContent: true)
            XCTAssertEqual(state.arrive(Picture(), animated: false, holdsFirst: true), .shown(fade: nil), "\(next)")
            XCTAssertEqual(state.arrive(Picture(), animated: false, holdsFirst: true), .held, "\(next)")
        }
    }

    func testAPictureFromAnOlderLayerCountsAsTheFirstAndTakesTheFade() {
        var state = shown(key("one"))
        _ = start(&state, key("two"), crossfade: 0.4)
        XCTAssertEqual(state.takeOver(), 0.4)
        XCTAssertNil(state.takeOver())
        XCTAssertEqual(state.arrive(Picture(), animated: true, holdsFirst: true), .held)
        XCTAssertEqual(state.arrive(Picture(), animated: false, holdsFirst: false), .shown(fade: nil))
    }

    func testAReleasedPictureReturnsBehindItsThumbnail() {
        var state = shown(key())
        let small = Picture()
        XCTAssertTrue(state.canRelease)
        state.release(showing: small)
        XCTAssertTrue(state.released)
        XCTAssertFalse(state.canRelease)
        XCTAssertTrue(state.restore() === small)
        XCTAssertFalse(state.released)
        XCTAssertNil(state.restore())
        state.fadesFromThumbnail = true
        XCTAssertEqual(state.arrive(nil, animated: false, holdsFirst: false), .cleared)
        XCTAssertEqual(state.arrive(Picture(), animated: false, holdsFirst: false), .shown(fade: nil))
        state.fadesFromThumbnail = true
        XCTAssertEqual(state.arrive(Picture(), animated: false, holdsFirst: false), .shown(fade: 0.2))
        XCTAssertEqual(state.arrive(Picture(), animated: false, holdsFirst: false), .shown(fade: nil))
        XCTAssertFalse(State().canRelease)
    }

    func testOnlyANewSizeOfAShownPictureWaits() throws {
        var state = shown(key())
        XCTAssertEqual(state.turn(of: key("photo", 60), hasPicture: true), .waits)
        XCTAssertEqual(state.turn(of: key("photo", 60), hasPicture: false), .waits)
        for next in [key("other", 60), key("photo", 60, scale: 1), key("photo", 60, blur: 8), key("photo", 60, gray: true), key("photo", 0)] {
            XCTAssertEqual(state.turn(of: next, hasPicture: true), .loads, "\(next)")
        }
        XCTAssertEqual(state.turn(of: key("photo", 60, space: try XCTUnwrap(LoomColorSpace(name: LoomColorSpace.sRGB))), hasPicture: true), .loads)
        state.release(showing: nil)
        XCTAssertEqual(state.turn(of: key("photo", 60), hasPicture: false), .loads)
    }

    func testAnEmptyLayerAsksWhatTheOldOneLeft() {
        var state = State()
        XCTAssertEqual(state.turn(of: key(), hasPicture: true), .loads)
        XCTAssertEqual(state.turn(of: key(), hasPicture: false), .dependsOnHandoff)
        state.borrow(key("alias", 60), for: key())
        XCTAssertEqual(state.key, key("alias", 0))
        XCTAssertTrue(state.wait(for: key()))
        XCTAssertEqual(state.postponed?.resized, true)
        XCTAssertEqual(state.turn(of: key("alias"), hasPicture: true), .waits)
    }

    func testAWaitingPictureJoinsOnceAndFollowsTheLastSize() {
        var state = shown(key())
        XCTAssertTrue(state.wait(for: key("photo", 60)))
        XCTAssertFalse(state.wait(for: key("photo", 80)))
        XCTAssertEqual(state.postponed?.key, key("photo", 80))
        state.postponed = (key("photo", 80), resized: false)
        XCTAssertEqual(state.turn(of: key("photo", 80), hasPicture: true), .waits)
        XCTAssertFalse(state.wait(for: key("photo", 80)))
        XCTAssertEqual(state.postponed?.resized, false)
        _ = start(&state, key("photo", 80), sameContent: true)
        XCTAssertNil(state.postponed)
        var fresh = State()
        XCTAssertTrue(fresh.wait(for: key()))
        XCTAssertEqual(fresh.postponed?.resized, false)
    }

    func testAPictureShrinksWhileItCoversTheSizeThatWaits() {
        func shrinks(_ from: LoomSourceImageKey?, _ next: LoomSourceImageKey) -> Bool {
            var state = State()
            state.key = from
            state.postponed = (next, resized: true)
            return state.shrinks
        }
        func plain(_ width: CGFloat, _ height: CGFloat, name: String = "photo", options: LoomImageOptions? = nil) -> LoomSourceImageKey {
            LoomSourceImageKey(name: name, width: width, height: height, scale: 2, options: options)
        }
        XCTAssertTrue(shrinks(plain(80, 80), plain(60, 60)))
        XCTAssertTrue(shrinks(plain(80, 80), plain(40, 40)))
        XCTAssertTrue(shrinks(plain(99, 66), plain(70, 46.5)), "rounded sides keep the shape")
        XCTAssertTrue(shrinks(plain(40, 600), plain(30, 450)))
        XCTAssertFalse(shrinks(plain(40, 600), plain(39.5, 600)), "a tall picture that gets narrower changes its shape")
        XCTAssertFalse(shrinks(plain(600, 40), plain(600, 39.5)), "a wide picture that gets lower changes its shape")
        XCTAssertFalse(shrinks(plain(80, 80), plain(39, 39)), "less than half the size")
        XCTAssertFalse(shrinks(plain(80, 80), plain(81, 81)))
        XCTAssertFalse(shrinks(plain(80, 80), plain(80, 60)), "another shape")
        XCTAssertFalse(shrinks(plain(80, 80), plain(60, 60, name: "other")))
        XCTAssertFalse(shrinks(plain(80, 80, options: LoomImageOptions()), plain(60, 60, options: LoomImageOptions())), "the source bakes corners and blur for one size")
        XCTAssertFalse(shrinks(nil, plain(60, 60)))
        XCTAssertFalse(State().shrinks)
    }
}
