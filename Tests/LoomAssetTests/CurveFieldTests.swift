@testable import LoomCMSVerifierServer
import XCTest

final class CurveFieldTests: XCTestCase {
    private struct Numbers {
        private var state: UInt64 = 0x9e37_79b9_7f4a_7c15
        private let edges: [UInt64] = [0, 1, .max, .max - 1, 0xffff_ffff, 0xffff_ffff_0000_0000, 0xffff_ffff_0000_0001, 1 << 63, 1 << 58 - 1]

        mutating func next() -> UInt64 {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return state
        }

        mutating func words(below prime: [UInt64]) -> [UInt64] {
            while true {
                let isEdge = next() >> 40 % 2 == 0
                var words = prime.map { _ in isEdge ? edges[Int(next() >> 33) % edges.count] : next() }
                if next() >> 40 % 8 == 0 { words = prime.enumerated().map { $0 == 0 ? $1 &- 1 &- next() >> 62 : $1 } }
                if prime.count == 9 { words[8] &= 0x1ff }
                if Modulus.less(words, prime) { return words }
            }
        }
    }

    private func check<Field: CurveField>(_ type: Field.Type, line: UInt = #line) throws {
        var numbers = Numbers()
        let ring = try XCTUnwrap(Modulus(Field.prime), line: line)
        for round in 0..<3_000 {
            let left = numbers.words(below: Field.prime), right = numbers.words(below: Field.prime)
            let a = Field(left), b = Field(right), x = ring.enter(left), y = ring.enter(right)
            XCTAssertEqual(a * b, Field(ring.leave(ring.multiply(x, y))), line: line)
            XCTAssertEqual(a + b, Field(ring.leave(ring.add(x, y))), line: line)
            XCTAssertEqual(a - b, Field(ring.leave(ring.subtract(x, y))), line: line)
            XCTAssertEqual(a.squared, a * a, line: line)
            XCTAssertEqual((a - b) * (a + b), a.squared - b.squared, line: line)
            XCTAssertEqual(a == b, left == right, line: line)
            XCTAssertEqual(a - a, .zero, line: line)
            if round % 100 == 0, a != .zero {
                XCTAssertEqual(a * a.inverse, .one, line: line)
                XCTAssertEqual(Field(ring.inverse(left)), a.inverse, line: line)
            }
        }
    }

    func testFieldsAgreeWithTheGeneralArithmetic() throws {
        try check(P256Field.self)
        try check(P384Field.self)
        try check(P521Field.self)
    }

