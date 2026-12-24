@inlinable @inline(__always)
package func fusedProduct(_ a: SIMD4<Float>, _ b: SIMD4<Float>, adding c: SIMD4<Float>) -> SIMD4<Float> {
    #if arch(x86_64) && !DEBUG
    return fusedProductInDouble(a, b, adding: c)
    #else
    return c.addingProduct(a, b)
    #endif
}

@inlinable @inline(__always)
package func fusedProductInDouble(_ a: SIMD4<Float>, _ b: SIMD4<Float>, adding c: SIMD4<Float>) -> SIMD4<Float> {
    let sum = SIMD4<Double>(a) * SIMD4<Double>(b) + SIMD4<Double>(c)
    let low = SIMD4<Float>(sum * 0x1.fffffffffffffp-1), high = SIMD4<Float>(sum * 0x1.0000000000001p0)
    let x = low.x.bitPattern ^ high.x.bitPattern, y = low.y.bitPattern ^ high.y.bitPattern
    let z = low.z.bitPattern ^ high.z.bitPattern, w = low.w.bitPattern ^ high.w.bitPattern
    return x | y | z | w == 0 ? high : fusedProductInCalls(a, b, adding: c)
}

@usableFromInline @inline(never)
func fusedProductInCalls(_ a: SIMD4<Float>, _ b: SIMD4<Float>, adding c: SIMD4<Float>) -> SIMD4<Float> {
    c.addingProduct(a, b)
}
