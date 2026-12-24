import Foundation
import Loom3D
import LoomWireBytes
import XCTest
@testable import LoomGLTF

final class GLTFDracoTests: XCTestCase {
    private struct Sample {
        let name: String
        let faces: Int
        let points: Int
        let checksum: UInt32
        let draco: String

        var bytes: [UInt8] { [UInt8](Data(base64Encoded: draco) ?? Data()) }

        func decode(_ bytes: [UInt8]? = nil, maxValues: Int = 1 << 16) throws -> GLTFDraco {
            try GLTFDraco(bytes ?? self.bytes, faces: faces, points: points, maxValues: maxValues)
        }
    }

    private static let name = "KHR_draco_mesh_compression"

    private let samples = [
        Sample(name: "sequential", faces: 24, points: 20, checksum: 0x8D2B50B2, draco: "RFJBQ08CAgEAAAAYFAEABQEFBgEBBgIGBwICBwMHCAMDCAQICQQFCgYKCwYGCwcLDAcHDAgMDQgIDQkNDgkKDwsPEAsLEAwQEQwMEQ0REg0NEg4SEw4BAwICAwEAAQkDAAEACQMAAgEDAgABAQEBKzUDM0UUGxEBEzUTGxEBEzUTEeyKMEkX+9U8O7EeIMx3VkCgAAAAAPwAAAAAAwEACRcBEJkJaSYGfgKeVAWCwB/D/Ai3jq2uB/0c8KZxKB7sZ8yXzL5Wwr1JNw31xxn0a9CrC/8AAAB/AAAAAAEBAQODASESMxEBAyUCAxEBAxEBXyUCAyUCAyUCRxEBAzUDAxEBDzUDJxEBk2kGA90NA0UEGy5fYWm+kMK0Q25ufR657hSAZwhd6356oqGhggAAAAD/AAAACAAAAAAAAAAALlgwvwAAgEAI"),
        Sample(name: "packedIndices", faces: 24, points: 20, checksum: 0x7CC176AA, draco: "RFJBQ08CAgEAAAAYFAEABQEFBgEBBgIGBwICBwMHCAMDCAQICQQFCgYKCwYGCwcLDAcHDAgMDQgIDQkNDgkKDwsPEAsLEAwQEQwMEQ0REg0NEg4SEw4BAgMJAgEAAAkDAAECAgABAQEFgwE1G//zmQkDzRQDaQYLl9rzQdkdo0gw5rEAAAAA/wAAAAABAQAMJzUTzSwFZrF8c4AAACAsAAAIIwAAEBEA+F8YAAX4JgAA8C8AACAlAPDfRgAKkEUAAKAfAADAxwDgf5v+E+BdAABATwAAgDoCwH8TAShAOgAAgJUBAADfBID/bQEAAAAA/wcAAAAAAAAAAAAAzczMPggAAAAAAAAAAC5YML8AAIBACw=="),
        Sample(name: "strip", faces: 24, points: 20, checksum: 0xC787628F, draco: "RFJBQ08CAgEBAAAAFBgAGAIACF/7VKtPVasG/wERAf8AAAMDCQIBAAEJAwABAAkDAAICAwIAAQEBAoACoREDmQH/55kBAQg1C2kOmQGZAf/nmQEDzQQQaBt1kgLDrnDQsG1IzfHfmAAAAAD/AAAAAAMBAAkTNQOZCWkGzSwGgnq2cBOB0Kr6fcK9enm+AF4zP8B3/Oq6cD8R/dyuLsUvhmwN37x5uw24tAP/AAAAfwAAAAABAQAJGzUTzSwFZWF2nID/AJ5+AJ0AgBSAAGiAv6w/8O8PYP0BJEDBJkBAPz/AKUCAFYC/JdDnCgiw+ffHCAjQ+f9j//9J/H4SAAAAAP8AAAAAAAAAAAAAAM3MzD4ICAAAAAAAAAAALlgwvwAAgEAI"),
        Sample(name: "tube", faces: 30, points: 20, checksum: 0xF9ED285F, draco: "RFJBQ08CAgEBAAAAFB4AHgEBHQkBCe+6rkurqrSqCv8BEQH/AAADAwkCAQABCQMAAQAJAwACAgMCAQEBAAkDzSyZCQ9pBjUDBpNKKuXfgP+B/j7ALyIBCQgAAAAAAP8AAAAAAwEACRM1A5kJNQMBMAWkMks6o7Nk0Ss01E1WvlCuzgJlkm9CU36uw22gS80zyK+Px3Oyb4AvQLAP/wAAAH8AAAABAQEACxc1AwNpBs0cmRkGjaFq5vq7/wfIi//+sAD4pygAAHcCCOAeAACiFACAfgCIAAAQJQAA+gEA8B4AAJQDBPQDAECTAACQBwAgowAA8AoAQEQAAGEAAOATAAAAAP8DAAAAAAAAAAAAAM3MzD4ICAAAAAAAAAAALlgwvwAAgEAK"),
        Sample(name: "torus", faces: 40, points: 20, checksum: 0x8E99B5DF, draco: "RFJBQ08CAgEBAAAAFCgCJwUCIggDEAMLf/on1aXWlFJKUQABARD/Al9E/wJfRAMAAAABAAD/AAABAwkCAQACAQEJAwABAwEACQMAAgIBAQEACQMBIJkJDzUDNRMHcDTy6qVMgP8AfgAAoNAXSPwBIgJ/gYD9AQAAAAD/AAAAAAAAAAAAAADNzMw+CAADAQAJFzUDaQZlNgT2v7Gf0Kr6fcK9enm+AF4zP8B3/Oq6cD8R/dyuD809Ms9A1i65/gNW2ttw/wAAAH8AAAAIAQEBAAsDNQMLNQMDNQNpBjUTyRwHtAgu4JF1Tv8DwKd/AOQJAIBOCADgHgAAjf0FGAEAAGYDACgPAABN/gcgXgAA3AIAuAIAGgCAvQAAjP8vQG8A7F+uADgAAOBqAAAAAP8DAAAAAAAAAAAAAC5YML8AAIBACg=="),
        Sample(name: "holes", faces: 56, points: 45, checksum: 0x0D57E536, draco: "RFJBQ08CAgEBAAAALTgCOAsEJSQHJgUiBBwEFP/WvOm3xvo1rbVr+ni6prV2TR8Z/wER/wKzRP8Cs0QD/wAAAAAAAQAAAQAJAwACAgEDCQIBAAIBAQkDAAEDAQEBAQaABNkoHQeVBwN4W3h4B3h4C3gXeDN4L3greAP0Q3jveBN4eP//////S/QlyNQxcnFl/lCLRNXK5PwxrrfNTUFh+HSDI88VdIozp1gU0+c/hQAAAAD/AQAAAAAAAAAAAABTFjK/AADAQAkFAQEACQOJCBERgRKlD20BA20BbQEPVJc+5DwbjstGYZ6Y6Z+e/v4A6zWvoAySKIACis6hAoIysAyFggOOgocikB40DsogAisAAAAGA/4EhwAAAAD/AAAAAAAAAAAAAACamRk/CAYDAQAJD20BB9UnwRYI7vpzi2VygmTQwxlTVRU9VRXRR2XNM89THxSKpHtNd4V4Lvc8g30PJtoS+s+8gPMMUMFxs66QQSWhH/DnfzkP+AA34O8IR9+TjPT03bz1r3uCe0L2pDUJyTr4/wAAAH8AAADkBaj29WeGCA=="),
        Sample(name: "seams", faces: 32, points: 70, checksum: 0xD572DED7, draco: "RFJBQ08CAgEBAAAAGSACIAMACu/T6lOt6lPVqhr/ARFTB/kSUx4pQoH/AsxCA/8AAAABAAEAAAEACQMAAgIBAwkCAQACAQEJAwABAwEBAQAMD5ECkQIhBQc9CikcXQ8Jc8fXu91Jl76F//+/AP7nP3wC0P+KAAAQPQAEsEkAAHAXAACQfQAAeA9AADQC0AEAoHUAAHAcAADXAAsAwGYAAEA/AGwBAID1AAAwBwAA3AEQgEgCAIC2AARcB4BYAAC0BQAAAAD/BwAAAAAAAAAAAAAuWDC/AACAQAsFAQEACQPVAQN9Bc0MEQrsSRKhDhjqZSm+aV8mKxSorCjze1hTwh+Frt7SbICSkklk5bY2QEkuBnN1xI08KuTUD41SHgGSFSttI48LoCSR9qPuxH10BMTDvZ1UOuHb20dlIQkAUIoZKZlEhi6APBLJza0EOMstiUyCN9vZyiSeTAKOHSBtK5PrB3ek8qgQeYQEAAIgAAAACAP4MIUAAAAA/wAAAAAAAAAAAAAAMzMzPwgGAwEACQ+RApECIQU9CoUrB+r6Blz3iYa+/SPyseMV1DDCrhI/L84M8osP09UX7kOsYv5XcTxzyfpZvtdvEf+Jf/gANISgA/8AAAB/AAAA/wKzQQg="),
        Sample(name: "torusSeams", faces: 40, points: 60, checksum: 0xCFFFCA30, draco: "RFJBQ08CAgEBAAAAFCgDJwUCIggDEAMLf/on1aXWlFJKUQABARCACoCF6WnSg8fD9ICACoCF6WnSg8fD9ID/Al9EBAABAP8AAAEBAAIAAAECAgQBAAEBAAkDAAMCAQMJAgEBAgEBCQMAAgMEAQEACQOZCREBCxEBzQx9Jw52IXh4TtMl8LovJ9qngOA5oHlw2qk/HJwTDgA4AQCQdwsAVrLrj3DgqTkWlU9aj9AOAaDKDwAAgPNtGD9/v/qb2/RdiM6V8vYNq7OJTdN+9oUHHBxVvYjOlfL2DavDeL4FwxgOAAMAnRUAAIATEA4TCwZgqT6AKkJkhliP0A4BB/76M3VaD7u5Td+M4Vsw30CfgJvb9M14XgXzDfQJuLlN34zhWzCM51swjOFVMG/fqkBv37A6+wjzEHDgqTmpoA+/VrLrjzl5ufk6err6m9v0zRheBQMWugUaHI9SgASAAwDzgAAAAAAAAPwAAAAEAQEADAM1Aws1AzUDB2kGlRlpFgezf5gU82x6/weAPv0HgHsCAICeACAAfAYAADT2P4D5AwAAZwMAIHoAAGCTAHwAAHgDAEDD/e8/kAAA4F4AACg+AID1/fd/UQDYACCAgAEHkgNcaocMlQRY4MaAA1UDQluADEADQPNlAAAAAP8HAAAAAAAAAAAAAC5YML8AAIBACwUBAQAJAzUDJQJpBmkGvQtVBe0O3Q0X4hD2YSq21RedPkBWEr7q/FfE6q+kfouSAEiA4ZGSuGaT0AbPhwP2jidFbgOgHI9JwMiRkQAlViqSIZpjBQsoxWBlcxQDgWRkkpFUApLDRwIAksaRAIAkK7mNVJonAZFJxGoDcCsxNwAgOaEjAAAAXwbRGzyut1YAAAAA/wAAAAAAAAAAAAAAMzMzPwgGAwEACRNpBmkGmQmZKQbY05YPGYztMi0gRYjsTlZeDb0XETTxz/r2BeTPE+iODc6QVa0+da/GbTIA/wAAAH8AAACaBT7nNJuACA=="),
        Sample(name: "skin", faces: 18, points: 16, checksum: 0x321BAC23, draco: "RFJBQ08CAgEBAAAAEBIDEgIABu/T6lOtGv8BEf8Ca0H/AmtB/wJrQQQBAAACAAD/AAAAAAABBAQEAAUBAQQJBAAGAAEACQMACAIBAQkDAAcDAQEBAQMFATEBAgEHAQIBBAzAcZo21OjbVn6jG4kAAAAABAAAAAAAAD8AAAA/AAAAAAAAAAAAAIA+AABAPwAAAAAAAAAAAAAAPwAAAD8AAAAAAAAAAAAAgD4AAEA/AAAAAAAAAAAAAAAAAACAPwAAAAAAAAAAAAAAAAAAgD8AAAAAAAAAAAAAgD4AAEA/AAAAAAAAAAAAAAA/AAAAPwAAAAAAAAAAAABAPwAAgD4AAAAAAAAAAAAAQD8AAIA+AAAAAAAAAAAAAEA/AACAPgAAAAAAAAAAAAAAPwAAAD8AAAAAAAAAAAAAQD8AAIA+AAAAAAAAAAAAAIA+AABAPwAAAAAAAAAAAAAAAAAAgD8AAAAAAAAAAAAAAAAAAIA/AAAAAAAAAAABAQEADA8BBAMBBAEEBwEUASAGAIi2MT6FVK2qMaxaVUEDwKoVAgAAPAoAAOcCgBoAABwCAABMBwCAZQEAQHcAACDGAIAXAADgMAADAICAAABAOgEAAAAA/wcAAAAAAAAAAAAApcgvvwAAQEALBgMBAAkXAQgBCAEwBAAWEHn6TuBGhSrwAKNsAncTvPL79sBxGD+9S3Y7vc41jqEM/wAAAH8AAAD/AhFBCA=="),
        Sample(name: "metadata", faces: 8, points: 9, checksum: 0x00674812, draco: "RFJBQ08CAgEBAIAAARFxdWFudGl6YXRpb25fYml0cwQMAAAAAAAJCAAIAQAD79Ma/wERAf8AAAEACQMAAAIBAQEADRsdBw/lOAMSvoX////+9f/+z/0A0P8hAgABAL4AAAB8DQAgAQAARBYAAKDaAQAAZB0AAAAA/w8AAAAAAAAAAAAAZCwvvwAAAEAM"),
        Sample(name: "valence", faces: 1058, points: 576, checksum: 0xC6359A9C, draco: "RFJBQ08CAgEBAAACwASiCAGiCBYA/wER/wPUJ0sXAQIEAzk9A8kCA2YkjxcBAgUHyQJxOskCBJhFQIMrAQIFC8EgQR8IwD7o29rqhoHkAwEBBAsBQAEA5AMBAQEBQAEAAAL/AAEAAAABAAkDAAECAQMJAgEAAgQBAQEFCKU+hMgLCAgpLVKdV1tHZy1AfRpxo3Y+O42/ARR4U6Z2vgczp2RPckDqI8aB/w/8n4BZXA0U3wy90S+oUTf3bdyAyAcvVZu9CVhEWmx/c7QoAwLHnNkYv0x1mrqCN9xddxpDLDGRwPL3hzinSCpKQkNqnSgyO9mExRNNEeewYEIMecMyWGR1RdrdI4Fah7BsaP9ZjvPOvxDTuUEAAAAAAAAHAAAAAAAAAAAAAAALMzO/AAC4QQMFAQEBBSDRGQENkQ2dBeUFYxAQswL9VGT7YCDfPFEMZTLVzjQXNo6ptB+ihXQAYSzd+I5vADp8ZTEFSVBhRq5EbFbOGGD6wCBwF/AAAhq28PDuc7R0w/PxryXrokxJQ3tIOIZIheUI/sBxSFUDmrhtloAsM0F2/IbgDBXF3M8hKutUjz3F8XGPSlT/ZGlxQf0jcw2PN88ZDxv/6W44kkmgmQ3WBtM8CWrJ2Q8yx+rKo1ZdgvoLmMzlBlDEhLnZXcqWU4QKPT2HjuUUqFji0XHybR5Icm7CNg7kYjR/4/+D8x77nAnahlOaNmVspErVVO+HxPvT+nRKIyJlvWN07dlmm0RyOdxlxJ6gKulXU2MvcGZf3XRqOITf/Gb+Vi9W2uqJqOwvwOh06CHgxtcAH5JPs4LYyG4ntx3C0wRRWy0kNSfdmzv9+3+B1QAAAAEDDP9UAAAAAB8AAAAAAAAAAAAAADMzE0AF"),
        Sample(name: "valenceHoles", faces: 1176, points: 675, checksum: 0xC7F9CA97, draco: "RFJBQ08CAgEBAAACowWYCQCYCWUf4gHIASbIATzBARzBASfDARXBASPAASjBARW/AT68ARC1ASC1ASC2AQ25AQ+xASCxARGwAQ2zASeoARahATKUATOCATlzK3AhYg1lFVcMWRZRJi0UJ////z//ARF7AQMFA8EfpQMZHIQXOo41BNUbX5nFlldAxhm7rwTdGiLZl4BnAQMFA90YvQOtH70DFpWhgp0UkQif5QvFnc+RKFwWclnfJoKXAQECBQfBCakrmQoZuL2Pa75K3cLfYH19KzsJHlfk1+zAzEpoS+UCAQIFBw0DJTbRBiS6b/xlXm4s3DTo5qrsIoEiRdFkGD/d/9wpyLuaKh41ddKIv5e5AwEBAQFAAQAAAf8AAAEACQMAAAIBAQEBAwgJOXkDcQMPEJ0BRk9M3xtXnTJq0mati/ioB0FqSxXsKc0vo+/NjjtJrbQpaPSIHG4znnXEKWFQRqlDe8/QXCrV6gTPmhqm+AyZi6kdU2OxUxVsERIaOP5ZXkjZGOa8uzFyJ5bVsQinCmXSdWagKHOe+BMltdjuajPCTmnqwub1jHp6Xq1BfO/2CCoYaJS/M/OvocbRgQ/Ivew9YCuK60yVKuDi/S/+fwAAAAAHAAAAAAAAAAAAAAALMzO/AADIQQM="),
        Sample(name: "fewValues", faces: 58, points: 79, checksum: 0x6520E3D8, draco: "RFJBQ08CAgEBAAAATzoAOgkBEQwBFf/zp8/6fXu3P/7o98fb/+uyrmu+Lf8C3UAB/wAAAQAJAwAAAgABAQEC4yClHFkBFQH//////////////////////////////////////////6+BDVEORET//////////////////////////////////////////69xAuUBA0RB04mjZbxZuaBg/eqthRk0qVioSaimz2Z/KZxwgZFfPjSf/UZLGCEMwIPXV7m0DEwnGVFau/LVEYVcbnjIp/bZr50AAAAA//8PAAAAAAAAAAAAAAAAAAAgekQU"),
    ]

