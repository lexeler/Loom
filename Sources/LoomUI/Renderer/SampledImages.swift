import CLoomHost
import LoomCore
import LoomGeometry

final class SampledImages {
    private struct Key: Hashable {
        let id: UInt32
        let step: LoomImageSampling.Step
        let lottieTicket: UInt64?
    }

    private struct Picture {
        let id: UInt32
        let lottie: LoomLottieImage?
        private let derived: OwnedDerivedImage?

        var exists: Bool {
            if let lottie { return loom_image_lottie_exists(lottie) }
            return derived?.exists ?? false
        }

        init?(_ pixels: [UInt8], width: Int, registered: LoomLottieImage?) {
            if let registered {
                let id = loom_image_lottie_sample_made(registered, pixels, pixels.count, UInt32(width))
                guard id != 0 else { return nil }
                (self.id, lottie, derived) = (id, LoomLottieImage(id: id, ticket: registered.ticket), nil)
            } else {
                guard let derived = OwnedDerivedImage(pixels, width: UInt32(width)) else { return nil }
                (id, lottie, self.derived) = (derived.id, nil, derived)
            }
        }
    }

    private struct Nearest {
        let width: Int
        let height: Int
        let picture: Picture
        var frame: UInt64
    }

    private static let keptNearest = 2

    private var made: [Key: Picture] = [:]
    private var nearestMade: [UInt32: [Nearest]] = [:]
    private var closing: [Picture] = []
    private var frame: UInt64 = 0
    private var session = loom_image_session()

    private func refreshSession() {
        let current = loom_image_session()
        guard current != session else { return }
        session = current
        made.removeAll()
        nearestMade.removeAll()
        closing.removeAll()
    }

    func beginFrame() {
        refreshSession()
        frame &+= 1
        for (id, entries) in nearestMade where entries.count > Self.keptNearest {
            closing += entries.dropLast(Self.keptNearest).map(\.picture)
            nearestMade[id] = Array(entries.suffix(Self.keptNearest))
        }
        for picture in closing where picture.lottie != nil && picture.exists { loom_image_close(picture.id) }
        closing.removeAll(keepingCapacity: true)
    }

    func discard(_ id: UInt32) {
        for (key, picture) in made where key.id == id {
            if picture.lottie == nil { closing.append(picture) }
            made[key] = nil
        }
        if let nearest = nearestMade.removeValue(forKey: id) {
            for entry in nearest where entry.picture.lottie == nil { closing.append(entry.picture) }
        }
    }

    var keptNearestCount: Int { nearestMade.values.reduce(0) { $0 + $1.count } }

    func keptNearestCount(of id: UInt32) -> Int { nearestMade[id]?.count ?? 0 }

    func picture(_ id: UInt32, _ sampling: LoomImageSampling, shown: CGSize, registered: LoomLottieImage? = nil) -> UInt32 {
        refreshSession()
        guard sampling != .linear, loom_image_frame_count(id) <= 1 else { return id }
        if let registered, registered.id != id || !loom_image_lottie_exists(registered) { return id }
        let width = Int(loom_image_width(id)), height = Int(loom_image_height(id))
        guard width > 0, height > 0, shown.width > 0, shown.height > 0, shown.width.isFinite, shown.height.isFinite else { return id }
        if sampling == .nearest {
            let targetWidth = max(1, Int(shown.width.rounded())), targetHeight = max(1, Int(shown.height.rounded()))
            if targetWidth == width, targetHeight == height { return id }
            if var entries = nearestMade[id], let index = entries.firstIndex(where: {
                $0.width == targetWidth && $0.height == targetHeight && $0.picture.lottie?.ticket == registered?.ticket
            }) {
                var entry = entries.remove(at: index)
                if entry.picture.exists {
                    entry.frame = frame
                    entries.append(entry)
                    nearestMade[id] = entries
                    return entry.picture.id
                }
                nearestMade[id] = entries
            }
            let count = width * height * 4
            var pixels = [UInt8](repeating: 0, count: count)
            if loom_image_copy(id, &pixels, count),
               let picture = LoomImageSampling.nearest(pixels: pixels, width: width, height: height, to: targetWidth, height: targetHeight),
               let sampled = Picture(picture.pixels, width: picture.width, registered: registered) {
                nearestMade[id, default: []].append(Nearest(width: targetWidth, height: targetHeight, picture: sampled, frame: frame))
                evictNearest(of: id)
                return sampled.id
            }
        }
        guard let step = sampling.step(width: width, height: height, shown: shown) else { return id }
        let key = Key(id: id, step: step, lottieTicket: registered?.ticket)
        if let known = made[key] {
            if known.exists { return known.id }
            made[key] = nil
        }
        let count = width * height * 4
        var pixels = [UInt8](repeating: 0, count: count)
        guard loom_image_copy(id, &pixels, count), let picture = LoomImageSampling.apply(step, to: pixels, width: width, height: height) else { return id }
        guard let sampled = Picture(picture.pixels, width: picture.width, registered: registered) else { return id }
        made[key] = sampled
        return sampled.id
    }

    private func evictNearest(of id: UInt32) {
        guard var entries = nearestMade[id], entries.count > Self.keptNearest else { return }
        while entries.count > Self.keptNearest, let oldest = entries.firstIndex(where: { $0.frame != frame }) {
            closing.append(entries.remove(at: oldest).picture)
        }
        nearestMade[id] = entries
    }
}

extension Painter {
    func sampled(_ id: UInt32, _ sampling: LoomImageSampling, _ c: Canvas, _ picture: CGRect, registered: LoomLottieImage? = nil) -> UInt32 {
        let pixels = CGFloat(c.t.magnitude) * scale
        return sampling == .linear ? id : images.samples.picture(id, sampling, shown: CGSize(width: picture.width * pixels, height: picture.height * pixels), registered: registered)
    }
}
