import Foundation

struct SBRDecoder {
    static let slots = 32
    static let history = 8
    static let overhang = 6
    private static let limiterGains: [Float] = [0.70795, 1, 1.41254, 1e10]
    private static let sineReal: [Float] = [1, 0, -1, 0]
    private static let sineImaginary: [Float] = [0, 1, 0, -1]

    private final class Channel {
        var analysis = SBRAnalysis()
        var lowReal = [Float](repeating: 0, count: 40 * 32)
        var lowImaginary = [Float](repeating: 0, count: 40 * 32)
        var highReal = [Float](repeating: 0, count: 38 * 64)
        var highImaginary = [Float](repeating: 0, count: 38 * 64)
        var previousEnvelope: (values: [Int], resolution: Int) = ([], 0)
        var previousNoise: [Int] = []
        var chirp = [Float](repeating: 0, count: 5)
        var previousModes = [Int](repeating: 0, count: 5)
        var previousSines = [Bool](repeating: false, count: 64)
        var endsWithTransient = false
        var noiseIndex = 0
        var sineIndex = 0
    }

    let rate: Int
    let channelCount: Int
    private(set) var header: SBRHeader?
    private(set) var bands: SBRBands?
    private(set) var hasParametricStereo = false
    private var channels: [Channel]
    private var frames: [SBRFrame] = []
    private var parametricBits: SoundBits?

    init(rate: Int, channels: Int) {
        self.rate = rate
        channelCount = channels
        self.channels = (0..<channels).map { _ in Channel() }
    }

    var hasData: Bool { !frames.isEmpty && bands != nil }

    mutating func read(_ payload: SoundBits?, isPair: Bool) throws {
        frames = []
        parametricBits = nil
        guard var bits = payload else { return }
        let isChecked = bits.read(4) == 14
        if isChecked { bits.skip(10) }
        if bits.flag() {
            let next = SBRHeader(&bits)
            guard bits.left >= 0 else { throw LoomAudioPayloadError.truncated }
            if header == nil || !next.hasSameBands(as: header ?? next) || bands == nil {
                bands = try SBRBands(next, rate: rate)
                for index in channels.indices {
                    channels[index].previousEnvelope = ([], 0)
                    channels[index].previousNoise = []
                    channels[index].previousSines = [Bool](repeating: false, count: 64)
                }
            }
            header = next
        }
        guard let header, let bands else { return }
        guard (isPair ? 2 : 1) == channelCount else { throw LoomAudioPayloadError.badFormat }
        var parsed = [SBRFrame](repeating: SBRFrame(), count: channelCount)
        let noiseCount = bands.noise.count - 1
        if bits.flag() { bits.skip(isPair ? 8 : 4) }
        let isCoupled = isPair && bits.flag()
        try parsed[0].readGrid(&bits, amplitudeResolution: header.amplitudeResolution)
        if isPair {
            if isCoupled { parsed[1] = parsed[0] } else { try parsed[1].readGrid(&bits, amplitudeResolution: header.amplitudeResolution) }
        }
        for index in parsed.indices { parsed[index].readDirections(&bits) }
        parsed[0].readInverseModes(&bits, count: noiseCount)
        if isPair {
            if isCoupled { parsed[1].inverseModes = parsed[0].inverseModes } else { parsed[1].readInverseModes(&bits, count: noiseCount) }
        }
        try parsed[0].readEnvelopes(&bits, bands: bands, isBalance: false, previous: channels[0].previousEnvelope)
        if isPair && isCoupled {
            try parsed[0].readNoises(&bits, bands: bands, isBalance: false, previous: channels[0].previousNoise)
            try parsed[1].readEnvelopes(&bits, bands: bands, isBalance: true, previous: channels[1].previousEnvelope)
            try parsed[1].readNoises(&bits, bands: bands, isBalance: true, previous: channels[1].previousNoise)
        } else if isPair {
            try parsed[1].readEnvelopes(&bits, bands: bands, isBalance: false, previous: channels[1].previousEnvelope)
            try parsed[0].readNoises(&bits, bands: bands, isBalance: false, previous: channels[0].previousNoise)
            try parsed[1].readNoises(&bits, bands: bands, isBalance: false, previous: channels[1].previousNoise)
        } else {
            try parsed[0].readNoises(&bits, bands: bands, isBalance: false, previous: channels[0].previousNoise)
        }
        for index in parsed.indices { parsed[index].readHarmonics(&bits, count: bands.high.count - 1) }
        if bits.flag() {
            var size = bits.read(4)
            if size == 15 { size += bits.read(8) }
            var left = size * 8
            guard left <= bits.left else { throw LoomAudioPayloadError.truncated }
            while left > 7 {
                let identifier = bits.read(2)
                left -= 2
                if identifier == 2 && !isPair {
                    parametricBits = bits.limited(left)
                    hasParametricStereo = true
                }
                bits.skip(left)
                left = 0
            }
        }
        guard bits.left >= 0 else { throw LoomAudioPayloadError.truncated }
        for index in parsed.indices {
            channels[index].previousEnvelope = (parsed[index].envelopes.last ?? [], parsed[index].resolutions.last ?? 0)
            channels[index].previousNoise = parsed[index].noises.last ?? []
        }
        try Self.quantities(&parsed, isCoupled: isCoupled)
        frames = parsed
    }

