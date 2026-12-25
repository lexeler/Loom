import Foundation
import XCTest
import LoomCompiler
import LoomCore
@testable import LoomUI

final class IconCatalogTests: XCTestCase {
    private final class Factory {
        private let lock = NSLock()
        private(set) var vectors: [LoomVector] = []
        let failFirst: Bool

        init(failFirst: Bool = false) { self.failFirst = failFirst }

        func image(_ vector: LoomVector) -> LoomImage? {
            lock.lock()
            defer { lock.unlock() }
            vectors.append(vector)
            return failFirst && vectors.count == 1 ? nil : LoomImage(vector: vector)
        }
    }

    private func vector(nodes: Int = 1) -> LoomVector {
        var content = VectorContent()
        content.width = 16
        content.height = 16
        content.viewBox = [0, 0, 16, 16]
        content.nodes = (0..<nodes).map { index in
            var node = VectorNode()
            node.end = Int32(index + 1)
            return node
        }
        return LoomVector(content)
    }

    func testEncodedCatalogLooksUpNamesAndKeepsSetsDistinct() throws {
        let icon = vector()
        let bytes = try LoomVectorTable.encode([("z.last", icon), ("A-first", icon)])
        let first = try LoomIconCatalog(bytes: bytes)
        let second = LoomIconCatalog(table: first.table)
        XCTAssertNotEqual(first.identity, second.identity)
        XCTAssertTrue(first.table === second.table)
        XCTAssertEqual(first.names, ["A-first", "z.last"])
        XCTAssertTrue(first.contains("A-first"))
        XCTAssertFalse(first.contains("a-first"))
        XCTAssertEqual(first.vector(named: "z.last"), icon)
        XCTAssertNil(first.vector(named: "missing"))
    }

    func testCatalogEnforcesLimitsAndPreservesTableErrors() throws {
        let max = LoomVectorTable.maxIconSetEntries
        let icon = vector()
        let entries = (0..<max).map { (name: "icon\($0)", vector: icon) }
        XCTAssertEqual(try LoomIconCatalog(bytes: LoomVectorTable.encode(entries)).names.count, max)
        let tooMany = try LoomVectorTable.encode(entries + [("one-more", icon)])
        XCTAssertThrowsError(try LoomIconCatalog(bytes: tooMany)) {
            XCTAssertEqual(($0 as? LoomIconCatalog.FormatError)?.description, "more than \(max) icons")
        }
        let limit = LoomVectorTable.maxIconSetBytes
        XCTAssertThrowsError(try LoomIconCatalog(bytes: [UInt8](repeating: 0, count: limit))) {
            XCTAssertTrue($0 is LoomVectorTable.FormatError)
        }
        XCTAssertThrowsError(try LoomIconCatalog(bytes: [UInt8](repeating: 0, count: limit + 1))) {
            XCTAssertEqual(($0 as? LoomIconCatalog.FormatError)?.description, "icon set is larger than \(limit) bytes")
        }
        XCTAssertThrowsError(try LoomIconCatalog(bytes: [])) {
            XCTAssertTrue($0 is LoomVectorTable.FormatError)
        }
    }

    func testSkinChainCompilesToALoadableCatalogOrReportsTheIconLimit() throws {
        let max = LoomVectorTable.maxIconSetEntries
        let square = #"<svg width="16" height="16"><path d="M0 0h16v16H0z"/></svg>"#
        let parent = LoomSkinIcons.Layer(id: "parent", official: true, icons: Dictionary(uniqueKeysWithValues: (0..<max).map { ("icon\($0)", square) }))
        func chain(_ childIcons: [String: String]) -> [LoomSkinIcons.Layer] {
            [parent, LoomSkinIcons.Layer(id: "child", official: false, icons: childIcons)]
        }
        let table = try XCTUnwrap(LoomSkinIcons.compile(chain(["icon0": square, "broken": "<svg"])).table)
        XCTAssertEqual(try LoomIconCatalog(bytes: table).names.count, max)
        XCTAssertThrowsError(try LoomSkinIcons.compile(chain(["one-more": square]))) {
            XCTAssertEqual(($0 as? LoomSkinIcons.Failure)?.description, "Use at most \(max) icons in the skin and its parents together.")
        }
    }

    func testByteInitializerUsesSkinLimitsWithoutChangingSuppliedTables() throws {
        let icon = vector(nodes: VectorLimits.skinIcon.maxNodes + 1)
        let bytes = try LoomVectorTable.encode([("large", icon)])
        let skin = try LoomIconCatalog(bytes: bytes)
        let factory = Factory()
        let images = LoomIconSet(table: skin.table, makeImage: factory.image)
        XCTAssertTrue(skin.contains("large"))
        XCTAssertNil(skin.vector(named: "large"))
        XCTAssertNil(images.image(named: "large"))
        XCTAssertTrue(factory.vectors.isEmpty)
        let supplied = try LoomVectorTable(bytes: bytes, limits: .app)
        XCTAssertEqual(LoomIconCatalog(table: supplied).vector(named: "large"), icon)
    }

    func testImageFailuresAreRetriedAndSuccessfulLookupsAreCachedPerSet() throws {
        let icon = vector()
        let table = try LoomIconCatalog(bytes: LoomVectorTable.encode([("icon", icon), ("alias", icon)])).table
        let factory = Factory(failFirst: true)
        let images = LoomIconSet(table: table, makeImage: factory.image)
        XCTAssertNil(images.image(named: "absent"))
        XCTAssertTrue(factory.vectors.isEmpty)
        XCTAssertNil(images.image(named: "icon"))
        XCTAssertEqual(images.cachedImages, 0)
        let image = try XCTUnwrap(images.image(named: "icon"))
        XCTAssertTrue(factory.vectors.last === table.vector(named: "icon"))
        XCTAssertEqual(image, images.image(named: "icon"))
        XCTAssertEqual(images.cachedImages, 1)
        XCTAssertEqual(factory.vectors.count, 2)
        XCTAssertNotEqual(try XCTUnwrap(images.image(named: "alias")), image)
        XCTAssertEqual(images.cachedImages, 2)
        XCTAssertEqual(factory.vectors.count, 3)
        let other = LoomIconSet(table: table)
        XCTAssertEqual(other.cachedImages, 0)
        XCTAssertNotEqual(try XCTUnwrap(other.image(named: "icon")), image)
    }

    func testConcurrentFirstLookupCreatesOnlyOneImage() throws {
        let table = try LoomIconCatalog(bytes: LoomVectorTable.encode([("icon", vector())])).table
        let factory = Factory()
        let images = LoomIconSet(table: table, makeImage: factory.image)
        DispatchQueue.concurrentPerform(iterations: 64) { _ in
            XCTAssertNotNil(images.image(named: "icon"))
        }
        XCTAssertEqual(factory.vectors.count, 1)
        XCTAssertEqual(images.cachedImages, 1)
    }
}
