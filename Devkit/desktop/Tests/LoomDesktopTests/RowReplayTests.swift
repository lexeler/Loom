@testable import LoomDesktop
import CLoomHost
import LoomCompiler
import LoomCore
import XCTest

final class RowReplayTests: XCTestCase {
    private struct Film {
        let size: CGSize
        let scale: Float
        let frame: (Double) -> Void
        let step: (Int) -> Bool
    }

    private static var film: Film?

    private func picture(_ film: Film) throws -> Data {
        Self.film = film
        defer { Self.film = nil }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(loom_host_capture(file.path, Float(film.size.width), Float(film.size.height), film.scale, { _, _, scale, _ in RowReplayTests.film?.frame(Double(scale)) },
                                        { _, _, _, _, _, _ in }, { _, _, _, _, _ in }, { _, _, _ in }, { RowReplayTests.film?.step(Int($0)) ?? false }))
        return try Data(contentsOf: file)
    }

    private let source = """
    state rows = []
    state ink = "text"
    ScrollView {
        VStack(spacing: 6) {
            for row in rows key row.id {
                HStack(spacing: 8) {
                    Circle().fill("accent").frame(width: 28, height: 28)
                    VStack(alignment: "leading", spacing: 3) {
                        Text(row.title).font(size: 13, weight: "bold")
                        Text(row.body).font(size: 12).color("secondary")
                        Text("plain")
                        if row.id % 4 == 0 { Text("slanted").font(size: 11).transform(matrix: [1, 0.2, 0, 1, 4, 0]) }
                        if row.id % 4 == 2 { HStack(spacing: 4) { for n in [1, 2] key n { HStack { Rect().fill("accent").frame(width: 6 + n, height: 8) } } }.replicate(count: 3, x: 30, opacity: -0.2) }
                        if row.id % 4 == 3 { Text("round the edge").font(size: 10).frame(width: 90, height: 40).alongPath(radius: 12, speed: 20) }
                        if row.live > 0 { Text("live").font(size: 11).keyframes(opacity: [1, 0.2, 1], duration: 0.4, repeat: true, restart: row.live) }
                        ZStack { Rect().fill("red").frame(width: 60, height: 20) Text("cut off here") }.frame(width: 40, height: 14).cornerRadius(5).clip()
                    }
                    .padding(8).background("surface").cornerRadius(10).border("separator", width: 1)
                }
                .padding(4).hoverColor("highlight").animation(0.2)
            }
        }
    }
    .color(ink).fillWidth().fillHeight().id("feed")
    """

    private func rows(_ count: Int, edited: Int? = nil) -> Value {
        .list((0..<count).map { i in
            .record(["id": .int(i), "title": .string("Row \(i)"), "body": .string(i == edited ? "edited" : String(repeating: "word \(i) ", count: 1 + i % 5)), "live": .int(i % 4 == 1 ? (i == 25 && edited != nil ? 2 : 1) : 0)])
        })
    }

    private func slide(reuses: Bool) throws -> (picture: Data, replayed: Int) {
        let size = CGSize(width: 260, height: 300), list = try Screen(document: LoomCompiler.compile("ScrollView { VStack { for i in range(0, 20) key i { HStack { Text(\"Album \" + i) Spacer() }.padding(10).fillWidth() } } }"), title: "", size: size, state: [:])
        let screen = try Screen(document: LoomCompiler.compile("state x = 220\nMedia(\"list\").frame(width: 260, height: 300).offset(x: x)"), title: "", size: size, state: [:])
        screen.embedded = { $0 == "list" ? list : nil }
        list.painter.reusesRows = reuses
        var time = 0.0
        screen.clock.uptime = { time }
        let picture = try picture(Film(size: size, scale: 1, frame: { screen.frame(size, scale: $0, time: time) }, step: { step in
            guard step < 14 else { return false }
            time = Double(step + 1) / 60
            screen.change(0) { $0.set("x", .int(max(0, 200 - step * 20))) }
            return true
        }))
        return (picture, list.painter.replayed)
    }

    func testRowsOfAListThatSlidesIntoTheWindowAreNotCutOff() throws {
        let painted = try slide(reuses: false), reused = try slide(reuses: true)
        XCTAssertEqual(painted.replayed, 0)
        XCTAssertGreaterThan(reused.replayed, 0)
        XCTAssertEqual(painted.picture, reused.picture)
    }

