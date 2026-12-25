#if LOOM_CAPTURE
import Foundation
import LoomRenderer

final class CheckPictures {
    static let earliest = 12
    static let spread = 10

    private var due: [String: (frame: Int, picture: UInt32)] = [:]
    private var frame = 0

    func hold(_ images: Images) {
        images.held = { [unowned self, unowned images] name in
            guard case let .bitmap(picture, _)? = images.art(name) else { return false }
            if let arrival = due[name] { return frame < arrival.frame || images.probe(picture).state == 0 }
            due[name] = (frame + Self.earliest + Self.order(name) % Self.spread, picture)
            return true
        }
    }

    func arrive(at index: Int) {
        frame = index
    }

    private static func order(_ name: String) -> Int {
        Int(name.utf8.reduce(UInt64(0x5EED)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 } >> 33)
    }
}
#endif