    private static func quantities(_ frames: inout [SBRFrame], isCoupled: Bool) throws {
        for index in frames.indices {
            let divisor: Double = frames[index].amplitudeResolution == 1 ? 1 : 2
            frames[index].envelopeEnergies = frames[index].envelopes.map { $0.map { Float(64 * exp2(min(Double($0) / divisor, 100))) } }
            frames[index].noiseEnergies = frames[index].noises.map { $0.map { Float(exp2(6 - min(max(Double($0), 0), 60))) } }
        }
        guard isCoupled, frames.count == 2 else { return }
        let divisor: Double = frames[0].amplitudeResolution == 1 ? 1 : 2
        for envelope in frames[0].envelopes.indices {
            for band in frames[0].envelopes[envelope].indices {
                let level = Double(frames[0].envelopes[envelope][band]) / divisor + 1
                let balance = Double(frames[1].envelopes[envelope][band]) / divisor
                let total = 64 * exp2(min(level, 100))
                frames[0].envelopeEnergies[envelope][band] = Float(total / (1 + exp2(min(12 - balance, 100))))
                frames[1].envelopeEnergies[envelope][band] = Float(total / (1 + exp2(min(balance - 12, 100))))
            }
        }
        for noise in frames[0].noises.indices {
            for band in frames[0].noises[noise].indices {
                let level = 7 - min(max(Double(frames[0].noises[noise][band]), 0), 60)
                let balance = Double(frames[1].noises[noise][band])
                frames[0].noiseEnergies[noise][band] = Float(exp2(level) / (1 + exp2(min(12 - balance, 100))))
                frames[1].noiseEnergies[noise][band] = Float(exp2(level) / (1 + exp2(min(balance - 12, 100))))
            }
        }
    }

    mutating func decode(_ core: [[Float]], synthesis: inout [SBRSynthesis], output: inout [[Float]]) throws {
        var real = [[Float]](repeating: [Float](repeating: 0, count: Self.slots * 64), count: channelCount)
        var imaginary = real
        for index in 0..<channelCount {
            analyze(index, core[index])
            if hasData, let bands, frames.count == channelCount, let header {
                highBand(index, frames[index], bands, header)
            }
            assemble(index, &real[index], &imaginary[index])
            shift(index)
        }
        for index in 0..<channelCount {
            for slot in 0..<Self.slots {
                synthesis[index].slot(real: real[index], imaginary: imaginary[index], at: slot * 64, bands: 64, into: &output[index])
            }
        }
    }

