public enum LoomTexturePixels {
    public static let shaderSideLimit = 2048
    public static let shaderPixelLimit = 1_048_576

    public static func validShaderSize(_ width: Int, _ height: Int) -> Bool {
        (1...shaderSideLimit).contains(width) && (1...shaderSideLimit).contains(height) && width * height <= shaderPixelLimit
    }

    public static func bufferSize(height: Int, bytesPerRow: Int) -> Int? {
        guard height > 0, bytesPerRow > 0 else { return nil }
        let (total, overflow) = height.multipliedReportingOverflow(by: bytesPerRow)
        guard !overflow else { return nil }
        return total
    }

    public static func flipRowsVertically(_ pixels: inout [UInt8], width: Int, height: Int, bytesPerRow: Int, bytesPerPixel: Int = 4) {
        guard width > 0, height > 1, bytesPerPixel > 0 else { return }
        let (rowLength, lenOverflow) = width.multipliedReportingOverflow(by: bytesPerPixel)
        guard !lenOverflow, bytesPerRow >= rowLength else { return }
        guard let total = bufferSize(height: height, bytesPerRow: bytesPerRow), pixels.count >= total else { return }
        var top = 0
        var bottom = height - 1
        while top < bottom {
            let topBase = top * bytesPerRow
            let bottomBase = bottom * bytesPerRow
            for offset in 0 ..< rowLength {
                pixels.swapAt(topBase + offset, bottomBase + offset)
            }
            top += 1
            bottom -= 1
        }
    }
}
