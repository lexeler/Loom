import Foundation

public struct PreviewSheetLayout {
    public struct Pixels: Equatable {
        public let width: Int
        public let height: Int
        public var count: Int { width * height }

        public init(width: Int, height: Int) {
            self.width = width
            self.height = height
        }
    }

    public static let pixelBudget = 16_000_000

    public let width: Int
    public let height: Int
    private let columns: Int
    private let cell: Pixels
    private let tiles: [Pixels]

    public init?(_ tiles: [Pixels]) {
        guard let widest = tiles.map(\.width).max(), let tallest = tiles.map(\.height).max() else { return nil }
        self.tiles = tiles
        columns = tiles.count == 4 ? 2 : min(3, tiles.count)
        cell = Pixels(width: max(290, min(520, widest)), height: min(760, tallest))
        width = columns * (cell.width + 16) + 16
        height = (tiles.count + columns - 1) / columns * (cell.height + 50) + 12
    }

    public func label(_ index: Int) -> CGRect {
        let cellOrigin = origin(index)
        return CGRect(x: cellOrigin.x, y: cellOrigin.top - 31, width: cell.width, height: 18)
    }

    public func picture(_ index: Int) -> CGRect {
        let cellOrigin = origin(index), tile = tiles[index]
        let scale = min(CGFloat(cell.width) / CGFloat(tile.width), CGFloat(cell.height) / CGFloat(tile.height), 1)
        let size = CGSize(width: CGFloat(tile.width) * scale, height: CGFloat(tile.height) * scale)
        return CGRect(x: CGFloat(cellOrigin.x) + (CGFloat(cell.width) - size.width) / 2, y: CGFloat(cellOrigin.top - 40) - size.height, width: size.width, height: size.height)
    }

    public func topDownLabel(_ index: Int) -> CGRect {
        flip(label(index))
    }

    public func topDownPicture(_ index: Int) -> CGRect {
        flip(picture(index))
    }

    private func flip(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: CGFloat(height) - rect.maxY, width: rect.width, height: rect.height)
    }

    private func origin(_ index: Int) -> (x: Int, top: Int) {
        (16 + index % columns * (cell.width + 16), height - index / columns * (cell.height + 50))
    }

    public static func fits(_ size: CGSize, scale: CGFloat, after tiles: [Pixels]) -> Bool {
        let area = size.width * size.height * scale * scale
        return area.isFinite && area > 0 && area <= CGFloat(pixelBudget - tiles.reduce(0) { $0 + $1.count })
    }
}
