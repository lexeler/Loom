@testable import LoomCompiler
@testable import LoomCore
import XCTest

final class ProgressPaintTests: XCTestCase {
    private static let source = """
    state progress = 0.1
    state messages = []
    VStack(spacing: 4) {
        RadialProgress("fetching", progress: progress).frame(width: 48, height: 48)
        RadialProgress("fetching", progress: progress)
        Progress(value: progress)
        for m in messages key m.id {
            ZStack {
                Rect().frame(height: 60)
                if m.progress < 1 { RadialProgress("fetching", progress: m.progress).frame(width: 30, height: 30) }
            }
        }
    }
    """

    private func frames(_ e: Element) -> [CGRect] { [e.frame] + e.children.flatMap(frames) }

    private func progress(_ e: Element) -> [Double] { (e.kind == .radialProgress ? [e.style.progress ?? 0] : []) + e.children.flatMap(progress) }

    private func messages(_ progress: [Double]) -> Value {
        .list(progress.enumerated().map { .record(["id": .int($0.offset), "progress": .double($0.element)]) })
    }

    func testANewProgressIsPaintedWithoutALayout() throws {
        let document = try LoomCompiler.compile(Self.source)
        let runtime = LoomRuntime(document: document), engine = LayoutEngine(measurer: FixedMeasurer()), size = CGSize(width: 200, height: 400)
        func change(_ body: () -> Void) -> UpdateResult {
            body()
            let result = runtime.flush()
            engine.layout(runtime.root, in: size)
            return result
        }
        _ = change { runtime.set("messages", messages([0.2, 0.4])) }

        let state = change { runtime.set("progress", .double(0.7)) }
        XCTAssertFalse(state.needsLayout)
        XCTAssertEqual(progress(runtime.root), [0.7, 0.7, 0.2, 0.4])

        let row = change { runtime.set("messages", messages([0.2, 0.9])) }
        XCTAssertFalse(row.needsLayout)
        XCTAssertEqual(progress(runtime.root), [0.7, 0.7, 0.2, 0.9])

        let fresh = LoomRuntime(document: document)
        fresh.set("progress", .double(0.7))
        fresh.set("messages", messages([0.2, 0.9]))
        _ = fresh.flush()
        LayoutEngine(measurer: FixedMeasurer()).layout(fresh.root, in: size)
        XCTAssertEqual(frames(runtime.root), frames(fresh.root))

        XCTAssertTrue(change { runtime.set("messages", messages([0.2, 1])) }.needsLayout)
    }
}
