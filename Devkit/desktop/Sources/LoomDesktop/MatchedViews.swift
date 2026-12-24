import Foundation
import LoomCore

struct MatchedViews {
    struct Place {
        let link: ElementLink
        let frame: CGRect
        let radii: Radii
    }

    private struct Noted {
        let id: String
        let place: Place
    }

    private weak var root: Element?
    private var shown: [Noted] = []
    private var before: [Noted] = []
    private var left: [String: Place]?
    private var taken: [ObjectIdentifier: ElementLink] = [:]

    mutating func begin(_ root: Element, leaving: Bool) {
        if !leaving { taken.removeAll() }
        self.root = root
        swap(&shown, &before)
        shown.removeAll(keepingCapacity: true)
        left = nil
    }

    mutating func note(_ e: Element, _ frame: CGRect, _ radii: Radii) {
        shown.append(Noted(id: e.style.matchedGeometry, place: Place(link: e.link, frame: frame, radii: radii)))
    }

    mutating func take(_ id: String) -> Place? {
        guard !id.isEmpty, !before.isEmpty else { return nil }
        if left == nil {
            left = Dictionary(before.filter { !isInside($0.place.link.element) }.map { ($0.id, $0.place) }, uniquingKeysWith: { $1 })
        }
        guard let place = left?.removeValue(forKey: id) else { return nil }
        taken[ObjectIdentifier(place.link)] = place.link
        return place
    }

    func isTaken(_ e: Element) -> Bool { taken[ObjectIdentifier(e.link)] != nil }

    private func isInside(_ e: Element?) -> Bool {
        guard var top = e else { return false }
        while let parent = top.parent { top = parent }
        return top === root
    }
}
