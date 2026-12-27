import Foundation
import LoomCore

struct LoomStepSliderLabels: Equatable {
    enum Titles { case none, caption, steps }

    let titles: Titles
    let images: [String]

    init(titles count: Int, options: [LoomStepOption]) {
        titles = count == 1 ? .caption : count > 1 && count == options.count ? .steps : .none
        images = titles == .steps ? options.map(\.image) : []
    }

    var pictures: [String] { images.filter { !$0.isEmpty } }

    func frames(in geometry: LoomStepSliderGeometry, titles sizes: [CGSize], pictures: [CGSize?]) -> (titles: [CGRect], pictures: [CGRect]) {
        guard titles == .steps else { return (sizes.map { geometry.captionRect(size: $0) }, []) }
        var frames: (titles: [CGRect], pictures: [CGRect]) = ([], [])
        let last = sizes.count - 1
        let end = geometry.titleRects(last, title: sizes[last], image: images[last].isEmpty ? nil : pictures.last.flatMap { $0 } ?? .zero)
        for (index, size) in sizes.enumerated() {
            let picture: CGSize? = images[index].isEmpty ? nil : pictures[frames.pictures.count] ?? .zero
            let room = index == last - 1 && index > 0 ? LoomStepSliderGeometry.titleRoom(after: frames.titles[index - 1], before: end) : nil
            let placed = geometry.titleRects(index, title: size, image: picture, room: room)
            frames.titles.append(placed.title)
            if let image = placed.image { frames.pictures.append(image) }
        }
        return frames
    }
}

struct LoomStepSliderInk<Color: Equatable> {
    private struct Key: Equatable {
        let texts: [UInt64]
        let images: [String]
        let colors: [Color]
        let scale: CGFloat
    }

    private var drawn: Key?

    mutating func changes(texts: [UInt64], images: [String], colors: [Color], scale: CGFloat) -> Bool {
        let next = Key(texts: texts, images: images, colors: colors, scale: scale)
        guard next != drawn else { return false }
        drawn = next
        return true
    }
}