    func testSignaturesOfOrdinaryAndOfTheSmallestKeys() {
        func bytes(_ text: String) -> [UInt8] {
            let digits = text.compactMap(\.hexDigitValue)
            return stride(from: 0, to: digits.count, by: 2).map { UInt8(digits[$0] * 16 + digits[$0 + 1]) }
        }
        let tests: [(SignatureCurve, digest: String, r: String, s: String, point: String)] = [
            (.p256, "f06313fff9a01fe8419521fe0e979cf32d1634b4b465325278f845f57b3120df",
             "0457888c1a4c0b3e5a4b8daf1160092cbaebf4a81be72df979aaab29a9a3b655",
             "3f0b1682297a55fd4ab72dde27fcdefc8da19dcfdc265f389513c0013387f5a2",
             "04cf5d2cbc178e60eec31b2a9ef2a8f051fefb4e35b8bc4fe1eb1c904e0c4fca9360d3612a985dd63e7eee49c4f962c57b87fff34171f892220fd61b47c76c1570"),
            (.p256, "0000000000000000000000000000000000000000000000000000000000000001",
             "5ecbe4d1a6330a44c8f7ef951d4bf165e6c6b721efada985fb41661bc6e7fd6c",
             "74eea19ae211036c9852a531b46ea5cc8be4909a87971803a4fe659f966e60ea",
             "046b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c2964fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5"),
            (.p384, "d513c4a7ac6815e3bd6cdf3240f5699cc5d592741d3f080e26c1d02cdf90c146",
             "aa87ca22be8b05378eb1c71ef320ad746e1d3b628ba79b9859f741e082542a385502f25dbf55296c3a545e3872760ab7",
             "ff975e683ba10fa6ac15555cd962085e1f6b76cf4f5ee8ad03ef5751d3baba666cc45bdb128ddcd7e8d2d16b6a2db7f8",
             "04077a41d4606ffa1464793c7e5fdc7d98cb9d3910202dcd06bea4f240d3566da6b408bbae5026580d02d7e5c70500c831c995f7ca0b0c42837d0bbe9602a9fc998520b41c85115aa5f7684c0edc111eacc24abd6be4b5d298b65f28600a2f1df1"),
            (.p384, "ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff",
             "aa87ca22be8b05378eb1c71ef320ad746e1d3b628ba79b9859f741e082542a385502f25dbf55296c3a545e3872760ab7",
             "aa87ca22be8b05378eb1c71ef320ad756e1d3b628ba79b9859f741e082542a385502f25dbf55296c3a545e3872760ab6",
             "04aa87ca22be8b05378eb1c71ef320ad746e1d3b628ba79b9859f741e082542a385502f25dbf55296c3a545e3872760ab73617de4a96262c6f5d9e98bf9292dc29f8f41dbd289a147ce9da3113b5f0b8c00a60b1ce1d7e819d7a431d7c90ea0e5f"),
            (.p521, "49811be2d568a1e1d22d547478b160ad649ee26735d0afa09cd88e3c8dd1b607",
             "01a73d352443de29195dd91d6a64b5959479b52a6e5b123d9ab9e5ad7a112d7a8dd1ad3f164a3a4832051da6bd16b59fe21baeb490862c32ea05a5919d2ede37ad7d",
             "0137bf11b6c14a0db31f485f2376e731dc2891b8cf73b0bf33934c8f28b0647e2f441817933aefa02370cfe00646b71e4d886fadbee1f9354b1c549df62dff15ed2f",
             "0400c6858e06b70404e9cd9e3ecb662395b4429c648139053fb521f828af606b4d3dbaa14b5e77efe75928fe1dc127a2ffa8de3348b3c1856a429bf97e7e31c2e5bd66011839296a789a3bc0045c8a5fb42c7d1bd998f54449579b446817afbd17273e662c97ee72995ef42640c550b9013fad0761353c7086a272c24088be94769fd16650"),
            (.p521, "91a3b5d6416a26a713d0dc0658f49161e7fd904c214d476f953f2d8c381b7118",
             "00b1358c5ee7aa2cf44d918cba69f9875b77ed2b4d3c6767f9a3d8713bf8a14c6a372b785a970de7f5df8e736a83a827867313c5f13a53e88b26cc78bdc0e1790ce7",
             "00e3b57cfb1cc5e452042fe4b009febcf754e641cac3fa5dd397dbf47c8ab5e6b2f9e07fd5498ee39d0b3fec67623a6c0e6ad950f2d779f094db2f27819f16ca7ff5",
             "0400433c219024277e7e682fcb288148c282747403279b1ccc06352c6e5505d769be97b3b204da6ef55507aa104a3a35c5af41cf2fa364d60fd967f43e3933ba6d783d00f4bb8cc7f86db26700a7f3eceeeed3f0b5c6b5107c4da97740ab21a29906c42dbbb3e377de9f251f6b93937fa99a3248f4eafcbe95edc0f4f71be356d661f41b02"),
        ]
        for (curve, digest, r, s, point) in tests {
            let digest = bytes(digest), r = bytes(r), s = bytes(s), point = bytes(point)
            func flipped(_ value: [UInt8]) -> [UInt8] { value.dropLast() + [value[value.count - 1] ^ 1] }
            XCTAssertTrue(curve.verify(r: r, s: s, digest: digest, point: point), "\(curve)")
            XCTAssertFalse(curve.verify(r: flipped(r), s: s, digest: digest, point: point), "\(curve)")
            XCTAssertFalse(curve.verify(r: r, s: flipped(s), digest: digest, point: point), "\(curve)")
            XCTAssertFalse(curve.verify(r: r, s: s, digest: flipped(digest), point: point), "\(curve)")
            XCTAssertFalse(curve.verify(r: r, s: s, digest: digest, point: flipped(point)), "\(curve)")
        }
    }
}
