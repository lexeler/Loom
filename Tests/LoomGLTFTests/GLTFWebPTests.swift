import Foundation
import LoomWireBytes
import XCTest
@testable import LoomGLTF

final class GLTFWebPTests: XCTestCase {
    private struct Sample {
        let name: String
        let width: Int
        let height: Int
        let checksum: UInt32
        let webp: String
    }

    private let samples = [
        Sample(name: "segmentsAndPartitions", width: 62, height: 29, checksum: 0x26B8AB9A, webp: "UklGRogAAABXRUJQVlA4IHwAAADyAwCdASo+AB0AP5FK5HIjkdHO+jt5BPYAYVmvgA2/oTlj8OMjcu/oABwAABUAAAIAAAIAAAIAAAIAAAIAAP7Vt7bfvDmSSLnfP/yjSM2plNJ+gY3yU2k48ACp+q1IrhainDXKEV1BucOUONYgAAAAAAAAAAAAAAAAAAAA"),
        Sample(name: "strongFilter", width: 48, height: 32, checksum: 0x90FA0CA6, webp: "UklGRkIAAABXRUJQVlA4IDYAAAAQAwCdASowACAAPxF+rmI0rCW0pWKUIglnAMXIDwhVwAAA/uHDf+4P1B/EGNqDU/YZ2zxmUAA="),
        Sample(name: "simpleFilter", width: 35, height: 27, checksum: 0x0AF2D9CB, webp: "UklGRtQAAABXRUJQVlA4IMgAAADyBACdASojABsAPpE6lUeloyIhMBVdVLASCWgAnTKDzbYSgArAhGK9lAuKmWerXNAA/SEah0N3M/Lkx2ORce+vzs3b0a22mVR/62z5fVT+Ra0vwEBFgvlmhhrxnzC2abDdtAawnqagJMe3RLuxfNeI7TspgGw112YA4GvWkyGnNAXoyYRUWHyf2ejy8p2F+d4IP2mDIXWDlA4isk0au0jPl2SbaSVhuMbsn+Qng5MTyXRdBw7wASvETyW65V/x8fYi7L4RXA1EAA=="),
        Sample(name: "sharpFilter", width: 41, height: 23, checksum: 0x6D557FF2, webp: "UklGRtAAAABXRUJQVlA4IMQAAACwBgCdASopABcAPpE8mUkloyIhKrgMAL4SCWgAnTKEfxFK+AAJtvRejLDK8v9ZdjgmVr8GUwInzZNEVGvFWAD9IPY33cZF5y1eFJ1tWD9b6oNP3n/oVv5Fs1NmgMvVLpUM3cXqNCaCRL8iuvnSLnT9gKAgjvRHmnhKVUYB1n7Ste1QQCKCY0h2CdC9jFb5h1fDGQtcQuXKg1Z6bgFiToFusbWfftYuDlszDaYLRo70eCWQ8B5seNjuIS+mqc21hirJeAAA"),
        Sample(name: "horizontalAlpha", width: 5, height: 12, checksum: 0xCDE5EFBE, webp: "UklGRlwAAABXRUJQVlA4WAoAAAAQAAAABAAACwAAQUxQSAsAAAAFDzAzERGiHhH9DwBWUDggKgAAAJIBAJ0BKgUADAAYuH4nsAJ0ugADmAD+575Pj/4hziC2o2v+LYkkHgAAAA=="),
        Sample(name: "verticalAlpha", width: 7, height: 5, checksum: 0x50F35C11, webp: "UklGRowAAABXRUJQVlA4WAoAAAAQAAAABgAABAAAQUxQSBMAAAAJFyAQSPIX22OqiAiNwYjofwgAAFZQOCBSAAAAUAIAnQEqBwAFAADAEiWwAnS6AfgAAzIaz3IAAP7zdzE7jXR3+357+csr/zP8Yv+/eMZ//DX/s3+Rp/wbanvvf/kVdR1ictv8+jW1/+Kd5r0AAA=="),
        Sample(name: "gradientAlpha", width: 2, height: 27, checksum: 0xB070713C, webp: "UklGRpIAAABXRUJQVlA4WAoAAAAQAAAAAQAAGgAAQUxQSCcAAAANYBoAQBos2V16BckSXAORQ2yL1vfTLoiIBL98o7ZuL58Ize4Ub5EAVlA4IEQAAADSAQCdASoCABsAE9hCI5wCdMoR3AG9UAD+2O7/5+Z/un+B+dPAgQLv+/8Ei/VP+bNr/Uejvuv/Nm1/qbz1QOcedGAAAA=="),
        Sample(name: "plainAlpha", width: 1, height: 1, checksum: 0x2144DF1C, webp: "UklGRkwAAABXRUJQVlA4WAoAAAAQAAAAAAAAAAAAQUxQSAIAAAAAAFZQOCAkAAAAcAEAnQEqAQABAAkArCWgAnQBQAAA/uLgtcXNkDDw7ubr0rAA"),
        Sample(name: "allBlockModes", width: 33, height: 31, checksum: 0xABA5F3FD, webp: "UklGRjIBAABXRUJQVlA4ICYBAABQCACdASohAB8APpE+mUkloyIhKqgAsBIJbACnTUE/D+O0QDxgYIB+wHvAfgBlgBCXnbqoQ/fuJ+zxfVLaIaVdufquHPxgSibe9gAA/v72XY6L42qVl1Y/zX6kT4Ff6EnHgMjoMMgyTtgZP6jT+8mMkWZORWODf3/+o6KNzfzzpHVB1W6jnarR4a5agUspngGZ6z2N7z8ymEzbfVbfeQEp4DH+qv0zvP175sL7wb/69EOb8fuDf9yX5/26N2kgObfOtf7OKg9cYsmVgV7S/xz3TtMHx8NXOI9sT50SDHvH67plLhpqE1xtTYEkj2FX7Ge+s48Pxxd6YNa7z1GzCniDvcrV2vByewTBAW3dfNiAIq1FsujmIoIMr6uA44D+GTUuFMeAAAA="),
        Sample(name: "1x3", width: 1, height: 3, checksum: 0x8327DEF2, webp: "UklGRjoAAABXRUJQVlA4IC4AAACQAQCdASoBAAMAAMASJaACdLoAA5gA/v4Hg/+AuncOzn/3ZP/7jP/7ZP/cIAAA"),
        Sample(name: "3x2a", width: 3, height: 2, checksum: 0x381C6C37, webp: "UklGRlYAAABXRUJQVlA4WAoAAAAQAAAAAgAAAQAAQUxQSAcAAAAALH/TLH/TAFZQOCAoAAAAkAEAnQEqAwACAAKAQiWgAnS6AAOYAP71oP/+fmf7p/nfr13XGOzAAA=="),
        Sample(name: "7x6", width: 7, height: 6, checksum: 0x1DED9389, webp: "UklGRlYAAABXRUJQVlA4IEoAAAAwAgCdASoHAAYAAgA0JbACdLoAAwk8emmbgAD+/IiXcWi8Xb9O0GJ81sa+KhZHxBz9Kv/0b5IB/5PkvoGP9nb8dtX8mYfUc8AAAA=="),
        Sample(name: "8x9a", width: 8, height: 9, checksum: 0x89AF0508, webp: "UklGRm4AAABXRUJQVlA4WAoAAAAQAAAABwAACAAAQUxQSBgAAAABMAgAiUImqYQSSiihZDLIAhERt8Yi/gFWUDggMAAAANABAJ0BKggACQAAwBIljAJ0AR/85SoAAP5mzVWNSnwUcfHW2pyh2KUcN0ZULgAAAA=="),
        Sample(name: "9x5", width: 9, height: 5, checksum: 0x835CF636, webp: "UklGRjQAAABXRUJQVlA4ICgAAABwAQCdASoJAAUAAoBCJaACdAFAAAD+9IxBw1GLDdt3/cH6g/iCeAAA"),
        Sample(name: "15x4a", width: 15, height: 4, checksum: 0x9D77F36C, webp: "UklGRoIAAABXRUJQVlA4WAoAAAAQAAAADgAAAwAAQUxQSBgAAAABiQpE9D9AJEBitOL/uSQXRExANjRwfAFWUDggRAAAAPABAJ0BKg8ABAACADQljAJ0AR7mdMj2AAD++JXndqM/8Be3r/t9YIRZNd/2M2/D71Z2j7kionbvTs616BB2YZzxAAAA"),
        Sample(name: "17x3a", width: 17, height: 3, checksum: 0xB538F1B3, webp: "UklGRowAAABXRUJQVlA4WAoAAAAQAAAAEAAAAgAAQUxQSA8AAAABIMi2EZrjIQ9VhYjIe84AVlA4IFYAAACwAwCdASoRAAMAPjEUiEKiISEYBAAgAwSzgF2XgADo1uGVaapnAAD+/x2b0OT9wGJdqaGK0v30W/qpPordYrBs18kpvqXLkNI/8ErquoxxzkVX9gAAAA=="),
        Sample(name: "23x18", width: 23, height: 18, checksum: 0xFD4EAAA7, webp: "UklGRrAAAABXRUJQVlA4IKQAAAAwBQCdASoXABIAPrVOokwnJCMiKAqo4BaJZwDHMdwAeBUrpGcBVnEbLmXmOwYHQAvPHAD+8XrcxcjeKnI+EuRLbkzuLndeaCF6C0PbmyYHSp/Ufhkt/A4Q2Q8vDtF2G7RDtrH6LXGwwnEBLDivwtaCzYwa/kEc2Tm0byX99Xe4oPZ6wgHPWgZK1Jl0GpYPWicmFz+aV4W5bd6qTCDozfFLEXgAAA=="),
        Sample(name: "34x20a", width: 34, height: 20, checksum: 0xFD99E250, webp: "UklGRoQBAABXRUJQVlA4WAoAAAAQAAAAIQAAEwAAQUxQSCoAAAABn2CmbZuvVzz+fEciInL5IOhKAETS/uArRPQ/DUICgv/PRSkiJoCgEwJWUDggNAEAAPAGAJ0BKiIAFAA+kUCaSSWjoqEqqACwEglnAL7HaYOgwz3Dj5cBpn8Isa8+PnNiJaJqzMiO1OD2r+AmmcOMnkAA/umcBFjIw41UKgRxfiZ9BQb8eKphAZ9ltSW24RA03UzQ+PevI8q0M+BvD28KyzpqIIR5qRGDBqquv+zkgIqxylsApAIGCI0upQfNQcXs8YiZMd/jzH/ulnnTsrM2jgLsNZPH4S1KdvJN0VWZRWLyJAs0gVDr8JYWLcGbIw+ZOBE3H1DI8g/edoyYk6yjhAFPWygJXnPLPfH0UPOdEqogKbpk6F5BG2LjOsdPcPDvUznsrJ2tWaPG79uL1laXVyrZlyY02YyQZI8reBfzIYRO7L+qKWsVDtQWTyxGmMj9Ic0/bmbk3MFMMKyuN8mnAoAAAAAA"),
        Sample(name: "palette", width: 19, height: 41, checksum: 0xAF8EC961, webp: "UklGRkgAAABXRUJQVlA4TDsAAAAvEgAKABcgEG1q/kZ3OZdAINHIZX+iBQQCiT9LNLMsMP/Bjw4Ms5G0EiuxPiM5rHf/iP5PQF5U3XkABQA="),
        Sample(name: "largePalette", width: 27, height: 19, checksum: 0x37B83BE9, webp: "UklGRowAAABXRUJQVlA4TH8AAAAvGoAEEJ9hGIAazl4hxXCvBMa4FMgCTHB6oxrUqFLJwEDaNp7mrgoqbv+t3IKQIIVUPYJD8rWhXW1o9/K5uHeUIZQhlOHPUWAbAGCZGLVt2///2C2i//FBTLlUddN2/TBO87Ju+3Fe9/N+/yVAhAlFMyzHC6IkK6qmG6ZlO64HAA=="),
        Sample(name: "predictor", width: 9, height: 36, checksum: 0xB6724945, webp: "UklGRkQAAABXRUJQVlA4TDgAAAAvCMAIELkyRPQ/dhHR/wCRIAgnzf7/YTYbSNsm2+7/lgUCSTT7bkyQbYt7j30P8g0hfAa/9Ab3AA=="),
        Sample(name: "subtractGreen", width: 10, height: 28, checksum: 0x5560DE4E, webp: "UklGRngAAABXRUJQVlA4TGsAAAAvCcAGAM10IaL/AQZtG0k6q/xB7z2RjgGCtm2z7eF96FbQtg3DH3H/FmrbtmEMcEt94/pYXVtd2cvKnpd35niOMUYpJYEEEnDAAQcUUEAfd96eBBhggAEFGECAX6cuwH9O5duz7vF+KMCAAAA="),
        Sample(name: "manyTransforms", width: 48, height: 32, checksum: 0x6405DF3E, webp: "UklGRo4BAABXRUJQVlA4TIEBAAAvL8AHALmM6H/sIqL/AYiNJCmS4pnBfyOZ+b9mtkdqCxy4beNIWkzJtvz53jzraYctApIUBxZo27aNimzyVj3x9ovjOCcnx3Y2DCMtEgB4d3MzmXT6KkKIskuea6LS6Azm/tw8fLCFQCL7wcC5Q2BLAvYa6OsCrRjnMjA2Bd8Q5L8RnDsFNhMwDMx1gSaKcQN9Q/DsE6RlH+A4vlOwzQRhGJibAk2IIjfQ1gX3HkFYInsFx+eCfZsgLhi4NwV1Esa5EHVN8N8tWBZIZC/gLxTwcr9SXOiV8sSlMs1KZZqtFNkDFgrgUplmpTLN7lErAlwq06xU5tkdSkUkXCrTrFQ2sztslGlWKtOsVLazGy4URnqlEOVSKWa32CoMe6UQulSqf3iHjWLDXimELpXpHy4UO9srRUWXSv0P7zEpDvZXik69VBb/8IHbu3tCe3fPaO/uDe3dfaC9u2+0d/fL7d3toL27PbR3d4j27k7Q3t0pt3d3jvbuLtHe3RXau7tGd3cyAA=="),
        Sample(name: "smoothPhoto", width: 17, height: 5, checksum: 0xE6092286, webp: "UklGRvQAAABXRUJQVlA4TOcAAAAvEAABEIEfKET0P85bhFgwGUr+jB3R/3BwEEmSIs3M0f/7V/dCjppsOHDbNpISW5l7Zj+8T09bhhGQxgERtF26e7/nsG0bSYryXP/17o3t+P+vj6fw3f79dnTm/5Z3Kdd8etozsbXVPBkMfiqlhjxL1KSyvD7co5nxmZazbZm2CVFWe5yUNs6uSc0AOkDPHiYTzycm1gT4vXaI6IjNIHJBpkUlqmNRSW7a/MogJ17HNo7q2Djxe7UiHlCVKRVsI0NdAFer5ADGmkVzyKw2WR4dJWyVI02/kuWAFHS5Bkpb3GKe4NwTxDcA"),
        Sample(name: "grayRamp", width: 33, height: 31, checksum: 0x78E59558, webp: "UklGRigCAABXRUJQVlA4TBsCAAAvIIAHAM1cQCGi/5GGjiLJrm3ria/FmP78x6TFJPpQcLxiF1yvWe0XtF2wzOE3kLZtKNv+yB/+j3zDt3zhB77jb7Kf+ZXzPYsGf4GSUD/zFR38BFPKOZu76eo5sZFpnWudJW767OiUfe7t8V0YFDEdot/EKH8hoTmJcPIn6n3gfWzPKv3qWaAGtdV1HWhFOLk027XTSvW11WA00Wlnm4owqWHNM+1awybVGg55uUm1FVW3b8t9h9Kkele+OOTuc2ItZs871Vp2kzgHp30jzv3whRnUAIk4i7teAKeTMU/60eLcQl3bnnQnp97QJY3p2SMX6AV5Q081P+BUO8U2Q/gur5g5Aqqn7V31G/t0XXbPg95Cj0P0oN9HHLd0qWjtmplgzxRFsAOnNHn9QQ+FKDVViPpN9BtXPqFb/bFRi7gNzUkz61sMCrts4XeMqvIeuIrBjQ0SkOjxyq/CXGXaet87B3uWIRIzjfb2fQ4VCDAluPmWLyi2gwTRTAZ6EAlRET1o7gBQu5XOU6nUOK+cyToi5li8KpdVkuR7jnt4TZYDUFPcjnILPiNey3emjYvqdLCwdzzDq8NpK361bgLeQQg2eaqm0L1YdI8HB541CjdzBntB4Tr/c6bQntc8vIXjTRpHenKk7r5NJZO6mOF4XtWj2uFtQNmhvIkcktleDtyjE5sxT8FFBTYUyP2m0bQ9LUvaMG/L0Rxu5Tc+AwA="),
        Sample(name: "bytePaletteWithAlpha", width: 11, height: 4, checksum: 0xA565DE65, webp: "UklGRqIAAABXRUJQVlA4TJYAAAAvCsAAEIegJpIUCeSAC8yhiwwdFPFz0RedDaWRbDX/E3xujGLxVMBQQFIoBpWd2tg2LKMODRglGLlYnVJt6GML+G+iJpIkJT14IRiyfwsvAAVg+EGIxXyb1Oxf2poLHUwfJAJAVO7POudL9SCyI3HLCgHnm1XudfsBf2qFgkaSmu8dHv+OcRDR/y7k6xjBq+vGBYd+dAE="),
        Sample(name: "packedPalette", width: 33, height: 31, checksum: 0xBD7D20BC, webp: "UklGRiIBAABXRUJQVlA4TBUBAAAvIIAHEBaDbCNJPOL78xThZnAF5PE44H98zqZSsqm1hGE2a9BsYtpStbKKUYy1xCZspdgagzZr2qxtlrWxTVsp1ZhlpZXZNoONSVaVzaqNDdus2mZrQo21qmZr21RLa1s2rdFMYW2pGbNtG2u1tBrLsk1a1VIaNLUlahrbTKNpW1mrNmJjSytVkKCtbVVaNlaxhlVrSWyzQqXNtJY1MG0tBW0rpdWsLIpVa1EVU2WDQS1lprTYYmZaNNNqay1FlKZVNENKram1qWRrtVqbWdqIqi2roa2lLWZm2xK1aFvVWmuxsUxmY5ZVNlFFq6a1DTYbW5VqMptmprYFstjEmtqaNm1GahmlFVEJQk3TbDPTZGYCTKkFAA==")
    ]