    private func analyze(_ index: Int, _ samples: [Float]) {
        let channel = channels[index]
        for slot in 0..<Self.slots {
            channel.analysis.slot(samples, at: slot * 32, real: &channel.lowReal, imaginary: &channel.lowImaginary, into: (slot + Self.history) * 32)
        }
    }

    private func assemble(_ index: Int, _ real: inout [Float], _ imaginary: inout [Float]) {
        let channel = channels[index]
        let limit = hasData ? (bands?.crossover ?? 32) : 32
        let top = hasData ? limit + (bands?.count ?? 0) : limit
        for slot in 0..<Self.slots {
            for band in 0..<limit {
                real[slot * 64 + band] = channel.lowReal[(slot + 2) * 32 + band]
                imaginary[slot * 64 + band] = channel.lowImaginary[(slot + 2) * 32 + band]
            }
            for band in limit..<top {
                real[slot * 64 + band] = channel.highReal[slot * 64 + band]
                imaginary[slot * 64 + band] = channel.highImaginary[slot * 64 + band]
            }
        }
    }

    private func shift(_ index: Int) {
        let channel = channels[index]
        for line in 0..<Self.history {
            for band in 0..<32 {
                channel.lowReal[line * 32 + band] = channel.lowReal[(line + Self.slots) * 32 + band]
                channel.lowImaginary[line * 32 + band] = channel.lowImaginary[(line + Self.slots) * 32 + band]
            }
        }
        for slot in 0..<Self.overhang {
            for band in 0..<64 {
                channel.highReal[slot * 64 + band] = channel.highReal[(slot + Self.slots) * 64 + band]
                channel.highImaginary[slot * 64 + band] = channel.highImaginary[(slot + Self.slots) * 64 + band]
            }
        }
        for slot in Self.overhang..<38 {
            for band in 0..<64 {
                channel.highReal[slot * 64 + band] = 0
                channel.highImaginary[slot * 64 + band] = 0
            }
        }
    }

    private func highBand(_ index: Int, _ frame: SBRFrame, _ bands: SBRBands, _ header: SBRHeader) {
        let channel = channels[index]
        var chirp = channel.chirp
        let noiseCount = bands.noise.count - 1
        for band in 0..<noiseCount {
            let mode = frame.inverseModes[band], previous = channel.previousModes[band]
            var target: Float = 0
            switch mode {
            case 1: target = previous == 0 ? 0.6 : 0.75
            case 2: target = 0.9
            case 3: target = 0.98
            default: target = previous == 1 ? 0.6 : 0
            }
            let old = chirp[band]
            let blended: Float = target < old ? target * 0.75 + old * 0.25 : target * 0.90625 + old * 0.09375
            chirp[band] = blended < 0.015625 ? 0 : min(blended, 0.99609375)
            channel.previousModes[band] = mode
        }
        channel.chirp = chirp
        let factors = prediction(channel)
        var generatedReal = [Float](repeating: 0, count: 38 * 64)
        var generatedImaginary = generatedReal
        let first = frame.borders[0] * 2, last = frame.borders[frame.envelopeCount] * 2
        var destination = bands.crossover
        for patch in bands.patches {
            for offset in 0..<patch.count {
                let source = patch.source + offset, band = bands.noiseIndex[destination - bands.crossover]
                let first1 = chirp[band], first2 = first1 * first1
                let (a0r, a0i, a1r, a1i) = factors[source]
                for slot in first..<last {
                    let now = (slot + 2) * 32 + source, one = now - 32, two = now - 64
                    let xr = channel.lowReal[now], xi = channel.lowImaginary[now]
                    let yr = channel.lowReal[one], yi = channel.lowImaginary[one]
                    let zr = channel.lowReal[two], zi = channel.lowImaginary[two]
                    let sum0r = a0r * yr - a0i * yi, sum0i = a0r * yi + a0i * yr
                    let sum1r = a1r * zr - a1i * zi, sum1i = a1r * zi + a1i * zr
                    generatedReal[slot * 64 + destination] = xr + first1 * sum0r + first2 * sum1r
                    generatedImaginary[slot * 64 + destination] = xi + first1 * sum0i + first2 * sum1i
                }
                destination += 1
            }
        }
        adjust(index, frame, bands, header, generatedReal, generatedImaginary)
    }

