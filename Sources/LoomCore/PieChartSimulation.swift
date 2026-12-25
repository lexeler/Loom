import Foundation

public enum LoomPieChartSimulation {
    public static let hoverRate: Double = 120
    public static let hoverStep: Double = 0.016 * 8 * 60 / hoverRate
    public static let maxFrames = 512

    public static func easeInOut(_ x: Double) -> Double {
        let x1 = 0.42, y1 = 0.0, x2 = 0.58, y2 = 1.0
        func a(_ a1: Double, _ a2: Double) -> Double { 1 - 3 * a2 + 3 * a1 }
        func b(_ a1: Double, _ a2: Double) -> Double { 3 * a2 - 6 * a1 }
        func c(_ a1: Double) -> Double { 3 * a1 }
        func bezier(_ t: Double, _ a1: Double, _ a2: Double) -> Double { ((a(a1, a2) * t + b(a1, a2)) * t + c(a1)) * t }
        func slope(_ t: Double, _ a1: Double, _ a2: Double) -> Double { 3 * a(a1, a2) * t * t + 2 * b(a1, a2) * t + c(a1) }
        var t = x
        for _ in 0..<4 {
            let s = slope(t, x1, x2)
            if s == 0 { break }
            t -= (bezier(t, x1, x2) - x) / s
        }
        let value = bezier(t, y1, y2)
        return value >= 0.997 ? 1 : value
    }

    public static func simulate(_ sel0: [Double], _ rad0: [Double], selected: Int?, step: Double = hoverStep) -> (selection: [Double], radius: [Double], count: Int) {
        let n = sel0.count
        var sel = sel0, rad = rad0
        var outSel = sel0, outRad = rad0
        var count = 1
        var nextSel = sel, nextRad = rad
        while count < maxFrames {
            var any = false
            for i in 0..<n {
                if i == selected {
                    nextSel[i] = min(sel[i] + step, 1)
                } else {
                    nextSel[i] = sel[i] > 0 ? max(0, sel[i] - step) : 0
                }
                if nextSel[i] > 0 { any = true }
            }
            for i in 0..<n {
                nextRad[i] = any && nextSel[i] == 0 ? min(rad[i] + step, 1) : max(rad[i] - step, 0)
            }
            if nextSel == sel && nextRad == rad { break }
            outSel.append(contentsOf: nextSel)
            outRad.append(contentsOf: nextRad)
            sel = nextSel
            rad = nextRad
            count += 1
        }
        return (outSel, outRad, count)
    }
}