    private func bytes(_ sample: Sample) throws -> [UInt8] { [UInt8](try XCTUnwrap(Data(base64Encoded: sample.webp))) }

    func testReadsTheSamePixelsAsLibwebp() throws {
        for sample in samples {
            let image = try XCTUnwrap(GLTFWebP.rgba(bytes(sample), maxSourcePixels: sample.width * sample.height), sample.name)
            try image.checkTextureSizes(bytes(sample), named: sample.name)
            XCTAssertEqual([image.width, image.height], [sample.width, sample.height], sample.name)
            XCTAssertEqual(LoomInflater.crc32(image.pixels[...]), sample.checksum, sample.name)
        }
    }

    func testRejectsImagesOverThePixelLimitAndCutFiles() throws {
        for sample in samples {
            let webp = try bytes(sample)
            XCTAssertNil(GLTFWebP.rgba(webp, maxSourcePixels: sample.width * sample.height - 1), sample.name)
            XCTAssertNil(GLTFWebP.rgba(webp, maxSourcePixels: sample.width * sample.height - 1, maxDimension: 1), sample.name)
            for length in webp.indices { XCTAssertNil(GLTFWebP.rgba(Array(webp.prefix(length)), maxSourcePixels: 4096), "\(sample.name) \(length)") }
        }
    }

