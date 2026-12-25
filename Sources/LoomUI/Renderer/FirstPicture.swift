import CLoomHost
import LoomCore

public final class FirstPicture {
    struct Shade: Equatable {
        let tint: Ink?
        let gray: Bool
        let greyTint: Bool
    }

    public struct Request {
        let first: FirstPicture
        let name: String
        let shade: Shade?

        var hasPicture: Bool { first.held.contains { $0.name == name } }

        func picture(_ next: HostPicture?, turn: Int) -> HostPicture? { first.picture(next, name, shade, turn) }
    }

    private struct Held {
        let name: String
        let shade: Shade
        let picture: HostPicture
        var turn: Int
    }

    let link: ElementLink
    private let session = loom_image_session()
    private var entered = ""
    private var held: [Held] = []

    init(_ e: Element) { link = e.link }

    deinit { held.forEach(close) }

    private func picture(_ next: HostPicture?, _ name: String, _ shade: Shade?, _ turn: Int) -> HostPicture? {
        if shade != nil, name != entered {
            entered = name
            drop { $0.name == name }
        }
        let known = held.firstIndex { $0.name == name }
        if let known, shade == nil || held[known].shade == shade || next.map(Self.isDelivered) != true {
            held[known].turn = turn
            return held[known].picture
        }
        guard let shade, let next, let id = Self.copy(next.id) else { return nil }
        drop { $0.name == name || $0.turn != turn }
        let picture = HostPicture(id: id, scale: next.scale)
        held.append(Held(name: name, shade: shade, picture: picture, turn: turn))
        return picture
    }

    private func drop(_ isDropped: (Held) -> Bool) {
        held.filter(isDropped).forEach(close)
        held.removeAll(where: isDropped)
    }

    private func close(_ held: Held) {
        if session == loom_image_session() { loom_image_close(held.picture.id) }
    }

    private static func isDelivered(_ picture: HostPicture) -> Bool { loom_image_width(picture.id) > 0 }

    private static func copy(_ id: UInt32) -> UInt32? {
        let width = loom_image_width(id), height = loom_image_height(id), count = Int(width) * Int(height) * 4
        guard count > 0 else { return nil }
        var pixels = [UInt8](repeating: 0, count: count)
        guard loom_image_copy(id, &pixels, count) else { return nil }
        for i in stride(from: 0, to: count, by: 4) { pixels.swapAt(i, i + 2) }
        let copy = loom_image_create()
        guard loom_image_show(copy, width, height, pixels, count) else {
            loom_image_close(copy)
            return nil
        }
        return copy
    }
}
