import LoomCore

struct LoomSharedEntrances<Timing: Equatable, Animation> {
    private let make: (LoomEntranceTrack, Timing) -> Animation
    private let sampled: (LoomJoinedFade) -> Animation
    private var shared:
        [(track: LoomEntranceTrack, textFade: Double, timing: Timing, animation: Animation)] = []

    init(
        make: @escaping (LoomEntranceTrack, Timing) -> Animation,
        sampled: @escaping (LoomJoinedFade) -> Animation
    ) {
        self.make = make
        self.sampled = sampled
    }

    mutating func animation(for track: LoomEntranceTrack, textFade: Double, timing: Timing)
        -> Animation
    {
        if let known = shared.first(where: {
            $0.track == track && $0.textFade == textFade && $0.timing == timing
        }) {
            return known.animation
        }
        let made = LoomJoinedFade(track, textFade: textFade).map(sampled) ?? make(track, timing)
        if shared.count == 8 { shared.removeFirst() }
        shared.append((track, textFade, timing, made))
        return made
    }
}

struct LoomMoveTemplate<Origin, Animation, Basic: AnyObject> {
    private let key: String
    private let make: (String, Origin, LoomCurve) -> Animation
    private let reuse: (Basic, Origin) -> Animation
    private var curve: LoomCurve?
    private var shared: Basic?

    init(
        _ key: String,
        make: @escaping (String, Origin, LoomCurve) -> Animation,
        reuse: @escaping (Basic, Origin) -> Animation
    ) {
        self.key = key
        self.make = make
        self.reuse = reuse
    }

    mutating func animation(from: Origin, curve: LoomCurve) -> Animation {
        if let shared, self.curve == curve { return reuse(shared, from) }
        let made = make(key, from, curve)
        self.curve = curve
        shared = made as? Basic
        return made
    }
}