    private func prediction(_ channel: Channel) -> [(Float, Float, Float, Float)] {
        (0..<32).map { band in
            var p01r = 0.0, p01i = 0.0, p02r = 0.0, p02i = 0.0, p11 = 0.0, p12r = 0.0, p12i = 0.0, p22 = 0.0
            for slot in 0..<38 {
                let xr = Double(channel.lowReal[(slot + 2) * 32 + band]), xi = Double(channel.lowImaginary[(slot + 2) * 32 + band])
                let yr = Double(channel.lowReal[(slot + 1) * 32 + band]), yi = Double(channel.lowImaginary[(slot + 1) * 32 + band])
                let zr = Double(channel.lowReal[slot * 32 + band]), zi = Double(channel.lowImaginary[slot * 32 + band])
                p01r += xr * yr + xi * yi
                p01i += xi * yr - xr * yi
                p02r += xr * zr + xi * zi
                p02i += xi * zr - xr * zi
                p11 += yr * yr + yi * yi
                p12r += yr * zr + yi * zi
                p12i += yi * zr - yr * zi
                p22 += zr * zr + zi * zi
            }
            let squared = p12r * p12r + p12i * p12i
            let denominator = p11 * p22 - squared / (1 + 1e-6)
            var a1r = 0.0, a1i = 0.0, a0r = 0.0, a0i = 0.0
            if denominator != 0 {
                a1r = (p01r * p12r - p01i * p12i - p02r * p11) / denominator
                a1i = (p01r * p12i + p01i * p12r - p02i * p11) / denominator
            }
            if p11 != 0 {
                a0r = -(p01r + a1r * p12r + a1i * p12i) / p11
                a0i = -(p01i + a1i * p12r - a1r * p12i) / p11
            }
            if a0r * a0r + a0i * a0i >= 16 || a1r * a1r + a1i * a1i >= 16 { (a0r, a0i, a1r, a1i) = (0, 0, 0, 0) }
            return (Float(a0r), Float(a0i), Float(a1r), Float(a1i))
        }
    }