    private func sample(_ name: String) throws -> Sample { try XCTUnwrap(samples.first { $0.name == name }) }

    private func file(_ sample: Sample, compressed: Bool = true, uncompressed: Bool = false, required: Bool = true, edit: (inout GLTFWriter) -> Void = { _ in }) throws -> Data {
        let mesh = try sample.decode()
        var writer = GLTFWriter()
        var accessors: [String: Int] = [:]
        var ids: [String: Int] = [:]
        let last = mesh.attributes.map(\.id).max()
        for attribute in mesh.attributes {
            let name = attribute.id == last ? "POSITION" : attribute.components == 2 ? "TEXCOORD_0" : "NORMAL"
            let accessor = GLTFAccessor(view: nil, offset: 0, component: .float, normalized: false, count: sample.points, element: attribute.components == 2 ? .vec2 : .vec3, sparse: nil)
            let values = LoomWireBytes.floats(try mesh.data(of: attribute.id, as: accessor), in: 0..<sample.points * attribute.components * 4)
            accessors[name] = writer.floats(values, type: accessor.element.rawValue)
            ids[name] = attribute.id
        }
        var primitive: [String: Any] = ["attributes": accessors, "indices": writer.uint16(mesh.indices.map(UInt16.init), type: "SCALAR")]
        if compressed {
            if !uncompressed { for index in writer.accessors.indices { writer.accessors[index]["bufferView"] = nil } }
            primitive["extensions"] = [Self.name: ["bufferView": writer.view(Data(sample.bytes)), "attributes": ids] as [String: Any]]
        }
        writer.meshes = [["primitives": [primitive]]]
        writer.nodes = [["mesh": 0]]
        writer.sceneNodes = [0]
        edit(&writer)
        var root = writer.document(bufferURI: "data:application/octet-stream;base64," + writer.bin.base64EncodedString())
        if compressed, required { root["extensionsRequired"] = [Self.name] }
        return try JSONSerialization.data(withJSONObject: root)
    }

