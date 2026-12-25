import Foundation

struct ChartTooltipBox: Equatable {
    let pixelWidth: Int
    let pixelHeight: Int
    let outline: CGRect

    init?(size: CGSize, scale: CGFloat) {
        pixelWidth = Int(ceil(size.width * scale))
        pixelHeight = Int(ceil(size.height * scale))
        guard pixelWidth > 0, pixelHeight > 0 else { return nil }
        outline = CGRect(x: 0.5, y: 0.5, width: size.width - 1, height: size.height - 1)
    }
}
