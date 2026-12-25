import Foundation
import LoomModelPayload

enum GLTFFinish {
    static func packed(occlusion: ModelPreviewPayload.Texture?, strength: Float, metalRough: ModelPreviewPayload.Texture?) -> ModelPreviewPayload.Texture? {
        let sources = [occlusion, metalRough].compactMap { $0 }
        guard let width = sources.map(\.width).max(), let height = sources.map(\.height).max() else { return nil }
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        if let occlusion {
            let faded = (0...255).map { UInt8((255 - strength * Float(255 - $0)).rounded()) }
            copy(occlusion, into: &pixels, width: width, height: height, channels: 0..<1) { faded[Int($0)] }
        }
        if let metalRough { copy(metalRough, into: &pixels, width: width, height: height, channels: 1..<3) { $0 } }
        return ModelPreviewPayload.Texture(width: width, height: height, pixels: Data(pixels))
    }

    static func raise(_ normals: inout ModelPreviewPayload.Texture) {
        var pixels = [UInt8](normals.pixels)
        guard stride(from: 2, to: pixels.count, by: 4).allSatisfy({ pixels[$0] == 0 }) else { return }
        for i in stride(from: 0, to: pixels.count - 3, by: 4) {
            let x = Float(pixels[i]) / 127.5 - 1, y = Float(pixels[i + 1]) / 127.5 - 1
            pixels[i + 2] = UInt8(((max(0, 1 - x * x - y * y).squareRoot() + 1) * 127.5).rounded())
        }
        normals = ModelPreviewPayload.Texture(width: normals.width, height: normals.height, pixels: Data(pixels))
    }

    private static func copy(_ source: ModelPreviewPayload.Texture, into pixels: inout [UInt8], width: Int, height: Int, channels: Range<Int>, _ value: (UInt8) -> UInt8) {
        let bytes = [UInt8](source.pixels)
        for y in 0..<height {
            let row = y * source.height / height * source.width
            for x in 0..<width {
                let from = (row + x * source.width / width) * 4, to = (y * width + x) * 4
                for channel in channels { pixels[to + channel] = value(bytes[from + channel]) }
            }
        }
    }
}
