import Foundation
import Loom3D
import LoomGLTF
import XCTest

final class GLTFDracoTests: XCTestCase {
    private static let name = "KHR_draco_mesh_compression"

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
}