    private func feed(_ change: String = "", steps: Int, scale: Float, reuses: Bool) throws -> (picture: Data, replayed: Int) {
        let size = CGSize(width: 260, height: 300), source = source.replacingOccurrences(of: ".padding(4)", with: ".padding(4)" + change)
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: ["rows": rows(30)])
        var time = 0.0
        screen.painter.reusesRows = reuses
        screen.clock.uptime = { time }
        let picture = try picture(Film(size: size, scale: scale, frame: { screen.frame(size, scale: $0, time: time) }, step: { step in
            guard step < steps else { return false }
            time = Double(step + 1) / 60
            screen.scroll(CGPoint(x: 100, y: 100), dx: 0, dy: step % 9 == 8 ? 11.3 : step % 5 == 4 ? -3.7 : -6, precise: true)
            switch step {
            case 8: screen.change(0) { $0.set("rows", self.rows(30, edited: 2)) }
            case 14: screen.move(CGPoint(x: 120, y: 90), held: false)
            case 20: screen.change(0) { $0.set("ink", "accent") }
            case 26: screen.repaint(dark: true)
            case 32: screen.change(0.2) { $0.set("rows", self.rows(31, edited: 3)) }
            default: break
            }
            return true
        }))
        return (picture, screen.painter.replayed)
    }

    func testReplayedRowsLookLikePaintedOnes() throws {
        for scale in [Float(1), 2] {
            for steps in [3, 7, 9, 13, 15, 18, 21, 25, 27, 31, 33, 37, 48] {
                let painted = try feed(steps: steps, scale: scale, reuses: false), replayed = try feed(steps: steps, scale: scale, reuses: true)
                XCTAssertEqual(painted.replayed, 0)
                XCTAssertGreaterThan(replayed.replayed, 0)
                XCTAssertEqual(replayed.picture, painted.picture, "step \(steps) at \(scale)x")
            }
        }
    }

    private let shelf = """
    state count = 0
    state late = false
    VStack(spacing: 4) {
        Rect().fill("accent").frame(width: 10 + count, height: 12)
        ScrollView {
            VStack(spacing: 6) {
                for i in range(20) key i {
                    HStack(spacing: 6) {
                        PICTURE
                        Rect().fill("red").frame(width: 60, height: 20)
                    }
                    .padding(4).background("surface").cornerRadius(8)
                }
            }
        }
        .fillWidth().grow()
    }
    .fillWidth().fillHeight()
    """

    private func shelf(_ picture: String, steps: Int, scrolls: Bool = false, reuses: Bool = true, each: @escaping (Screen, Int) -> Void = { _, _ in }) throws -> (picture: Data, replayed: Int) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let leaf = """
        <svg width="24" height="24" viewBox="0 0 24 24"><linearGradient id="g"><stop stop-color="#00aa44"/><stop offset="1" stop-color="#0044aa"/></linearGradient>\
        <path d="M12 2C18 6 22 10 20 20C10 22 4 16 2 6L7 9Z" fill="url(#g)"/><path d="M3 21L21 3" stroke="currentColor" stroke-width="2" stroke-dasharray="4 3"/></svg>
        """
        try Data(leaf.utf8).write(to: folder.appendingPathComponent("leaf.svg"))
        let devkit = (0..<4).reduce(URL(fileURLWithPath: #filePath)) { path, _ in path.deletingLastPathComponent() }
        try FileManager.default.copyItem(at: devkit.appendingPathComponent("media/fixtures/sample.png"), to: folder.appendingPathComponent("late.png"))
        try Data(#"{"late": {"file": "late.png"}}"#.utf8).write(to: folder.appendingPathComponent("icons.json"))
        let page = folder.appendingPathComponent("page.loom"), size = CGSize(width: 160, height: 240)
        try Data(shelf.replacingOccurrences(of: "PICTURE", with: picture).utf8).write(to: page)
        let screen = try Screen(Options([page.path, "--icons", folder.path, "--size", "160,240"]))
        var time = 0.0, earlier = 0
        screen.painter.reusesRows = reuses
        screen.clock.uptime = { time }
        let picture = try self.picture(Film(size: size, scale: 2, frame: { screen.frame(size, scale: $0, time: time) }, step: { step in
            guard step < steps else { return false }
            if step == 0 { earlier = screen.painter.replayed }
            time = Double(step + 1) / 60
            screen.change(0) { $0.set("count", .int(step)) }
            if scrolls { screen.scroll(CGPoint(x: 80, y: 120), dx: 0, dy: step == 5 ? 4 : -7, precise: true) }
            each(screen, step)
            return true
        }))
        return (picture, screen.painter.replayed - earlier)
    }

    func testRowsWithAnIconAreCopiedLikeRowsWithoutOne() throws {
        let plain = "Rect().frame(width: 24, height: 24)", still = try shelf(plain, steps: 6).replayed, scrolled = try shelf(plain, steps: 6, scrolls: true).replayed
        XCTAssertGreaterThan(still, 0)
        XCTAssertGreaterThan(scrolled, 0)
        for (icon, copiesWhileScrolling) in [("leaf", false), ("nothing", true), ("avatar:Ann Lee", true)] {
            let picture = "Image(\"\(icon)\").color(\"accent\").frame(width: 24, height: 24)"
            for scrolls in [false, true] {
                let painted = try shelf(picture, steps: 6, scrolls: scrolls, reuses: false), copied = try shelf(picture, steps: 6, scrolls: scrolls)
                XCTAssertEqual(painted.replayed, 0)
                XCTAssertEqual(copied.replayed, !scrolls ? still : copiesWhileScrolling ? scrolled : 0, "\(icon), scrolls: \(scrolls)")
                XCTAssertEqual(copied.picture, painted.picture, "\(icon), scrolls: \(scrolls)")
            }
        }
    }

    func testAnIconGivesWayToAPictureThatArrivesLate() throws {
        func shown(reuses: Bool, arrives: Bool) throws -> Data {
            var isLoading = true
            return try shelf("Image(late ? \"late\" : \"leaf\").frame(width: 24, height: 24).crossfade(0.1)", steps: 20, reuses: reuses) { screen, step in
                switch step {
                case 0:
                    let state = screen.images.probe
                    screen.images.probe = { isLoading ? (0, .zero) : state($0) }
                case 3: screen.change(0) { $0.set("late", .bool(true)) }
                case 8 where arrives:
                    let limit = Date(timeIntervalSinceNow: 10)
                    while screen.images.handles.values.contains(where: { loom_image_state($0) == 0 }), limit.timeIntervalSinceNow > 0 { Thread.sleep(forTimeInterval: 0.005) }
                    isLoading = false
                default: break
                }
            }.picture
        }
        let painted = try shown(reuses: false, arrives: true)
        XCTAssertNotEqual(painted, try shown(reuses: false, arrives: false))
        XCTAssertEqual(try shown(reuses: true, arrives: true), painted)
    }

    func testARowWithAMatrixIsPaintedInEveryFrame() throws {
        for matrix in ["[1.1, 0, 0, 1.1, 8, 0]", "[1, 0.1, 0, 0.9, 0, 0]"] {
            let change = ".transform(matrix: \(matrix))"
            for steps in [9, 33] {
                let painted = try feed(change, steps: steps, scale: 1, reuses: false), shown = try feed(change, steps: steps, scale: 1, reuses: true)
                XCTAssertEqual(shown.replayed, 0)
                XCTAssertEqual(shown.picture, painted.picture, "\(matrix) step \(steps)")
            }
        }
    }

    private let nest = """
    state rows = []
    state wide = false
    state shown = true
    state ink = "text"
    VStack(spacing: 4) {
        if count(rows) > 9 { Rect().fill("accent").frame(width: 60, height: 14) }
        if shown {
            for row in rows key row.id {
                if row.live > 0 {
                    for part in [1, 2] key part { HStack { Text("part \\(part) of \\(row.title)").font(size: 11) if wide { Rect().fill("accent").frame(width: 9, height: 9) } }.zIndex(part == 1 ? row.live : 0) }
                } else if row.id % 3 != 0 {
                    Text(row.title).font(size: 12).hidden(row.id == 2 && wide).hoverColor("highlight").animation(0.2)
                }
                if row.id % 5 == 4 { ViewThatFits { if wide { Text("too wide for this window, so it is left out") } Text("fits") } }
            }
        } else {
            Text("nothing")
        }
        ZStack { if wide { Rect().fill("red").zIndex(2) } for n in [1, 2] key n { Text("under \\(n)").margin(left: 40 * n) } }.frame(width: 120, height: 20)
    }
    .color(ink).fillWidth().fillHeight()
    """

    private func nest(steps: Int, motion: Double, listed: Bool) throws -> (picture: Data, listed: Int) {
        let size = CGSize(width: 220, height: 320)
        let screen = try Screen(document: LoomCompiler.compile("meta structuralAnimation = \(motion)\n" + nest), title: "", size: size, state: ["rows": rows(9)])
        var time = 0.0
        screen.painter.reusesChildren = listed
        screen.clock.uptime = { time }
        let picture = try picture(Film(size: size, scale: 1, frame: { screen.frame(size, scale: $0, time: time) }, step: { step in
            guard step < steps else { return false }
            time = Double(step + 1) / 20
            switch step {
            case 1 where motion == 0: screen.move(CGPoint(x: 30, y: 40), held: false)
            case 3: screen.change(0) { $0.set("wide", true) }
            case 5: screen.change(0) { $0.set("rows", self.rows(12, edited: 2)) }
            case 7: screen.change(0) { $0.set("wide", false) }
            case 9: screen.change(0.1) { $0.set("rows", self.rows(6)) }
            case 13: screen.change(0) { $0.set("ink", "accent") }
            case 15: screen.change(0) { $0.set("shown", false) }
            case 17: screen.change(0) { $0.set("shown", true) }
            default: break
            }
            return true
        }))
        return (picture, screen.painter.listed)
    }

    func testListedChildrenLookLikeWalkedOnes() throws {
        var pictures: Set<Data> = []
        for motion in [0, 0.2] {
            for steps in [1, 3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 16, 17, 18, 20] {
                let listed = try nest(steps: steps, motion: motion, listed: true), walked = try nest(steps: steps, motion: motion, listed: false)
                XCTAssertEqual(listed.picture, walked.picture, "motion \(motion) step \(steps)")
                XCTAssertGreaterThan(listed.listed, 0)
                XCTAssertEqual(walked.listed, 0)
                pictures.insert(listed.picture)
            }
        }
        XCTAssertGreaterThan(pictures.count, 10)
    }

    func testListedChildrenOfRandomViewsLookLikeWalkedOnes() throws {
        var state: UInt64 = 0xC0FFEE
        func random(_ limit: Int) -> Int {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return Int(state % UInt64(limit))
        }
        func views(_ depth: Int) -> String {
            (0..<1 + random(3)).map { _ in
                let flag = "f\(random(3))", change = [".zIndex(\(flag) ? 2 : 0)", ".hidden(\(flag))", ".opacity(\(flag) ? 0.4 : 1)", ".scale(\(flag) ? 0.7 : 1)", ".hidden(\(flag)).opacity(f0 ? 0.4 : 1)", "", "", ""][random(8)]
                switch depth == 0 ? 6 : random(7) {
                case 0: return "if \(flag) { \(views(depth - 1)) } else { \(views(depth - 1)) }"
                case 1: return "for n in items key n { \(views(depth - 1)) }"
                case 2: return "if \(flag) { \(views(depth - 1)) }"
                case 3: return "\(["VStack", "HStack", "ZStack", "ViewThatFits"][random(4)]) { \(views(depth - 1)) }" + change
                case 4: return "ScrollView { VStack { \(views(depth - 1)) } }.frame(width: 150, height: 60)"
                default: return ["Text(\"t\(random(90))\").font(size: 11)", "Rect().fill(\"accent\").frame(width: \(5 + random(30)), height: 9)"][random(2)] + change
                }
            }.joined(separator: "\n")
        }
        let size = CGSize(width: 240, height: 260)
        for index in 0..<60 {
            let source = (index % 2 == 0 ? "meta structuralAnimation = 0.15\n" : "") + "state f0 = false\nstate f1 = true\nstate f2 = false\nstate items = [1, 2]\nVStack(spacing: 2) {\n\(views(4))\n}.fillWidth().fillHeight()"
            let changes = (0..<5).map { _ in (what: random(6), animation: [0, 0.15][random(2)]) }
            let pictures = try [true, false].map { listed -> Data in
                let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
                var time = 0.0
                screen.painter.reusesChildren = listed
                screen.clock.uptime = { time }
                return try picture(Film(size: size, scale: 1, frame: { screen.frame(size, scale: $0, time: time) }, step: { step in
                    guard step < changes.count else { return false }
                    time = Double(step + 1) / 20
                    let (what, animation) = changes[step]
                    screen.change(animation) { runtime in
                        if what < 3 { runtime.set("f\(what)", .bool(step % 2 == 0)) } else if what == 3 { runtime.set("items", .list((0...step).map(Value.int))) }
                    }
                    return true
                }))
            }
            XCTAssertEqual(pictures[0], pictures[1], source)
        }
    }

    func testOverlappingRowsOfALazyListKeepTheirOrder() throws {
        let source = """
        state rows = []
        ScrollView {
            HStack(alignment: .firstBaseline) {
                Text("a")
                List { for row in rows key row.id { Text(row.title).frame(width: 150, height: 40).background(row.id % 2 == 0 ? "red" : "accent").margin(top: -12) } }.frame(maxHeight: .infinity)
            }
        }.fillWidth().fillHeight()
        """
        let size = CGSize(width: 240, height: 220), rows = rows(400)
        for steps in [1, 6, 7, 8, 9, 11, 14, 20] {
            let shown = try [true, false].map { listed -> (picture: Data, covers: [Bool]) in
                let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: ["rows": rows])
                var time = 0.0
                screen.painter.reusesChildren = listed
                screen.clock.uptime = { time }
                let picture = try picture(Film(size: size, scale: 1, frame: { screen.frame(size, scale: $0, time: time) }, step: { step in
                    guard step < steps else { return false }
                    time = Double(step + 1) / 60
                    screen.scroll(CGPoint(x: 100, y: 100), dx: 0, dy: step < 6 ? -1_300 : 110, precise: true)
                    return true
                }))
                XCTAssertEqual(screen.painter.listed > 0, listed)
                let loop = try XCTUnwrap(screen.runtime.lazyForEaches.first), places = loop.layoutParent?.layoutChildren.compactMap { $0.locals.last?.asInt } ?? []
                XCTAssertGreaterThan(places.count, 5)
                XCTAssertLessThan(places.count, 400)
                XCTAssertEqual(places, places.sorted(), "step \(steps)")
                var covers: [Bool] = []
                for y in stride(from: 10.0, to: 200, by: 7) {
                    let point = CGPoint(x: 100, y: y)
                    var under: [Element] = []
                    _ = screen.hit(point) { if $0.kind == .text { under.append($0) }; return false }
                    guard under.count > 1 else { continue }
                    let places = under.compactMap { $0.locals.last?.asInt }
                    covers.append(places == places.sorted(by: >))
                }
                return (picture, covers)
            }
            XCTAssertEqual(shown[0].picture, shown[1].picture, "step \(steps)")
            XCTAssertFalse(shown[0].covers.isEmpty)
            XCTAssertFalse(shown[0].covers.contains(false), "step \(steps)")
        }
    }

    private func scrolled(_ row: String, height: Int = 30, by dy: Double = -2, scale: Float = 1, reuses: Bool) throws -> (picture: Data, replayed: Int) {
        let size = CGSize(width: 120, height: 200)
        let document = try LoomCompiler.compile("ScrollView { for n in \(Array(0..<20)) key n { VStack(alignment: \"leading\") { \(row) }.frame(width: 80, height: \(height)) } }.fillWidth().fillHeight()")
        let screen = try Screen(document: document, title: "", size: size, state: [:])
        screen.painter.reusesRows = reuses
        let picture = try picture(Film(size: size, scale: scale, frame: { screen.frame(size, scale: $0, time: 1) }, step: { step in
            screen.scroll(CGPoint(x: 60, y: 60), dx: 0, dy: dy, precise: true)
            return step < 16
        }))
        return (picture, screen.painter.replayed)
    }

    func testAChildPastTheWindowComesBackWithItsRow() throws {
        let spacer = "Spacer().frame(width: 10, height: 34)"
        for child in ["Rect().fill(\"red\").frame(width: 30, height: 12)", "Rect().fill(\"linear 0 #ff0000 #0000ff\").frame(width: 30, height: 12)", "Circle().fill(\"accent\").frame(width: 12, height: 12)", "Text(\"below\")"] {
            let row = spacer + " " + child, painted = try scrolled(row, reuses: false), replayed = try scrolled(row, reuses: true)
            XCTAssertGreaterThan(replayed.replayed, 0, child)
            XCTAssertEqual(replayed.picture, painted.picture, child)
        }
    }

    func testRowsOnHalfPixelsStayInPlaceWhenTheyScroll() throws {
        for scale in [Float(1.25), 1.5, 1.75] {
            for row in ["Rect().fill(\"red\").frame(width: 30, height: 12)", "Text(\"boxed\").background(\"accent\")", "Divider()", "Text(\"line\").underline()"] {
                for dy in [-2.0, -7, -11.3] {
                    let painted = try scrolled(row, height: 21, by: dy, scale: scale, reuses: false), replayed = try scrolled(row, height: 21, by: dy, scale: scale, reuses: true)
                    XCTAssertGreaterThan(replayed.replayed, 0, row)
                    XCTAssertEqual(replayed.picture, painted.picture, "\(row) by \(dy) at \(scale)x")
                }
            }
        }
    }

    func testReplacingAnAtlasImageWithTheSameIDUpdatesTheRow() throws {
        let document = try LoomCompiler.compile("""
        VStack(spacing: 0) {
            for item in [1, 2] key item {
                HStack {
                    MetalView("atlas", instances: [["x": 8, "y": 8, "width": 16, "height": 16]],
                              textures: [["asset": "icon"]]).frame(width: 16, height: 16)
                }
            }
        }
        """)
        let size = CGSize(width: 16, height: 32)
        func icon(reusing: Bool, replacing: Bool) throws -> Data {
            let screen = try Screen(document: document, title: "", size: size, state: [:])
            screen.runtime.trust = .app
            screen.painter.reusesRows = reusing
            let id = loom_image_create()
            defer { loom_image_close(id) }
            XCTAssertTrue(loom_image_show(id, 1, 1, [255, 0, 0, 255], 4))
            screen.images.host = { name, _ in name == "icon" ? HostPicture(id: id) : nil }
            var time = 0.0
            return try picture(Film(size: size, scale: 1, frame: { screen.frame(size, scale: $0, time: time) }, step: { step in
                guard step == 0, replacing else { return false }
                XCTAssertTrue(loom_image_show(id, 1, 1, [0, 0, 255, 255], 4))
                time = 1.0 / 60
                return true
            }))
        }
        let updated = try icon(reusing: false, replacing: true)
        XCTAssertNotEqual(try icon(reusing: false, replacing: false), updated)
        XCTAssertEqual(try icon(reusing: true, replacing: true), updated)
    }

    func testAGrowingTextShowsItsNewestLettersBetweenReplayedRows() throws {
        let words = ["The answer ", "begins", " with a plain sentence", ", goes on in a caf", "e", "\u{301}", " and ", "ends", " \u{1F469}", "\u{200D}", "\u{1F469}", "."]
        func feed(steps: Int, reuses: Bool, from first: Int = 1) throws -> (picture: Data, replayed: Int) {
            func rows(_ count: Int) -> Value {
                .list((0..<8).map { i in
                    .record(["id": .int(i), "spans": .list(words.prefix(i == 1 ? count : 2).enumerated().map { index, word in
                        .record(index % 2 == 1 ? ["text": .string(word), "weight": .string("bold")] : ["text": .string(word)])
                    })])
                })
            }
            let size = CGSize(width: 260, height: 300)
            let screen = try Screen(document: LoomCompiler.compile("""
            state rows = []
            ScrollView {
                VStack(spacing: 6) {
                    for row in rows key row.id { HStack(spacing: 8) { Circle().fill("accent").frame(width: 28, height: 28) Text(spans: row.spans).font(size: 13) }.padding(4) }
                }
            }
            .fillWidth().fillHeight()
            """), title: "", size: size, state: ["rows": rows(first)])
            var time = 0.0
            screen.painter.reusesRows = reuses
            screen.clock.uptime = { time }
            let picture = try picture(Film(size: size, scale: 2, frame: { screen.frame(size, scale: $0, time: time) }, step: { step in
                guard step < steps else { return false }
                time = Double(step + 1) / 60
                if step % 3 == 0 { screen.change(0) { $0.set("rows", rows(max(first, 2 + step / 3))) } }
                return true
            }))
            return (picture, screen.painter.replayed)
        }
        var pictures: Set<Data> = []
        for steps in stride(from: 4, through: 32, by: 4) {
            let painted = try feed(steps: steps, reuses: false), replayed = try feed(steps: steps, reuses: true)
            XCTAssertEqual(painted.replayed, 0)
            XCTAssertGreaterThan(replayed.replayed, 0)
            XCTAssertEqual(replayed.picture, painted.picture, "step \(steps)")
            XCTAssertEqual(replayed.picture, try feed(steps: steps, reuses: true, from: 2 + (steps - 1) / 3).picture, "step \(steps)")
            pictures.insert(replayed.picture)
        }
        XCTAssertEqual(pictures.count, 8)
    }
}