    func testAFrameThatEndsEarlyIsRejected() throws {
        for sample in samples {
            let webp = try bytes(sample)
            guard let tag = (12..<(webp.count - 8)).first(where: { webp[$0..<($0 + 4)].elementsEqual("VP8 ".utf8) }) else { continue }
            let body = tag + 8, count = GLTFWebP.number(webp, tag + 4, 4), pixels = GLTFWebP.rgba(webp, maxSourcePixels: 4096)?.pixels
            for length in 0..<count {
                var cut = Array(webp.prefix(body + length))
                for (place, size) in [(4, cut.count - 8), (tag + 4, length)] {
                    for index in 0..<4 { cut[place + index] = UInt8(truncatingIfNeeded: size >> (index * 8)) }
                }
                let image = GLTFWebP.rgba(cut, maxSourcePixels: 4096)
                if length < count - 14 { XCTAssertNil(image, "\(sample.name) \(length)") }
                if let image { XCTAssertEqual(image.pixels, pixels, "\(sample.name) \(length)") }
            }
        }
    }

    func testRejectsAContainerLongerThanTheFile() throws {
        var webp = try bytes(samples[1])
        webp[4] += 2
        XCTAssertNil(GLTFWebP.rgba(webp, maxSourcePixels: 4096))
        XCTAssertNotNil(GLTFWebP.rgba(webp + [0, 0], maxSourcePixels: 4096))
    }

