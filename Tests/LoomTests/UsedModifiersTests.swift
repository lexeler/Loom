import Foundation
import XCTest
import LoomCompiler
@testable import LoomCore

final class UsedModifiersTests: XCTestCase {
    private static let source = """
    state rows = [1, 2, 3]
    state n = 1
    List {
        for r in rows key r {
            Text("\\(r)").sticky(true)
            HStack {
                Text("\\(n)").contentTransition("numeric")
                Image("a").crossfade(0.2)
                VStack { Text("x") }.contentTransition("fade").opacity(0.5)
            }.zIndex(1).padding(4)
        }
    }
    """

    private func walkedKeys(_ document: Document) -> Set<PropKey> {
        Set(document.nodes.flatMap { $0.props.map(\.key) })
    }

    func testEveryModifierHasTheAnswerOfAWalkOverTheNodes() throws {
        let document = try LoomCompiler.compile(Self.source)
        let walked = walkedKeys(document)
        XCTAssertTrue(walked.isSuperset(of: [.sticky, .contentTransition, .crossfade, .zIndex, .opacity]))
        for key in PropKey.allCases {
            XCTAssertEqual(document.uses(key), walked.contains(key), "\(key)")
            XCTAssertEqual(document.nodes(using: key), Set(document.nodes.indices.filter { document.nodes[$0].prop(key) != nil }.map(Int32.init)), "\(key)")
        }
        XCTAssertTrue(document.uses(.blend, .zIndex))
        XCTAssertFalse(document.uses(.blend, .mask))
        XCTAssertFalse(document.uses())
    }

    func testViewsOfOneDocumentShareOneWalk() throws {
        let document = try LoomCompiler.compile(Self.source)
        XCTAssertEqual(document.usedPropScans, 0)
        let copy = document
        for _ in 0..<3 {
            XCTAssertFalse(document.hasRowPins)
            XCTAssertFalse(copy.hasFlightTargets)
            XCTAssertEqual(copy.contentTransitionNodes.filter { $0 }.count, 2)
            XCTAssertEqual(document.containerTransitionNodes.filter { $0 }.count, 1)
            _ = LoomHeaderPins(copy)
        }
        XCTAssertEqual(document.usedPropScans, 1)
        XCTAssertEqual(copy.usedPropScans, 1)
    }

    func testAChangedDocumentAnswersForItsOwnNodes() throws {
        let old = try LoomCompiler.compile(Self.source)
        XCTAssertFalse(old.uses(.blend))
        XCTAssertEqual(old.contentTransitionNodes.filter { $0 }.count, 2)
        var edited = old
        let text = try XCTUnwrap(edited.nodes.firstIndex { $0.prop(.contentTransition) != nil && $0.kind == .text })
        edited.nodes[text].props = edited.nodes[text].props.filter { $0.key != .contentTransition }
        let blend = try LoomCompiler.compile("Rect().blend(\"multiply\")")
        edited.nodes[text].props += try XCTUnwrap(blend.nodes.first { $0.prop(.blend) != nil }).props.filter { $0.key == .blend }
        XCTAssertTrue(edited.uses(.blend))
        XCTAssertEqual(edited.contentTransitionNodes.filter { $0 }.count, 1)
        XCTAssertFalse(old.uses(.blend))
        XCTAssertEqual(old.contentTransitionNodes.filter { $0 }.count, 2)
        let decoded = try Document(data: edited.encoded())
        XCTAssertEqual(decoded.usedPropScans, 0)
        XCTAssertEqual(walkedKeys(decoded), Set(PropKey.allCases.filter { decoded.uses($0) }))
    }

    func testADocumentBuiltInCodeNeverKeepsAnOldAnswer() throws {
        let blend = try XCTUnwrap(LoomCompiler.compile("Rect().blend(\"multiply\")").nodes.first { $0.prop(.blend) != nil })
        var document = Document(nodes: [Node(kind: .spacer)])
        XCTAssertFalse(document.uses(.blend))
        document.nodes.append(blend)
        XCTAssertTrue(document.uses(.blend))
        XCTAssertEqual(document.nodes(using: .blend), [1])
        document.nodes[1].props.removeAll()
        XCTAssertFalse(document.uses(.blend))
        document.nodes = [blend]
        XCTAssertEqual(document.nodes(using: .blend), [0])
        document.nodes.removeAll()
        XCTAssertFalse(document.uses(.blend))
    }

    func testViewsOnSeveralThreadsGetTheSameAnswers() throws {
        let expected = try LoomCompiler.compile(Self.source)
        let nodes = expected.contentTransitionNodes, sticky = expected.nodes(using: .sticky)
        for _ in 0..<20 {
            let document = try LoomCompiler.compile(Self.source), lock = NSLock()
            var wrong = 0
            DispatchQueue.concurrentPerform(iterations: 32) { _ in
                let right = document.uses(.sticky) && !document.uses(.mask) && document.contentTransitionNodes == nodes && document.nodes(using: .sticky) == sticky
                if !right { lock.lock(); wrong += 1; lock.unlock() }
            }
            XCTAssertEqual(wrong, 0)
            XCTAssertEqual(document.usedPropScans, 1)
        }
    }
}
