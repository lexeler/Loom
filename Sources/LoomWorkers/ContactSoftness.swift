@usableFromInline package struct ContactSoftness {
    @usableFromInline package var biasRate: Float
    @usableFromInline package var massScale: Float
    @usableFromInline package var impulseScale: Float

    @inlinable package static var rigid: ContactSoftness { ContactSoftness(biasRate: 0, massScale: 1, impulseScale: 0) }

    @inlinable package init(biasRate: Float, massScale: Float, impulseScale: Float) {
        self.biasRate = biasRate
        self.massScale = massScale
        self.impulseScale = impulseScale
    }

    @inlinable package init(hertz: Float, zeta: Float, h: Float) {
        if hertz == 0 {
            self = .rigid
            return
        }
        let omega = 2 * Float.pi * hertz
        let a1 = 2 * zeta + h * omega
        let a2 = h * omega * a1
        let a3 = 1 / (1 + a2)
        self.init(biasRate: omega / a1, massScale: a2 * a3, impulseScale: a3)
    }
}