    func testReadsADistanceSymbolOutsideTheAlphabetAsLibwebp() throws {
        let webp = [UInt8](try XCTUnwrap(Data(base64Encoded: "UklGRiIAAABXRUJQVlA4TBYAAAAvAwAAEGhCAQrQ/wMgAwAAAAAAAAAA")))
        XCTAssertEqual(GLTFWebP.rgba(webp, maxSourcePixels: 4)?.pixels, Array([[0, 9, 0, 255], [0, 9, 0, 255], [0, 9, 0, 255], [0, 9, 0, 255]].joined()))
    }

    func testRejectsAnimationsAndACanvasOfAnotherSize() throws {
        let sample = try XCTUnwrap(samples.first { $0.name == "verticalAlpha" })
        var webp = try bytes(sample)
        webp[20] |= 2
        XCTAssertNil(GLTFWebP.rgba(webp, maxSourcePixels: 1024))
        webp[20] &= ~2
        XCTAssertNotNil(GLTFWebP.rgba(webp, maxSourcePixels: 1024))
        webp[24] += 1
        XCTAssertNil(GLTFWebP.rgba(webp, maxSourcePixels: 1024))
    }

    func testTheAlphaHintDoesNotChangePixels() throws {
        let sample = try XCTUnwrap(samples.first { $0.name == "predictor" })
        var webp = try bytes(sample)
        webp[24] ^= 0x10
        XCTAssertEqual(LoomInflater.crc32(try XCTUnwrap(GLTFWebP.rgba(webp, maxSourcePixels: 1024)).pixels[...]), sample.checksum)
    }