    private func checksum(_ mesh: GLTFDraco) -> UInt32 {
        var bytes: [UInt8] = []
        func append(_ value: UInt32) { for shift in [0, 8, 16, 24] as [UInt32] { bytes.append(UInt8(truncatingIfNeeded: value >> shift)) } }
        mesh.indices.forEach { append(UInt32(bitPattern: $0)) }
        for attribute in mesh.attributes {
            for entry in attribute.entries {
                for index in Int(entry) * attribute.components..<(Int(entry) + 1) * attribute.components {
                    switch attribute.values {
                    case let .floats(values): append(values[index].bitPattern)
                    case let .integers(values): append(UInt32(bitPattern: values[index]))
                    }
                }
            }
        }
        return LoomInflater.crc32(bytes[...])
    }

    func testReadsTheSameMeshesAsTheReferenceDecoder() throws {
        for sample in samples { XCTAssertEqual(checksum(try sample.decode()), sample.checksum, sample.name) }
    }

    func testLargeNumbersKeepTheirSign() throws {
        let numbers: [UInt8] = [255, 255, 255, 255, 0, 0, 0, 128, 7, 0, 0, 0]
        func decode(type: UInt8, as component: GLTFComponent) throws -> Data {
            let bytes: [UInt8] = Array("DRACO".utf8) + [2, 2, 1, 0, 0, 0, 1, 3, 1, 0, 1, 2, 1, 1, 4, type, 1, 0, 0, 0] + numbers
            let accessor = GLTFAccessor(view: nil, offset: 0, component: component, normalized: false, count: 3, element: .scalar, sparse: nil)
            return try GLTFDraco(bytes, faces: 1, points: 3, maxValues: 16).data(of: 0, as: accessor)
        }
        XCTAssertEqual(try decode(type: 6, as: .uint), Data(numbers))
        XCTAssertThrowsError(try decode(type: 5, as: .uint))
        XCTAssertEqual(LoomWireBytes.floats(try decode(type: 6, as: .float), in: 0..<12), [4_294_967_295, 2_147_483_648, 7])
        XCTAssertEqual(LoomWireBytes.floats(try decode(type: 5, as: .float), in: 0..<12), [-1, -2_147_483_648, 7])
    }

