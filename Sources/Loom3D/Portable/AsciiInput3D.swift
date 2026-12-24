import Foundation
import LoomSIMD

struct AsciiInput3D {
    var width: Int
    var height: Int
    var cols: Int
    var rows: Int
    var pixels: [UInt8]
    var depth: [Float]
    var info: [SIMD4<UInt8>]
    var config: Ascii3DConfig
    var cellWidth: Int = 6
    var cellHeight: Int = 10
    var time: Float = 0
    var background: UInt32 = 0
    var fogColor: UInt32 = 0
    var sets: [F4] = [F4(1, 0, 0, 1)]
    var tints: [F4] = [.zero]
    var fineLevel: Int = 1
    var fineRects: [F4] = []
}

struct AsciiCell3D {
    private let foreground: SIMD4<UInt8>
    private let background: SIMD4<UInt8>

    init(ink: F3, paper: F3, glyph: Int, mode: Float) {
        foreground = SIMD4(AsciiColor.byte(ink.x), AsciiColor.byte(ink.y), AsciiColor.byte(ink.z), UInt8(clamping: glyph))
        background = SIMD4(AsciiColor.byte(paper.x), AsciiColor.byte(paper.y), AsciiColor.byte(paper.z), mode > 0.75 ? 2 : mode > 0.25 ? 1 : 0)
    }

    var ink: F3 { F3(Float(foreground.x), Float(foreground.y), Float(foreground.z)) / 255 }
    var paper: F3 { F3(Float(background.x), Float(background.y), Float(background.z)) / 255 }
    var glyph: Int { Int(foreground.w) }
    var mode: Float { Float(background.w) * 0.5 }
}