    func testTheReservedAlphaBitsAreIgnored() throws {
        let sample = try XCTUnwrap(samples.first { $0.name == "verticalAlpha" })
        var webp = try bytes(sample)
        XCTAssertEqual(Array(webp[30..<34]), Array("ALPH".utf8))
        webp[38] |= 0xC0
        XCTAssertEqual(LoomInflater.crc32(try XCTUnwrap(GLTFWebP.rgba(webp, maxSourcePixels: 1024)).pixels[...]), sample.checksum)
        webp[38] |= 0x20
        XCTAssertNil(GLTFWebP.rgba(webp, maxSourcePixels: 1024))
    }

    private func sparseGroups(_ count: Int, side: Int) -> [UInt8] {
        var bits: [Bool] = []
        func put(_ value: Int, _ width: Int) { bits += (0..<width).map { value >> $0 & 1 == 1 } }
        func single(_ symbol: Int) {
            put(1, 1)
            put(0, 1)
            put(1, 1)
            put(symbol, 8)
        }
        put(0x2F, 8)
        put(side - 1, 14)
        put(side - 1, 14)
        put(0, 5)
        put(1, 1)
        put(11, 4)
        put(1, 1)
        put(7, 3)
        put(0, 1)
        for symbol in [(count - 1) & 255, (count - 1) >> 8, 0, 255, 0] { single(symbol) }
        for _ in 0..<(count * 5) { put(1, 4) }
        put(0, 64)
        let body = stride(from: 0, to: bits.count / 8 * 8, by: 8).map { start in (0..<8).reduce(UInt8(0)) { $0 | (bits[start + $1] ? 1 << UInt8($1) : 0) } }
        func size(_ value: Int) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }
        return Array("RIFF".utf8) + size(body.count + 12) + Array("WEBPVP8L".utf8) + size(body.count) + body
    }

    func testReadsAGroupWithALargeNumber() throws {
        for count in [2, 65_536] {
            let image = try XCTUnwrap(GLTFWebP.rgba(sparseGroups(count, side: 1), maxSourcePixels: 1), "\(count)")
            XCTAssertEqual(image.pixels, [0, 0, 0, 0])
        }
    }

    func testDamagedFilesDoNotCrash() throws {
        for sample in samples {
            let webp = try bytes(sample)
            for index in 12..<webp.count {
                for change: UInt8 in [1, 0x10, 0x80, 0xFF] {
                    var damaged = webp
                    damaged[index] ^= change
                    let image = GLTFWebP.rgba(damaged, maxSourcePixels: 4096)
                    XCTAssertEqual(image?.pixels.count, image.map { $0.width * $0.height * 4 }, "\(sample.name) \(index)")
                }
            }
        }
    }

    func testTexturesKeepWebPImages() throws {
        for sample in samples {
            let webp = Data(try bytes(sample))
            let texture = try XCTUnwrap(GLTFTextureDecoder.rgba(webp, maxDimension: 64, maxSourcePixels: 4096), sample.name)
            XCTAssertEqual([texture.width, texture.height], [sample.width, sample.height], sample.name)
            XCTAssertEqual(LoomInflater.crc32([UInt8](texture.pixels)[...]), sample.checksum, sample.name)
        }
    }

    func testTexturesShrinkWebPImages() throws {
        let sample = try XCTUnwrap(samples.first { $0.name == "gradientAlpha" })
        let webp = try bytes(sample)
        let pixels = try XCTUnwrap(GLTFWebP.rgba(webp, maxSourcePixels: 4096)).pixels
        let texture = try XCTUnwrap(GLTFTextureDecoder.rgba(Data(webp), maxDimension: 9, maxSourcePixels: 4096))
        XCTAssertEqual([texture.width, texture.height], [1, 9])
        for (index, value) in texture.pixels.enumerated() {
            let block = stride(from: index / 4 * 24 + index % 4, to: (index / 4 + 1) * 24, by: 4).map { Double(pixels[$0]) }
            XCTAssertEqual(Double(value), block.reduce(0, +) / 6, accuracy: 0.51)
        }
        XCTAssertTrue(stride(from: 3, to: pixels.count, by: 4).contains { (1..<255).contains(pixels[$0]) })
    }
}