    func testWholeNumbersFillTheTypeOfTheAccessorOrAreRefused() throws {
        let types: [(component: GLTFComponent, range: ClosedRange<Int>)] = [
            (.byte, -128...127), (.ubyte, 0...255), (.short, -32_768...32_767), (.ushort, 0...65_535), (.uint, 0...4_294_967_295),
        ]
        var written = 0, refused = 0
        for sample in samples {
            for attribute in try sample.decode().attributes {
                guard case let .integers(stored) = attribute.values else { continue }
                let components = attribute.components, element = try XCTUnwrap([GLTFElement.scalar, .vec2, .vec3, .vec4].first { $0.components == components })
                let values = attribute.entries.flatMap { entry in
                    stored[Int(entry) * components..<(Int(entry) + 1) * components].map { attribute.isUnsigned ? Int(UInt32(bitPattern: $0)) : Int($0) }
                }
                for (component, range) in types {
                    let accessor = GLTFAccessor(view: nil, offset: 0, component: component, normalized: false, count: sample.points, element: element, sparse: nil)
                    if values.allSatisfy(range.contains) {
                        let bytes = values.flatMap { value in (0..<component.size).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) } }
                        XCTAssertEqual(try sample.decode().data(of: attribute.id, as: accessor), Data(bytes), "\(sample.name) \(component)")
                        written += 1
                    } else {
                        XCTAssertThrowsError(try sample.decode().data(of: attribute.id, as: accessor), "\(sample.name) \(component)")
                        refused += 1
                    }
                }
            }
        }
        XCTAssertGreaterThan(written, 0)
        XCTAssertGreaterThan(refused, 0)
    }

    private let extremes = Sample(name: "extremes", faces: 1, points: 3, checksum: 0x04B94FFE, draco: "RFJBQ08CAgEBAAAAAwEAAQAAAQf/AQUB/wAAAgAFAwAAAwkCAAEBAv4ABP///////////////4ku1l+MLgcYXHSWjd9tdTc0K7YoE8EY2AUBAAEGCBICBAQBAAAAgAEFnP///2QAAAAAAAAAAAAAAAAAgD8I")

    func testExtremePositionsWrapAroundLikeTheReferenceDecoder() throws {
        let mesh = try extremes.decode()
        guard case let .floats(values)? = mesh.attributes.first(where: { $0.components == 2 })?.values else { return XCTFail("no texture coordinates") }
        XCTAssertEqual(values.count, 6)
        XCTAssertTrue(values.contains(-0.38431376))
        XCTAssertEqual(checksum(mesh), extremes.checksum)
    }

    func testACompressedModelGivesThePayloadOfThePlainOne() throws {
        for name in ["strip", "tube", "torus", "holes", "seams", "valence"] {
            let sample = try sample(name)
            let plain = try GLTFImporter.encodedPayload(from: file(sample, compressed: false))
            XCTAssertEqual(try GLTFImporter.encodedPayload(from: file(sample)), plain, name)
            XCTAssertEqual(try GLTFImporter.encodedPayload(from: file(sample, required: false)), plain, name)
        }
    }

    func testAnAttributeOutsideTheCompressedMeshIsReadAsBefore() throws {
        let sample = try sample("strip")
        func shifted(_ compressed: Bool) throws -> Data {
            try file(sample, compressed: compressed) { writer in
                let shift = writer.floats((0..<sample.points * 3).map { Float($0) * 0.01 }, type: "VEC3")
                guard var primitive = (writer.meshes[0]["primitives"] as? [[String: Any]])?.first else { return }
                primitive["targets"] = [["POSITION": shift]]
                writer.meshes = [["primitives": [primitive], "weights": [1]]]
            }
        }
        XCTAssertEqual(try GLTFImporter.encodedPayload(from: shifted(true)), try GLTFImporter.encodedPayload(from: shifted(false)))
    }

    private func optional(_ sample: Sample, replacing extensionValue: @escaping (inout GLTFWriter, [String: Any]) -> Any) throws -> Data {
        try file(sample, uncompressed: true, required: false) { writer in
            guard var primitive = (writer.meshes[0]["primitives"] as? [[String: Any]])?.first,
                  let old = (primitive["extensions"] as? [String: Any])?[Self.name] as? [String: Any] else { return XCTFail("no compressed part") }
            primitive["extensions"] = [Self.name: extensionValue(&writer, old)]
            writer.meshes = [["primitives": [primitive]]]
        }
    }

    private func checkTheCopyIsRead(_ replacing: @escaping (inout GLTFWriter, [String: Any]) -> Any, line: UInt = #line) throws {
        let sample = try sample("strip")
        let plain = try GLTFImporter.encodedPayload(from: file(sample, compressed: false))
        XCTAssertEqual(try GLTFImporter.encodedPayload(from: optional(sample, replacing: replacing)), plain, line: line)
    }

    func testAnOptionalDamagedMeshLeavesTheCopy() throws {
        let sample = try sample("strip")
        try checkTheCopyIsRead { writer, old in
            old.merging(["bufferView": writer.view(Data(sample.bytes.map { $0 ^ 0x55 }))]) { $1 }
        }
        try checkTheCopyIsRead { writer, old in
            old.merging(["bufferView": writer.view(Data(sample.bytes.prefix(40)))]) { $1 }
        }
    }

    func testAnOptionalMissingMeshLeavesTheCopy() throws {
        try checkTheCopyIsRead { _, old in old.filter { $0.key != "bufferView" } }
        try checkTheCopyIsRead { _, old in old.merging(["bufferView": 999]) { $1 } }
        try checkTheCopyIsRead { _, _ in [String: Any]() }
    }

    func testAnOptionalUnknownMeshLeavesTheCopy() throws {
        let sample = try sample("strip")
        for (index, value) in [(5, UInt8(3)), (7, 0), (8, 9)] {
            try checkTheCopyIsRead { writer, old in
                var bytes = sample.bytes
                bytes[index] = value
                return old.merging(["bufferView": writer.view(Data(bytes))]) { $1 }
            }
        }
        try checkTheCopyIsRead { _, _ in "unknown" }
        try checkTheCopyIsRead { _, old in old.merging(["attributes": ["POSITION": "first"]]) { $1 } }
    }

    func testRejectsAccessorsThatDisagreeWithTheMesh() throws {
        let sample = try sample("strip")
        for (key, value) in [("count", sample.points + 1), ("componentType", 5123)] {
            let data = try file(sample) { writer in writer.accessors[0][key] = value }
            XCTAssertThrowsError(try GLTFImporter.payload(from: data), key)
        }
        XCTAssertThrowsError(try GLTFDraco(sample.bytes, faces: sample.faces + 1, points: sample.points, maxValues: 1 << 16))
        XCTAssertThrowsError(try sample.decode(maxValues: sample.points)) { error in
            guard case GLTFError.limitExceeded = error else { return XCTFail("\(error)") }
        }
    }

    func testRejectsOtherBitstreamsAndPointClouds() throws {
        let sample = try sample("strip")
        for (index, value) in [(5, UInt8(1)), (6, 1), (7, 0)] {
            var bytes = sample.bytes
            bytes[index] = value
            XCTAssertThrowsError(try sample.decode(bytes)) { error in
                guard case GLTFError.unsupported = error else { return XCTFail("\(error)") }
            }
        }
    }

    func testDamagedFilesEndInAnErrorOnASmallStack() throws {
        let samples = samples
        let done = expectation(description: "decoded")
        let thread = Thread {
            Self.checkDamagedFiles(samples)
            done.fulfill()
        }
        thread.stackSize = 2 << 20
        thread.start()
        wait(for: [done], timeout: 120)
    }

    private static func checkDamagedFiles(_ samples: [Sample]) {
        for sample in samples {
            let bytes = sample.bytes
            for length in stride(from: 0, to: bytes.count - 8, by: max(1, bytes.count / 100)) {
                XCTAssertThrowsError(try sample.decode(Array(bytes.prefix(length))), "\(sample.name) \(length)")
            }
            var state: UInt32 = 1
            for _ in 0..<150 {
                var damaged = bytes
                for _ in 0..<3 {
                    state = state &* 1_664_525 &+ 1_013_904_223
                    damaged[Int(state >> 8) % bytes.count] = UInt8(truncatingIfNeeded: state >> 24)
                }
                guard let mesh = try? sample.decode(damaged) else { continue }
                XCTAssertTrue(mesh.indices.count == sample.faces * 3 && mesh.indices.allSatisfy { $0 >= 0 && Int($0) < sample.points }, sample.name)
            }
        }
    }

    func testATinyFileCannotUnpackMoreThanAFinishedModelHolds() throws {
        let faces = 35_000, points = 25_000, extras = 6
        func count(_ value: Int) -> [UInt8] { value < 128 ? [UInt8(value)] : [UInt8(value & 127 | 128)] + count(value >> 7) }
        let zeros: [UInt8] = [1, 1, 1, 1, 64, 1, 0]
        var bytes: [UInt8] = Array("DRACO".utf8) + [2, 2, 1, 0, 0, 0]
        bytes += count(faces) + count(points)
        bytes += [0] + zeros
        bytes += [1, UInt8(extras + 1), 0, 9, 3, 0, 0]
        for id in 1...extras { bytes += [4, 9, 16, 0, UInt8(id)] }
        bytes += Array(repeating: 2, count: extras + 1)
        for _ in 0...extras { bytes += [0xFE, 1] + zeros }
        for id in 0...extras {
            bytes += Array(repeating: 0, count: id == 0 ? 12 : 64)
            bytes += [0, 0, 128, 63, 11]
        }
        XCTAssertLessThan(bytes.count, 600)

        var writer = GLTFWriter()
        writer.accessors = [["componentType": 5126, "count": points, "type": "VEC3"], ["componentType": 5125, "count": faces * 3, "type": "SCALAR"]]
        let compressed: [String: Any] = ["bufferView": writer.view(Data(bytes)), "attributes": ["POSITION": 0]]
        writer.meshes = [["primitives": [["attributes": ["POSITION": 0], "indices": 1, "extensions": [Self.name: compressed]]]]]
        writer.nodes = [["mesh": 0]]
        writer.sceneNodes = [0]
        var root = writer.document(bufferURI: "data:application/octet-stream;base64," + writer.bin.base64EncodedString())
        root["extensionsRequired"] = [Self.name]
        XCTAssertThrowsError(try GLTFImporter.payload(from: JSONSerialization.data(withJSONObject: root), options: .untrusted)) { error in
            guard case GLTFError.limitExceeded = error else { return XCTFail("\(error)") }
        }
    }

    func testPositionsStoredAsNormalsCannotPredictTextureCoordinates() throws {
        var bytes = extremes.bytes
        bytes[38] = 3
        bytes.removeSubrange(67..<79)
        XCTAssertThrowsError(try extremes.decode(bytes)) { error in
            guard case GLTFError.malformed = error else { return XCTFail("\(error)") }
        }
    }

    func testDeeplyNestedMetadataIsRefused() throws {
        let nested: [UInt8] = Array("DRACO".utf8) + [2, 2, 1, 1, 0, 0x80, 0] + (0..<100_000).flatMap { _ in [0, 1, 0] as [UInt8] }
        XCTAssertThrowsError(try GLTFDraco(nested, faces: 1, points: 3, maxValues: 16)) { error in
            guard case GLTFError.limitExceeded = error else { return XCTFail("\(error)") }
        }
    }
}
