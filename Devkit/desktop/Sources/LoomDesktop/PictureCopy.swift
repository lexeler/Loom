import CLoomHost
import LoomCore

final class PictureCopy {
    private struct Living {
        weak var copy: PictureCopy?
    }

    private static var living: [UInt32: [Living]] = [:]
    private static let most = 32

    let picture: UInt32
    let id: UInt32
    private let revision: Int?
    private let session: UInt64
    private(set) var phase: LoomMediaClock.Phase
    var time = 0.0
    var moves = false

    private init(_ id: UInt32, of picture: UInt32, revision: Int?, session: UInt64, phase: LoomMediaClock.Phase) {
        (self.id, self.picture, self.revision, self.session, self.phase) = (id, picture, revision, session, phase)
        Self.living[picture] = (Self.living[picture] ?? []).filter { $0.copy != nil } + [Living(copy: self)]
    }

    deinit {
        if id != picture, session == loom_image_session() { loom_image_close(id) }
    }

    static func show(_ phase: LoomMediaClock.Phase, of picture: UInt32, revision: Int?, in shown: inout PictureCopy?) {
        let session = loom_image_session()
        func fits(_ copy: PictureCopy) -> Bool { copy.picture == picture && copy.revision == revision && copy.session == session }
        if let shown, fits(shown), shown.phase == phase { return }
        let isAlone = isKnownUniquelyReferenced(&shown), last = shown.flatMap { fits($0) ? $0 : nil }
        let others = (living[picture] ?? []).compactMap(\.copy).filter(fits)
        if let same = others.first(where: { $0.phase == phase }) {
            shown = same
        } else if let last, isAlone {
            last.phase = phase
        } else if !others.contains(where: { $0.id == picture }) {
            shown = PictureCopy(picture, of: picture, revision: revision, session: session, phase: phase)
        } else {
            let id = others.count < most ? loom_image_share(last?.id ?? picture, last != nil) : 0
            shown = id == 0 ? others.first { $0.id == picture } : PictureCopy(id, of: picture, revision: revision, session: session, phase: phase)
        }
    }
}
