import CLoomHost
import LoomCore

final class OwnedDerivedImage {
    private let image: LoomDerivedImage
    var id: UInt32 { image.id }
    var exists: Bool { loom_image_derived_exists(image) }

    init?(_ pixels: [UInt8], width: UInt32) {
        let image = loom_image_derived_made(pixels, pixels.count, width)
        guard image.id != 0 else { return nil }
        self.image = image
    }

    deinit { loom_image_close_derived(image) }
}

final class GrayImages {
    private var vectors: [String: LoomVector] = [:]
    private var pictures: [UInt32: OwnedDerivedImage] = [:]

    func vector(_ name: String, _ vector: LoomVector) -> LoomVector {
        if let known = vectors[name] { return known }
        let made = LoomVector(vector.content.recolored(LoomLinearGray.rgba))
        vectors[name] = made
        return made
    }

    func picture(_ id: UInt32) -> UInt32? {
        if let known = pictures[id] {
            if known.exists { return known.id }
            pictures[id] = nil
        }
        let width = Int(loom_image_width(id)), height = Int(loom_image_height(id))
        guard width > 0, height > 0 else { return nil }
        let count = width * height * 4
        var pixels = [UInt8](repeating: 0, count: count)
        guard loom_image_copy(id, &pixels, count), LoomLinearGray.convert(&pixels, width: width, height: height, row: width * 4) else { return nil }
        guard let made = OwnedDerivedImage(pixels, width: UInt32(width)) else { return nil }
        pictures[id] = made
        return made.id
    }

    func discard(_ id: UInt32) -> UInt32? { pictures.removeValue(forKey: id)?.id }

    func discardVectors() { vectors = [:] }
}
