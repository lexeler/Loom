import Foundation
import LoomCore

struct LoomSourceImageKey: Hashable {
    let name: String
    var width: CGFloat
    var height: CGFloat
    let scale: CGFloat
    let options: LoomImageOptions?
    var space: LoomColorSpace? = nil
    var tint: UInt64? = nil
    var gray = false
    var greyTint = false

    var hasBakedBlur: Bool { (options?.blur ?? 0) > 0 }

    func resized(to size: CGSize) -> LoomSourceImageKey {
        var key = self
        key.width = size.width
        key.height = size.height
        return key
    }

    func covers(_ other: LoomSourceImageKey) -> Bool {
        options == nil && other.width <= width && other.height <= height && other.width * 2 >= width
            && abs(other.width * height - other.height * width) <= min(width, height)
    }

    func differsOnlyInSize(from other: LoomSourceImageKey) -> Bool {
        self != other && self == other.resized(to: CGSize(width: width, height: height))
    }
}

struct LoomSourceImageState<Image: AnyObject> {
    struct Change {
        fileprivate let key: LoomSourceImageKey
        fileprivate let firstName: String?
        fileprivate let fade: Double
        fileprivate let resamples: Bool
        let keepsPicture: Bool
        let endsFade: Bool
        let offersPicture: Bool
        let clearsWhilePending: Bool
    }

    enum Turn {
        case loads
        case waits
        case dependsOnHandoff
    }

    enum Arrival: Equatable {
        case held
        case cleared
        case shown(fade: Double?)
    }

    struct Held {
        let image: Image?
    }

    static var arrivalFade: Double { 0.2 }

    var key: LoomSourceImageKey?
    var postponed: (key: LoomSourceImageKey, resized: Bool)?
    var fadesFromThumbnail = false
    private(set) var swapFade = 0.0
    private(set) var released = false
    private var firstName: String?
    private var held: Held?
    private var thumbnail: Image?
    private var resamples = false

    var canRelease: Bool { key != nil && !released && swapFade == 0 }

    var shrinks: Bool {
        guard let key, let postponed else { return false }
        return !released && postponed.key.differsOnlyInSize(from: key) && key.covers(postponed.key)
    }

    func turn(of next: LoomSourceImageKey, hasPicture: Bool) -> Turn {
        guard next.space == nil, next.width > 0, next.height > 0 else { return .loads }
        if next == postponed?.key { return .waits }
        if let key { return !released && next.differsOnlyInSize(from: key) ? .waits : .loads }
        return hasPicture ? .loads : .dependsOnHandoff
    }

    mutating func wait(for next: LoomSourceImageKey) -> Bool {
        guard next != postponed?.key else { return false }
        let joins = postponed == nil
        postponed = (next, resized: key != nil)
        return joins
    }

    mutating func borrow(_ older: LoomSourceImageKey, for next: LoomSourceImageKey) {
        firstName = next.name
        key = older.resized(to: .zero)
    }

    func change(to next: LoomSourceImageKey, hasPicture: Bool, sameContent: Bool, crossfade: Double?) -> Change {
        let blurs = next.hasBakedBlur && key?.hasBakedBlur != true
        let resamples = sameContent && !blurs && key?.scale != next.scale
        let sameShade = key.map { $0.gray == next.gray && $0.greyTint == next.greyTint } ?? true
        let sameInk = sameShade && key?.tint == next.tint
        var fade = 0.0
        if !resamples, hasPicture, let crossfade, let key {
            fade = key.name == next.name ? swapFade : sameContent && swapFade == 0 ? 0 : crossfade
        }
        return Change(key: next, firstName: key?.name == next.name && !blurs && sameInk ? firstName : nil, fade: fade, resamples: resamples,
                      keepsPicture: !blurs, endsFade: !sameContent || blurs, offersPicture: sameShade, clearsWhilePending: !sameContent && fade == 0)
    }

    mutating func start(_ change: Change) {
        self = Self()
        key = change.key
        firstName = change.firstName
        swapFade = change.fade
        resamples = change.resamples
    }

    mutating func takeOver() -> Double? {
        firstName = key?.name
        guard swapFade > 0 else { return nil }
        defer { swapFade = 0 }
        return swapFade
    }

    mutating func accept(hasImage: Bool, animated: Bool) -> Bool? {
        guard hasImage || !resamples else { return nil }
        defer { resamples = false }
        return animated && !resamples
    }

    mutating func arrive(_ image: Image?, animated: Bool, holdsFirst: Bool) -> Arrival {
        if holdsFirst, let firstName, firstName == key?.name {
            held = Held(image: image)
            return .held
        }
        defer { fadesFromThumbnail = false }
        guard image != nil else { return .cleared }
        firstName = key?.name
        defer { swapFade = 0 }
        if swapFade > 0 { return .shown(fade: swapFade) }
        return .shown(fade: animated || fadesFromThumbnail ? Self.arrivalFade : nil)
    }

    mutating func letGo() -> Held? {
        defer { held = nil }
        return held
    }

    mutating func release(showing thumbnail: Image?) {
        released = true
        self.thumbnail = thumbnail
    }

    mutating func restore() -> Image? {
        defer { thumbnail = nil }
        released = false
        return thumbnail
    }
}