    private func adjust(_ index: Int, _ frame: SBRFrame, _ bands: SBRBands, _ header: SBRHeader, _ generatedReal: [Float], _ generatedImaginary: [Float]) {
        let channel = channels[index]
        let count = bands.count, crossover = bands.crossover
        var sines = channel.previousSines
        let previousTransient = channel.endsWithTransient
        for envelope in 0..<frame.envelopeCount {
            let begin = frame.borders[envelope] * 2, end = frame.borders[envelope + 1] * 2
            let resolution = frame.resolutions[envelope]
            let table = resolution == 1 ? bands.high : bands.low
            let bandOf = resolution == 1 ? bands.highIndex : bands.lowIndex
            let isShared = frame.noiseCount > 1 && frame.borders[envelope] >= frame.noiseBorders[1]
            let noiseRow = isShared ? 1 : 0
            let isQuiet = envelope == frame.transient || (envelope == 0 && previousTransient)
            var original = [Float](repeating: 0, count: count)
            var noise = original, current = original
            var isSine = [Bool](repeating: false, count: count)
            for subband in 0..<count {
                original[subband] = frame.envelopeEnergies[envelope][bandOf[subband]]
                noise[subband] = frame.noiseEnergies[noiseRow][bands.noiseIndex[subband]]
            }
            for (band, flag) in frame.harmonics.enumerated() where flag {
                let center = (bands.high[band] + bands.high[band + 1]) / 2 - crossover
                let wasOn = sines[center] || envelope >= frame.transient
                isSine[center] = wasOn
            }
            for band in 0..<(table.count - 1) {
                var sum: Float = 0
                let low = table[band] - crossover, high = table[band + 1] - crossover
                for subband in low..<high {
                    var energy: Float = 0
                    for slot in begin..<end {
                        let place = slot * 64 + crossover + subband
                        energy += generatedReal[place] * generatedReal[place] + generatedImaginary[place] * generatedImaginary[place]
                    }
                    current[subband] = energy / Float(end - begin)
                    sum += current[subband]
                }
                if header.interpolatesFrequency {
                    let mean = sum / Float(high - low)
                    for subband in low..<high { current[subband] = mean }
                }
            }
            var gain = original, noiseAmplitude = original, sineAmplitude = original
            for subband in 0..<count {
                let share = noise[subband] / (1 + noise[subband])
                if isSine[subband] {
                    gain[subband] = (original[subband] * share / (1 + current[subband])).squareRoot()
                    sineAmplitude[subband] = (original[subband] / (1 + noise[subband])).squareRoot()
                    noiseAmplitude[subband] = 0
                } else {
                    gain[subband] = (original[subband] / ((1 + current[subband]) * (1 + noise[subband]))).squareRoot()
                    sineAmplitude[subband] = 0
                    noiseAmplitude[subband] = (original[subband] * share).squareRoot()
                }
            }
            limit(&gain, &noiseAmplitude, &sineAmplitude, original, current, bands, header)
            for slot in begin..<end {
                let sign: Float = crossover.isMultiple(of: 2) ? 1 : -1
                let phase = channel.sineIndex & 3
                for subband in 0..<count {
                    let place = slot * 64 + crossover + subband
                    var real = gain[subband] * generatedReal[place]
                    var imaginary = gain[subband] * generatedImaginary[place]
                    channel.noiseIndex = (channel.noiseIndex + 1) & 511
                    if isSine[subband] {
                        let polarity: Float = subband.isMultiple(of: 2) ? sign : -sign
                        real += sineAmplitude[subband] * Self.sineReal[phase]
                        imaginary += sineAmplitude[subband] * Self.sineImaginary[phase] * polarity
                    } else if !isQuiet {
                        real += noiseAmplitude[subband] * HEAACTables.noiseReal[channel.noiseIndex]
                        imaginary += noiseAmplitude[subband] * HEAACTables.noiseImaginary[channel.noiseIndex]
                    }
                    channel.highReal[place] = real
                    channel.highImaginary[place] = imaginary
                }
                channel.sineIndex += 1
            }
            sines = isSine
        }
        channel.previousSines = sines
        channel.endsWithTransient = frame.transient == frame.envelopeCount
    }

    private func limit(_ gain: inout [Float], _ noise: inout [Float], _ sine: inout [Float], _ original: [Float], _ current: [Float], _ bands: SBRBands, _ header: SBRHeader) {
        let ceiling = Self.limiterGains[header.limiterGains]
        let crossover = bands.crossover
        for band in 0..<(bands.limiter.count - 1) {
            let low = bands.limiter[band] - crossover, high = bands.limiter[band + 1] - crossover
            var wanted: Float = 0, measured: Float = 0
            for subband in low..<high {
                wanted += original[subband]
                measured += current[subband]
            }
            let maximum = ceiling * ((1e-12 + wanted) / (1e-12 + measured)).squareRoot()
            var energy: Float = 0
            for subband in low..<high {
                if gain[subband] > maximum {
                    noise[subband] *= maximum / gain[subband]
                    gain[subband] = maximum
                }
                let noiseEnergy: Float = sine[subband] == 0 ? noise[subband] * noise[subband] : 0
                energy += current[subband] * gain[subband] * gain[subband] + sine[subband] * sine[subband] + noiseEnergy
            }
            let boost = min(((1e-12 + wanted) / (1e-12 + energy)).squareRoot(), 1.584893192)
            for subband in low..<high {
                gain[subband] *= boost
                noise[subband] *= boost
                sine[subband] *= boost
            }
        }
    }
}
