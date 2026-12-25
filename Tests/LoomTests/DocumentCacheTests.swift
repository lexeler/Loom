import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class DocumentCacheTests: XCTestCase {
    static let source = """
    state items = map(range(48), i => ["v": i, "name": "row \\(i)", "on": i % 2 == 0])
    state k = 3
    state title = "Rows"
    func label(item, k) = item.on ? "\\(item.name) on \\(item.v * k + 1)" : "\\(item.name) off"
    func width(item, i, k) = [10 + k, 20 - i % 4][item.v % 3 == 0 ? 0 : 1]
    func fade(item, k) = ["full": 1, "dim": 0.5 + k * 0.01][item.v % 5 == 0 ? "full" : "dim"]
    on bump() { k = k + 1 }
    on rename(t) { title = t }
    VStack(spacing: 2) {
        Text(title).font(size: 15)
        for item, i in items {
            HStack(spacing: 4) {
                Text(label(item, k))
                Rect().frame(width: width(item, i, k), height: 4).opacity(fade(item, k))
            }
        }
    }
    """

    private var savedLimits: (documents: Int, bytes: Int, enabled: Bool)!

    override func setUp() {
        super.setUp()
        savedLimits = (LoomDocumentCache.documentLimit, LoomDocumentCache.byteLimit, LoomDocumentCache.isEnabled)
        LoomDocumentCache.purge()
        LoomDocumentCache.isEnabled = true
    }

    override func tearDown() {
        LoomDocumentCache.purge()
        LoomDocumentCache.documentLimit = savedLimits.documents
        LoomDocumentCache.byteLimit = savedLimits.bytes
        LoomDocumentCache.isEnabled = savedLimits.enabled
        super.tearDown()
    }

    private func document(_ source: String = DocumentCacheTests.source) throws -> Document {
        try Document(data: LoomCompiler.compile(source).encoded())
    }

    private struct Snapshot: Equatable {
        var nodes: [Int32] = []
        var values: [String] = []
        var styles: [Style] = []
        var frames: [CGRect] = []
    }

    private func snapshot(_ runtime: LoomRuntime) -> Snapshot {
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 320, height: 4000))
        var result = Snapshot()
        runtime.root.forEachDescendant {
            _ = $0.alignCode
            result.nodes.append($0.node)
            result.values.append("\($0.values)")
            result.styles.append($0.storedStyle)
            result.frames.append($0.frame)
        }
        return result
    }

    private func run(_ runtime: LoomRuntime, _ steps: [(String, [Value])]) -> [Snapshot] {
        _ = runtime.flush()
        var out = [snapshot(runtime)]
        for (event, args) in steps {
            _ = runtime.handle(event, args)
            _ = runtime.flush()
            out.append(snapshot(runtime))
        }
        return out
    }

    private let steps: [(String, [Value])] = [("bump", []), ("rename", [.string("Renamed")]), ("bump", []), ("bump", [])]

    func testDisablingCacheRejectsAnInFlightPreparation() throws {
        let doc = try document()
        let owner = doc.cacheIdentity
        let pending = LoomPreparedDocument(doc, key: ObjectIdentifier(owner))
        LoomDocumentCache.isEnabled = false
        XCTAssertNil(LoomDocumentCache.registry.register(pending, owner: owner))
        XCTAssertEqual(LoomDocumentCache.statistics.documents, 0)
        XCTAssertEqual(LoomDocumentCache.statistics.bytes, 0)
        LoomDocumentCache.isEnabled = true
        let fresh = try XCTUnwrap(LoomDocumentCache.prepared(doc))
        XCTAssertFalse(fresh === pending)
    }

    func testLaterRuntimesOfADocumentAdoptItsCompiledKernels() throws {
        let doc = try document()
        let first = LoomRuntime(document: doc, trust: .app)
        _ = first.flush()
        XCTAssertEqual(first.adoptedKernels, 0)
        XCTAssertGreaterThan(first.compiledKernelCount, 0)
        let compiled = LoomDocumentCache.statistics
        XCTAssertEqual(compiled.documents, 1)
        XCTAssertGreaterThan(compiled.kernels, 0)
        XCTAssertGreaterThan(compiled.bytes, 0)

        let second = LoomRuntime(document: doc, trust: .app)
        _ = second.flush()
        XCTAssertEqual(second.adoptedKernels, compiled.kernels)
        let after = LoomDocumentCache.statistics
        XCTAssertEqual(after.kernels, compiled.kernels)
        XCTAssertEqual(after.misses, compiled.misses)
        XCTAssertEqual(after.hits - compiled.hits, second.adoptedKernels)
        XCTAssertEqual(after.documents, 1)
    }

    func testAdoptedKernelsGiveTheSameStatesAndOutputAsAnUnsharedRuntime() throws {
        let doc = try document()
        LoomDocumentCache.isEnabled = false
        let reference = run(LoomRuntime(document: doc, trust: .app), steps)
        LoomDocumentCache.isEnabled = true
        let warm = LoomRuntime(document: doc, trust: .app)
        let first = run(warm, steps)
        let adopting = LoomRuntime(document: doc, trust: .app)
        let second = run(adopting, steps)
        XCTAssertGreaterThan(adopting.adoptedKernels, 0)
        XCTAssertEqual(first, reference)
        XCTAssertEqual(second, reference)
        XCTAssertEqual(adopting.slots, warm.slots)
        for trust in [LoomTrust.untrusted, .user] {
            LoomDocumentCache.isEnabled = false
            let plainRuntime = LoomRuntime(document: doc, trust: trust)
            let plain = run(plainRuntime, steps)
            LoomDocumentCache.isEnabled = true
            let sharedRuntime = LoomRuntime(document: doc, trust: trust)
            XCTAssertEqual(run(sharedRuntime, steps), plain, "\(trust)")
            XCTAssertEqual(sharedRuntime.adoptedKernels, 0, "\(trust) runtimes keep the interpreter's warm-up and its step metering")
            XCTAssertEqual(sharedRuntime.stats.evaluations, plainRuntime.stats.evaluations, "\(trust)")
        }
    }

    func testDocumentsCompiledSeparatelyDoNotShare() throws {
        let a = try document()
        let b = try document()
        _ = LoomRuntime(document: a, trust: .app).flush()
        let other = LoomRuntime(document: b, trust: .app)
        _ = other.flush()
        XCTAssertEqual(other.adoptedKernels, 0)
        XCTAssertEqual(LoomDocumentCache.statistics.documents, 2)
    }

    func testAChangedDocumentIsANewEntry() throws {
        let doc = try document()
        _ = LoomRuntime(document: doc, trust: .app).flush()
        var edited = doc
        edited.exprs = try document(DocumentCacheTests.source.replacingOccurrences(of: "item.v * k + 1", with: "item.v * k + 2")).exprs
        let reloaded = LoomRuntime(document: edited, trust: .app)
        _ = reloaded.flush()
        XCTAssertEqual(reloaded.adoptedKernels, 0)
        var texts: [String] = []
        reloaded.root.forEachDescendant { texts.append("\($0.values)") }
        XCTAssertTrue(texts.contains { $0.contains("row 2 on 8") })
        var renamed = doc
        renamed.title = "Other"
        let copy = LoomRuntime(document: renamed, trust: .app)
        _ = copy.flush()
        XCTAssertGreaterThan(copy.adoptedKernels, 0)
    }

    func testReleasedDocumentsLeaveTheCache() throws {
        do {
            let doc = try document()
            _ = LoomRuntime(document: doc, trust: .app).flush()
        }
        XCTAssertEqual(LoomDocumentCache.statistics.documents, 1)
        let kept = try document()
        _ = LoomRuntime(document: kept, trust: .app).flush()
        XCTAssertEqual(LoomDocumentCache.statistics.documents, 1)
    }

    func testTheLeastRecentlyUsedDocumentIsEvicted() throws {
        LoomDocumentCache.documentLimit = 2
        let evictions = LoomDocumentCache.statistics.evictions
        let docs = try (0..<3).map { _ in try document() }
        for doc in docs.prefix(2) { _ = LoomRuntime(document: doc, trust: .app).flush() }
        _ = LoomRuntime(document: docs[0], trust: .app).flush()
        _ = LoomRuntime(document: docs[2], trust: .app).flush()
        let stats = LoomDocumentCache.statistics
        XCTAssertEqual(stats.documents, 2)
        XCTAssertEqual(stats.evictions - evictions, 1)
        let evicted = LoomRuntime(document: docs[1], trust: .app)
        _ = evicted.flush()
        XCTAssertEqual(evicted.adoptedKernels, 0)
        let kept = LoomRuntime(document: docs[2], trust: .app)
        _ = kept.flush()
        XCTAssertGreaterThan(kept.adoptedKernels, 0)
    }

    func testOversizedDocumentRespectsByteLimit() throws {
        let doc = try document()
        for limit in [0, 256] {
            LoomDocumentCache.purge()
            LoomDocumentCache.byteLimit = limit
            let runtime = LoomRuntime(document: doc, trust: .app)
            _ = runtime.flush()
            XCTAssertGreaterThan(runtime.compiledKernelCount, 0)
            XCTAssertLessThanOrEqual(LoomDocumentCache.statistics.bytes, limit)
        }
    }

    func testOversizedDocumentPreservesSmallerEntry() throws {
        LoomDocumentCache.byteLimit = 512
        let small = try document("Rect()")
        let cached = try XCTUnwrap(LoomDocumentCache.prepared(small))
        let runtime = LoomRuntime(document: try document(), trust: .app)
        _ = runtime.flush()
        XCTAssertGreaterThan(runtime.compiledKernelCount, 0)
        XCTAssertTrue(LoomDocumentCache.prepared(small) === cached)
    }

    func testTheByteLimitBoundsTheCache() throws {
        let docs = try (0..<3).map { _ in try document() }
        _ = LoomRuntime(document: docs[0], trust: .app).flush()
        let one = LoomDocumentCache.statistics.bytes
        XCTAssertGreaterThan(one, 0)
        LoomDocumentCache.byteLimit = one
        XCTAssertEqual(LoomDocumentCache.statistics.documents, 1)
        LoomDocumentCache.byteLimit = one - 1
        XCTAssertEqual(LoomDocumentCache.statistics.documents, 0)
        XCTAssertEqual(LoomDocumentCache.statistics.bytes, 0)

        let limit = one + one / 2
        LoomDocumentCache.byteLimit = limit
        for doc in docs { _ = LoomRuntime(document: doc, trust: .app).flush() }
        let stats = LoomDocumentCache.statistics
        XCTAssertLessThanOrEqual(stats.bytes, limit)
        XCTAssertEqual(stats.documents, 1)
        LoomDocumentCache.purge()
        XCTAssertEqual(LoomDocumentCache.statistics.documents, 0)
        XCTAssertEqual(LoomDocumentCache.statistics.bytes, 0)
    }

    private static let loop = """
    state tags = [1, 2, 3, 4]
    state recs = map(range(4), i => ["x": i])
    state out = 0
    on step(from) { var sum = from; for i in range(4) { sum = sum + tags[i]; recs[i] = ["x": recs[i].x + 1] }; out = sum }
    on count(n) { var k = 0; for i in range(n) { k += 1; recs[i % 4] = ["x": k] }; out = k }
    Text(str(out))
    """

    private func view(_ document: Document, _ state: [String: Value] = [:], interpreted: Bool = false) -> LoomRuntime {
        let runtime = LoomRuntime(document: document, initialState: state, trust: .app)
        runtime.compiledTiers = !interpreted
        _ = runtime.flush()
        return runtime
    }

    private func expected(_ calls: [(String, Value)], _ state: [String: Value] = [:]) throws -> [String] {
        texts(view(try document(DocumentCacheTests.loop), state, interpreted: true), calls)
    }

    private func texts(_ runtime: LoomRuntime, _ calls: [(String, Value)]) -> [String] {
        calls.map { name, value in
            runtime.handle(name, [value])
            return runtime.slots.map { "\($0)" }.joined(separator: " ")
        }
    }

    private func warmed(_ state: [String: Value] = [:]) throws -> Document {
        let doc = try document(DocumentCacheTests.loop)
        let first = view(doc, state)
        _ = texts(first, DocumentCacheTests.calls)
        XCTAssertEqual(first.loopKernels.count, 1)
        return doc
    }

    private static let calls = [(String, Value)](repeating: ("step", .int(1)), count: 12)

    private static let odd: [String: Value] = ["tags": [1, "a", 2.5, .null]]

    private func guesses(_ runtime: LoomRuntime) -> Bool? {
        runtime.loopKernels.values.first.map { $0.homes.contains(where: \.scalar) }
    }

    func testALaterViewTakesTheLoopKernelsOfAnEarlierOne() throws {
        let doc = try warmed()
        let misses = LoomDocumentCache.statistics.misses
        let later = view(doc)
        XCTAssertEqual(texts(later, Array(DocumentCacheTests.calls.prefix(1))), try expected(Array(DocumentCacheTests.calls.prefix(1))))
        XCTAssertEqual(later.loopKernels.count, 1)
        let calls = (0..<12).map { ("step", Value.int($0)) }
        XCTAssertEqual(texts(view(doc), calls), try expected(calls))
        XCTAssertEqual(later.loopKernels.values.first?.runs, 1)
        XCTAssertEqual(later.loopKernels.values.first?.deopts, 0)
        XCTAssertEqual(LoomDocumentCache.statistics.misses, misses)
    }

    func testALoopKernelIsNotTakenForLocalsOfAnotherKind() throws {
        let doc = try warmed()
        let first = [("step", Value.string("t"))], mixed = (0..<20).map { ("step", $0 % 2 == 0 ? Value.string("t") : .int($0)) }
        let later = view(doc)
        XCTAssertEqual(texts(later, first), try expected(first))
        XCTAssertTrue(later.loopKernels.isEmpty)
        XCTAssertEqual(texts(view(doc), mixed), try expected(mixed))
    }

    func testAWrongGuessInOneViewLeavesTheGuessToOthers() throws {
        let doc = try warmed()
        let odd = view(doc, DocumentCacheTests.odd)
        XCTAssertEqual(texts(odd, DocumentCacheTests.calls), try expected(DocumentCacheTests.calls, DocumentCacheTests.odd))
        XCTAssertEqual(guesses(odd), false)

        let ordinary = view(doc)
        XCTAssertEqual(texts(ordinary, DocumentCacheTests.calls), try expected(DocumentCacheTests.calls))
        XCTAssertEqual(guesses(ordinary), true)
        XCTAssertEqual(ordinary.loopKernels.values.first?.runs, 12)

        let misses = LoomDocumentCache.statistics.misses
        let oddAgain = view(doc, DocumentCacheTests.odd)
        XCTAssertEqual(texts(oddAgain, DocumentCacheTests.calls), try expected(DocumentCacheTests.calls, DocumentCacheTests.odd))
        XCTAssertEqual(guesses(oddAgain), false)
        XCTAssertEqual(LoomDocumentCache.statistics.misses, misses)
    }

    func testALoopAfterAnotherOneKeepsItsGuessAfterAnOddView() throws {
        let source = """
        state recs = map(range(20), i => ["x": i])
        state tags = map(range(20), i => i)
        state out = 0
        on step(from) { var sum = from; var last = nil; for r in recs { last = r; sum = sum + r.x }; for i in range(20) { let tag = tags[i]; sum = sum + tag }; out = sum }
        Text(str(out))
        """
        let odd: [String: Value] = ["tags": .list((0..<20).map { $0 % 2 == 0 ? .string("t") : .int($0) })]
        let doc = try document(source)
        func guessing(_ runtime: LoomRuntime) -> [Int32] {
            runtime.loopKernels.filter { $0.value.homes.contains(where: \.scalar) }.keys.sorted()
        }
        let calls = Array(DocumentCacheTests.calls.prefix(3))
        let first = view(doc)
        _ = texts(first, calls)
        XCTAssertEqual(guessing(first).count, 2)
        let unusual = view(doc, odd)
        _ = texts(unusual, calls)
        XCTAssertEqual(unusual.loopKernels.count, 2)
        XCTAssertEqual(guessing(unusual).count, 1)
        let ordinary = view(doc)
        XCTAssertEqual(texts(ordinary, calls), texts(view(try document(source), interpreted: true), calls))
        XCTAssertEqual(guessing(ordinary), guessing(first))
    }

    func testAFusedTableIsStoredOnlyWhenThereIsRoom() throws {
        let doc = try document(), other = try document()
        let limit = LoomDocumentCache.byteLimit
        _ = LoomRuntime(document: other, trust: .app).flush()
        var open: LoomRuntime? = view(doc, interpreted: true)
        _ = run(open!, steps)
        let before = LoomDocumentCache.statistics
        LoomDocumentCache.byteLimit = before.bytes + 1
        open = nil
        XCTAssertEqual(LoomDocumentCache.statistics, before)
        LoomDocumentCache.byteLimit = limit
        _ = run(view(doc, interpreted: true), steps)
        XCTAssertGreaterThan(LoomDocumentCache.statistics.bytes, before.bytes)
    }

    func testADocumentGivesUpItsFusedTableForItsKernels() throws {
        let measured = try document(DocumentCacheTests.loop), doc = try document(DocumentCacheTests.loop)
        let open = view(measured)
        _ = texts(open, DocumentCacheTests.calls)
        let kernels = LoomDocumentCache.statistics
        XCTAssertGreaterThan(kernels.kernels, 0)
        LoomDocumentCache.purge()
        _ = texts(view(doc, interpreted: true), DocumentCacheTests.calls)
        let table = LoomDocumentCache.statistics
        XCTAssertGreaterThan(table.bytes, LoomPreparedDocument.entryBytes)
        LoomDocumentCache.byteLimit = max(kernels.bytes, table.bytes) + 128
        let later = view(doc)
        _ = texts(later, DocumentCacheTests.calls)
        let after = LoomDocumentCache.statistics
        XCTAssertEqual(after.documents, 1)
        XCTAssertEqual(after.kernels, kernels.kernels)
        XCTAssertLessThanOrEqual(after.bytes, LoomDocumentCache.byteLimit)
        XCTAssertEqual(after.evictions, table.evictions)
    }

    func testATakenLoopKernelStopsAtTheActionStepLimit() throws {
        let doc = try document(DocumentCacheTests.loop)
        _ = texts(view(doc), [("count", .int(20))])
        for n in [30_000, 12_000, 13_000, 0] {
            let calls = [("count", Value.int(n)), ("count", .int(3))]
            let later = view(doc), slow = view(try document(DocumentCacheTests.loop), interpreted: true)
            XCTAssertEqual(texts(later, calls), texts(slow, calls), "\(n)")
            XCTAssertEqual(later.lastActionError, slow.lastActionError, "\(n)")
            XCTAssertEqual(later.loopKernels.count, 1, "\(n)")
        }
    }

    func testATakenLoopKernelHandlesASlotThatIsNoLongerAList() throws {
        let doc = try warmed()
        for value in [Value.null, .int(3), ["a": 1], []] {
            let later = view(doc, ["recs": value])
            XCTAssertEqual(texts(later, DocumentCacheTests.calls), try expected(DocumentCacheTests.calls, ["recs": value]), "\(value)")
        }
    }

    func testTakenKernelsOfNestedLoopsGiveTheSameState() throws {
        let source = """
        state grid = map(range(6), i => i)
        state out = 0
        on step(from) { var sum = from; for i in range(3) { for j in range(4) { grid[(i + j) % 6] = grid[(i + j) % 6] + j; sum = sum + grid[i] } }; out = sum }
        Text(str(out))
        """
        let reference = texts(view(try document(source), interpreted: true), DocumentCacheTests.calls)
        let doc = try document(source)
        _ = texts(view(doc), DocumentCacheTests.calls)
        let later = view(doc)
        XCTAssertEqual(texts(later, DocumentCacheTests.calls), reference)
        XCTAssertFalse(later.loopKernels.isEmpty)
    }

    func testALoopKernelIsTakenOnlyUnderAppTrust() throws {
        let doc = try warmed()
        let later = LoomRuntime(document: doc, trust: .untrusted)
        _ = later.flush()
        let calls = Array(DocumentCacheTests.calls.prefix(1))
        _ = texts(later, calls)
        XCTAssertTrue(later.loopKernels.isEmpty)
        later.trust = .app
        _ = texts(later, calls)
        XCTAssertEqual(later.loopKernels.count, 1)
        XCTAssertEqual(texts(later, calls).last, try expected(calls + calls + calls).last)
    }

    func testEditedActionsDoNotTakeLoopKernelsOfTheOldOnes() throws {
        let doc = try warmed()
        var edited = doc
        edited.actions = try document(DocumentCacheTests.loop.replacingOccurrences(of: "sum + tags[i]", with: "tags[i] + sum")).actions
        let reloaded = view(edited)
        _ = texts(reloaded, [("step", .int(1))])
        XCTAssertTrue(reloaded.loopKernels.isEmpty)
    }

    func testEvictionDropsLoopKernels() throws {
        let doc = try warmed()
        XCTAssertGreaterThan(LoomDocumentCache.statistics.bytes, 1_000)
        LoomDocumentCache.byteLimit = LoomPreparedDocument.entryBytes - 1
        XCTAssertEqual(LoomDocumentCache.statistics.bytes, 0)
        let later = view(doc)
        _ = texts(later, [("step", .int(1))])
        XCTAssertTrue(later.loopKernels.isEmpty)
    }

    func testViewsOnManyThreadsShareLoopKernels() throws {
        let doc = try document(DocumentCacheTests.loop)
        let numbers = try expected(DocumentCacheTests.calls), mixed = try expected(DocumentCacheTests.calls, DocumentCacheTests.odd)
        let lock = NSLock()
        var results: [Int: [[String]]] = [:]
        DispatchQueue.concurrentPerform(iterations: 8) { index in
            let views = (0..<4).map { _ in self.texts(self.view(doc, index % 2 == 0 ? [:] : DocumentCacheTests.odd), DocumentCacheTests.calls) }
            lock.lock()
            results[index] = views
            lock.unlock()
        }
        XCTAssertEqual(results.count, 8)
        for (index, views) in results {
            for texts in views { XCTAssertEqual(texts, index % 2 == 0 ? numbers : mixed) }
        }
    }

    func testAClosedViewLeavesItsFusedExpressionsToLaterOnes() throws {
        let doc = try document()
        LoomDocumentCache.isEnabled = false
        let reference = run(view(doc, interpreted: true), steps)
        LoomDocumentCache.isEnabled = true
        var sizes: [Int] = []
        for _ in 0..<3 {
            var open: LoomRuntime? = view(doc, interpreted: true)
            XCTAssertEqual(run(open!, steps), reference)
            sizes.append(LoomDocumentCache.statistics.bytes)
            open = nil
            sizes.append(LoomDocumentCache.statistics.bytes)
        }
        XCTAssertGreaterThan(sizes[1], sizes[0])
        XCTAssertEqual(Set(sizes[1...]).count, 1)
        LoomDocumentCache.byteLimit = sizes[1] - 1
        XCTAssertEqual(LoomDocumentCache.statistics.bytes, 0)
    }

    func testAViewThatFusesMoreLeavesTheSharedTableOfAnotherViewAlone() throws {
        let doc = try document("""
        state items = map(range(20), i => ["v": i, "name": "row \\(i)"])
        state more = false
        state k = 1
        func plain(item, k) = "\\(item.name) \\(item.v * k)"
        func other(item, k) = "\\(item.v + k) of \\(item.name)"
        on show() { more = true }
        on bump() { k = k + 1 }
        VStack {
            for item in items { Text(plain(item, k)) }
            if more { for item in items { Text(other(item, k)) } }
        }
        """)
        let quiet = [(String, [Value])](repeating: ("bump", []), count: 20), changing: [(String, [Value])] = [("show", [])] + quiet
        LoomDocumentCache.isEnabled = false
        let expected = [run(view(doc, interpreted: true), quiet), run(view(doc, interpreted: true), changing)]
        LoomDocumentCache.isEnabled = true
        _ = run(view(doc, interpreted: true), quiet)
        let shared = LoomDocumentCache.statistics.bytes
        for _ in 0..<4 {
            let views = [view(doc, interpreted: true), view(doc, interpreted: true)]
            let lock = NSLock()
            var results: [Int: [Snapshot]] = [:]
            DispatchQueue.concurrentPerform(iterations: 2) { index in
                let result = self.run(views[index], index == 0 ? quiet : changing)
                lock.lock()
                results[index] = result
                lock.unlock()
            }
            XCTAssertEqual(results[0], expected[0])
            XCTAssertEqual(results[1], expected[1])
        }
        XCTAssertGreaterThan(LoomDocumentCache.statistics.bytes, shared)
    }

    func testUntrustedViewsLeaveNoFusedExpressions() throws {
        let doc = try document()
        for trust in [LoomTrust.untrusted, .user] {
            var open: LoomRuntime? = LoomRuntime(document: doc, trust: trust)
            _ = run(open!, steps)
            let bytes = LoomDocumentCache.statistics.bytes
            open = nil
            XCTAssertEqual(LoomDocumentCache.statistics.bytes, bytes, "\(trust)")
        }
    }

    func testDisabledCacheSharesNothing() throws {
        let doc = try document()
        _ = LoomRuntime(document: doc, trust: .app).flush()
        XCTAssertEqual(LoomDocumentCache.statistics.documents, 1)
        LoomDocumentCache.isEnabled = false
        XCTAssertEqual(LoomDocumentCache.statistics.documents, 0)
        XCTAssertEqual(LoomDocumentCache.statistics.bytes, 0)
        _ = LoomRuntime(document: doc, trust: .app).flush()
        let second = LoomRuntime(document: doc, trust: .app)
        _ = second.flush()
        XCTAssertEqual(second.adoptedKernels, 0)
        XCTAssertEqual(LoomDocumentCache.statistics.documents, 0)
    }

    func testThreadsShareOneEntryAndGetTheirOwnKernels() throws {
        let doc = try document()
        let compiles = doc.exprs.indices.filter { doc.exprs[$0].compiles }
        XCTAssertFalse(compiles.isEmpty)
        let lock = NSLock()
        var prepared: [ObjectIdentifier] = []
        var kernels: [[Kernel?]] = []
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            guard let shared = LoomDocumentCache.prepared(doc) else { return }
            let built = compiles.map { shared.kernel($0, doc.exprs, speculate: true) }
            lock.lock()
            prepared.append(ObjectIdentifier(shared))
            kernels.append(built)
            lock.unlock()
        }
        XCTAssertEqual(prepared.count, 8)
        XCTAssertEqual(Set(prepared).count, 1)
        for (j, i) in compiles.enumerated() {
            let ids = kernels.compactMap { $0[j].map(ObjectIdentifier.init) }
            XCTAssertEqual(ids.count, kernels.count, "expr \(i)")
            XCTAssertEqual(Set(ids).count, ids.count, "expr \(i) handed one kernel object to two threads")
        }
        let stats = LoomDocumentCache.statistics
        XCTAssertEqual(stats.documents, 1)
        XCTAssertEqual(stats.kernels + stats.failedKernels, compiles.count)
    }
}
