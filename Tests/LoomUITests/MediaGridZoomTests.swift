import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomCoreAnimationCA
@_spi(LoomTools) @testable import LoomUI

final class MediaGridZoomTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func items(_ count: Int, video: Bool = false) -> Value {
        .list((0..<count).map { .record(["id": .int($0), "video": .bool(video && $0 % 2 == 0)]) })
    }

    private func make(_ source: String, count: Int = 24, width: CGFloat = 360, height: CGFloat = 360, video: Bool = false) throws -> LoomView {
        let doc = try LoomCompiler.compile(source)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: width, height: height))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        window.orderFrontRegardless()
        view.runtime.set("items", items(count, video: video))
        view.updateNow()
        CATransaction.flush()
        return view
    }

    private let zoom = """
    state items = []
    state clipPhoto = false
    state columns = 3
    ScrollView {
        LazyGrid(columns: columns, spacing: 2) {
            for it in items key it.id {
                ZStack {
                    Rect().fill("#3366cc").fillWidth().fillHeight().clip(clipPhoto).id("photo\\(it.id)")
                    Rect().fill("#ffffff").frame(width: 18, height: 10).margin(4)
                }.frame(width: "100%").aspect(1).cornerRadius(columns < 4 ? 8 : 2).clip().animation(.snappy).id("c\\(it.id)")
            }
        }
    }
    """

    private let plain = """
    state items = []
    state columns = 3
    ScrollView {
        LazyGrid(columns: columns, spacing: 2) {
            for it in items key it.id {
                Rect().fill("#3366cc").frame(width: "100%").aspect(1).animation(.snappy).id("c\\(it.id)")
            }
        }
    }
    """

    private let fading = """
    state items = []
    state columns = 3
    state fade = 1
    ScrollView {
        LazyGrid(columns: columns, spacing: 2) {
            for it in items key it.id {
                ZStack {
                    Rect().fill("#3366cc").fillWidth().fillHeight().opacity(fade).animation(duration: 0.25).id("f\\(it.id)")
                }.frame(width: "100%").aspect(1).clip().animation(.snappy).id("c\\(it.id)")
            }
        }
    }
    """

    private func layer(_ view: LoomView, _ id: String) throws -> LoomLayer {
        try XCTUnwrap(view.element(id: id)?.renderObject as? LoomLayer)
    }

    private func geometryKeys(_ layer: CALayer) -> [String] {
        (layer.animationKeys() ?? []).filter { $0 == "position" || $0 == "bounds" || $0 == "bounds.size" }
    }

    private func descendants(_ layer: CALayer) -> [CALayer] {
        var out: [CALayer] = []
        func visit(_ node: CALayer) {
            for child in node.sublayers ?? [] {
                out.append(child)
                visit(child)
            }
        }
        visit(layer)
        return out
    }

    func testUniformGridZoomUsesOneTransformAndLeavesFillSublayersStill() throws {
        let view = try make(zoom)
        let tile = try layer(view, "c0")
        let start = tile.frame
        view.runtime.set("columns", .int(6), animation: 0.3)
        view.updateNow()
        XCTAssertNotNil(tile.animation(forKey: "transform"))
        XCTAssertNil(tile.animation(forKey: "bounds"))
        XCTAssertNil(tile.animation(forKey: "position"))
        XCTAssertEqual(tile.bounds.size.width, try XCTUnwrap(view.element(id: "c0")?.frame.width), accuracy: 0.6)
        XCTAssertNotEqual(tile.frame.size.width, start.width)
        for child in descendants(tile) {
            XCTAssertTrue(geometryKeys(child).isEmpty, "\(child) \(geometryKeys(child))")
        }
        let fill = try XCTUnwrap(descendants(tile).first { abs($0.bounds.width - tile.bounds.width) < 0.6 && abs($0.bounds.height - tile.bounds.height) < 0.6 })
        XCTAssertNil(fill.animation(forKey: "transform"))
    }

    func testFillSharesTheSnappedTileEdgesAtBothScales() throws {
        for scale: CGFloat in [1, 2] {
            let view = try make(zoom)
            view.setDeveloperRasterScale(scale)
            CATransaction.flush()
            let tile = try layer(view, "c1")
            let fill = try layer(view, "photo1")
            XCTAssertEqual(fill.frame, tile.bounds)
            view.runtime.set("columns", .int(6), animation: 0.3)
            view.updateNow()
            XCTAssertEqual(tile.bounds.width, scale == 1 ? 59 : 58)
            XCTAssertEqual(fill.frame, tile.bounds)
            XCTAssertNotNil(tile.animation(forKey: "transform"))
            XCTAssertNil(fill.animation(forKey: "transform"))
            XCTAssertTrue(geometryKeys(fill).isEmpty)
        }
    }

    func testZoomKeepsStartAndEndGeometryAndClipping() throws {
        let view = try make(zoom)
        let tile = try layer(view, "c1")
        let start = tile.presentation()?.frame ?? tile.frame
        let startRadius = tile.cornerRadius
        view.runtime.set("columns", .int(6), animation: 0.3)
        view.updateNow()
        let shown = tile.presentation() ?? tile
        XCTAssertEqual(shown.frame.minX, start.minX, accuracy: 1.0)
        XCTAssertEqual(shown.frame.minY, start.minY, accuracy: 1.0)
        XCTAssertEqual(shown.frame.width, start.width, accuracy: 1.0)
        XCTAssertEqual(shown.frame.height, start.height, accuracy: 1.0)
        XCTAssertTrue(tile.masksToBounds)
        XCTAssertEqual(startRadius, 8, accuracy: 0.1)
        XCTAssertEqual(tile.cornerRadius, 2, accuracy: 0.1)
        let end = try XCTUnwrap(view.element(id: "c1")?.frame)
        XCTAssertEqual(tile.bounds.size, view.renderer.snap(end).size)
    }

    func testInterruptedZoomRetargetsFromThePresentedFrame() throws {
        let view = try make(zoom)
        let tile = try layer(view, "c2")
        view.runtime.set("columns", .int(6), animation: 0.3)
        view.updateNow()
        CATransaction.flush()
        RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        let mid = tile.presentation()?.frame ?? tile.frame
        view.runtime.set("columns", .int(4), animation: 0.3)
        view.updateNow()
        let shown = tile.presentation() ?? tile
        XCTAssertEqual(shown.frame.minX, mid.minX, accuracy: 1.5)
        XCTAssertEqual(shown.frame.minY, mid.minY, accuracy: 1.5)
        XCTAssertEqual(shown.frame.width, mid.width, accuracy: 1.5)
        XCTAssertNotNil(tile.animation(forKey: "transform"))
        XCTAssertEqual(tile.bounds.width, try XCTUnwrap(view.element(id: "c2")?.frame.width), accuracy: 0.6)
    }

    func testBadgeKeepsItsOwnStartSizeWhileTheTileZooms() throws {
        let view = try make(zoom)
        let tile = try layer(view, "c0")
        let badge = try XCTUnwrap(descendants(tile).first { abs($0.bounds.width - 18) < 0.6 && abs($0.bounds.height - 10) < 0.6 })
        let start = badge.presentation()?.frame ?? badge.frame
        view.runtime.set("columns", .int(6), animation: 0.3)
        view.updateNow()
        XCTAssertEqual(badge.bounds.width, 18, accuracy: 0.1)
        XCTAssertEqual(badge.bounds.height, 10, accuracy: 0.1)
        let shown = badge.presentation() ?? badge
        let visual = badge.convert(shown.bounds, to: view.layer)
        XCTAssertEqual(visual.width, start.width, accuracy: 1.5)
        XCTAssertEqual(visual.height, start.height, accuracy: 1.5)
        XCTAssertNotNil(badge.animation(forKey: "transform"))
    }

    func testNonUniformResizeKeepsBoundsAnimation() throws {
        let view = try make("""
        state tall = false
        VStack { Rect().fill("#3366cc").frame(width: 80, height: tall ? 80 : 40).animation(.snappy).id("card") }
        """, count: 0, width: 120, height: 120)
        let card = try layer(view, "card")
        view.runtime.set("tall", .bool(true), animation: 0.3)
        view.updateNow()
        XCTAssertNotNil(card.animation(forKey: "bounds"))
        XCTAssertNil(card.animation(forKey: "transform"))
    }

    func testPlainGridCellWithoutSublayersKeepsBoundsAnimation() throws {
        let view = try make(plain)
        let cell = try layer(view, "c0")
        view.runtime.set("columns", .int(6), animation: 0.3)
        view.updateNow()
        XCTAssertNotNil(cell.animation(forKey: "bounds"))
        XCTAssertNil(cell.animation(forKey: "transform"))
    }

    func testIndependentOpacityAnimationStillRunsOnAZoomingTile() throws {
        let view = try make(fading)
        view.runtime.set("columns", .int(6), animation: 0.3)
        view.runtime.set("fade", .double(0.2), animation: 0.25)
        view.updateNow()
        let fade = try layer(view, "f0")
        XCTAssertNotNil(fade.animation(forKey: "opacity"))
        XCTAssertTrue(geometryKeys(fade).isEmpty)
    }

    func testTilesEnteringTheViewportDuringZoomDoNotFlipFromNowhere() throws {
        let view = try make(zoom, count: 80, height: 180)
        let scroll = try XCTUnwrap(view.firstScroll())
        view.scroll(scroll, by: 240)
        view.updateNow()
        view.runtime.set("columns", .int(6), animation: 0.3)
        view.updateNow()
        view.scroll(scroll, by: 180)
        view.updateNow()
        let late = try layer(view, "c40")
        XCTAssertNil(late.animation(forKey: "transform"))
        let end = try XCTUnwrap(view.element(id: "c40")?.frame)
        XCTAssertEqual(late.bounds.size, view.renderer.snap(end).size)
    }

    func testOffscreenTilesDoNotAnimateAZoom() throws {
        let view = try make(zoom, count: 60, height: 160)
        let scroll = try XCTUnwrap(view.firstScroll())
        view.scroll(scroll, by: 400)
        view.updateNow()
        CATransaction.flush()
        guard let hidden = view.element(id: "c0")?.renderObject as? LoomLayer else { return }
        view.runtime.set("columns", .int(6), animation: 0.3)
        view.updateNow()
        if hidden.superlayer != nil, hidden.frame.maxY < scroll.scrollOffset.y - 20 {
            XCTAssertNil(hidden.animation(forKey: "transform"))
            XCTAssertNil(hidden.animation(forKey: "bounds"))
        }
    }

    func testSettledZoomClearsTheTransformAndMatchesLayout() throws {
        let view = try make(zoom)
        view.runtime.set("columns", .int(6), animation: 0.05)
        view.updateNow()
        RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.2))
        view.updateNow()
        let tile = try layer(view, "c0")
        XCTAssertTrue(CATransform3DIsIdentity(tile.transform) || tile.animation(forKey: "transform") != nil)
        XCTAssertEqual(tile.frame.width, try XCTUnwrap(view.element(id: "c0")?.frame.width), accuracy: 0.6)
        XCTAssertTrue(tile.masksToBounds)
        XCTAssertEqual(tile.cornerRadius, 2, accuracy: 0.1)
    }

    func testDescendantStyleTransformSurvivesAZoom() throws {
        let view = try make("""
        state items = []
        state columns = 3
        ScrollView {
            LazyGrid(columns: columns, spacing: 2) {
                for it in items key it.id {
                    ZStack {
                        Rect().fill("#3366cc").fillWidth().fillHeight()
                        Rect().fill("#ffffff").frame(width: 18, height: 10).scale(0.8).rotation(12).id("b\\(it.id)")
                    }.frame(width: "100%").aspect(1).clip().animation(.snappy).id("c\\(it.id)")
                }
            }
        }
        """)
        let badge = try layer(view, "b0")
        let before = badge.transform
        XCTAssertFalse(CATransform3DIsIdentity(before))
        view.runtime.set("columns", .int(6), animation: 0.3)
        view.updateNow()
        XCTAssertTrue(CATransform3DEqualToTransform(badge.transform, before))
        XCTAssertNil(badge.animation(forKey: "bounds"))
        XCTAssertNil(badge.animation(forKey: "position"))
    }

    func testMaskedPhotoClipFollowsTheTileAtTheEndOfZoom() throws {
        let view = try make(zoom)
        view.runtime.set("clipPhoto", .bool(true))
        view.updateNow()
        CATransaction.flush()
        let tile = try layer(view, "c3")
        let photo = try layer(view, "photo3")
        XCTAssertTrue(photo.masksToBounds)
        view.runtime.set("columns", .int(5), animation: 0.3)
        view.updateNow()
        XCTAssertTrue(tile.masksToBounds)
        XCTAssertTrue(descendants(tile).contains { $0 === photo })
        XCTAssertTrue(photo.masksToBounds)
        XCTAssertEqual(photo.bounds.size, tile.bounds.size)
        XCTAssertTrue(geometryKeys(photo).isEmpty)
    }

    private func pixels(_ view: LoomView) throws -> Data {
        let w = Int(view.bounds.width) * 2
        let h = Int(view.bounds.height) * 2
        let context = try XCTUnwrap(CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.translateBy(x: 0, y: CGFloat(h))
        context.scaleBy(x: 2, y: -2)
        view.renderer.root.render(in: context)
        return try XCTUnwrap(context.makeImage()?.dataProvider?.data as Data?)
    }

    private func makeView(_ source: String, state: [String: Value] = [:], width: CGFloat = 360, height: CGFloat = 360, dark: Bool = false) throws -> LoomView {
        let doc = try LoomCompiler.compile(source)
        let view = LoomView(
            document: try Document(data: doc.encoded()),
            context: LoomUIContext(theme: dark ? .dark : .light, localize: { $0 }),
            frame: NSRect(x: 0, y: 0, width: width, height: height)
        )
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        window.orderFrontRegardless()
        for (k, v) in state { view.runtime.set(k, v) }
        view.updateNow()
        CATransaction.flush()
        return view
    }

    func testBackedRectAbsorbsLiteralFillAndReleasesCleanlyOnStyleOrSizeChange() throws {
        let source = """
        state radius = 0
        state fillColor = "#3366cc"
        state rw = 60
        state border = 0
        state op = 1.0
        ZStack {
            ZStack {
                Rect().fill(fillColor).frame(width: rw, height: 60).border("#000000", border).opacity(op)
                Rect().fill("#ffffff").frame(width: 14, height: 8).id("badge")
            }.frame(width: 60, height: 60).cornerRadius(radius).clip().id("box")
        }.frame(width: 100, height: 100).background("#111111")
        """
        let view = try makeView(source, width: 100, height: 100)
        let box = try XCTUnwrap(view.element(id: "box"))
        let boxLayer = try XCTUnwrap(box.renderObject as? LoomLayer)
        let rectElement = try XCTUnwrap(box.children.first)
        XCTAssertTrue(boxLayer.absorbedBackground)
        XCTAssertNotNil(boxLayer.backgroundColor)
        XCTAssertNil(rectElement.renderObject)
        XCTAssertEqual(boxLayer.sublayers?.count, 1)

        func verifyMatchesFresh(_ state: [String: Value], file: StaticString = #filePath, line: UInt = #line) throws {
            let fresh = try makeView(source, state: state, width: 100, height: 100)
            XCTAssertEqual(try pixels(view), try pixels(fresh), file: file, line: line)
        }

        try verifyMatchesFresh([:])

        view.runtime.set("fillColor", .string("#cc3366"))
        view.updateNow()
        CATransaction.flush()
        XCTAssertTrue(boxLayer.absorbedBackground)
        XCTAssertNil(rectElement.renderObject)
        try verifyMatchesFresh(["fillColor": .string("#cc3366")])

        view.runtime.set("radius", .double(8), animation: 0.25)
        view.updateNow()
        XCTAssertFalse(boxLayer.absorbedBackground)
        XCTAssertNil(boxLayer.backgroundColor)
        XCTAssertNil(boxLayer.animation(forKey: "backgroundColor"))
        let releasedRect = try XCTUnwrap(rectElement.renderObject as? LoomLayer)
        XCTAssertTrue(boxLayer.sublayers?.first === releasedRect)
        XCTAssertEqual(boxLayer.sublayers?.count, 2)
        CATransaction.flush()
        try verifyMatchesFresh(["fillColor": .string("#cc3366"), "radius": .double(8)])

        view.runtime.set("radius", .double(0))
        view.updateNow()
        CATransaction.flush()
        XCTAssertTrue(boxLayer.absorbedBackground)
        XCTAssertNil(rectElement.renderObject)
        XCTAssertEqual(boxLayer.sublayers?.count, 1)
        try verifyMatchesFresh(["fillColor": .string("#cc3366"), "radius": .double(0)])

        view.runtime.set("rw", .double(40))
        view.updateNow()
        CATransaction.flush()
        XCTAssertFalse(boxLayer.absorbedBackground)
        XCTAssertNotNil(rectElement.renderObject)
        try verifyMatchesFresh(["fillColor": .string("#cc3366"), "rw": .double(40)])

        view.runtime.set("rw", .double(60))
        view.runtime.set("fillColor", .string("accent"))
        view.updateNow()
        CATransaction.flush()
        XCTAssertFalse(boxLayer.absorbedBackground)
        XCTAssertNotNil(rectElement.renderObject)
        try verifyMatchesFresh(["fillColor": .string("accent")])

        view.runtime.set("fillColor", .string("#3366cc"))
        view.runtime.set("border", .double(2))
        view.updateNow()
        CATransaction.flush()
        XCTAssertFalse(boxLayer.absorbedBackground)
        try verifyMatchesFresh(["fillColor": .string("#3366cc"), "border": .double(2)])

        view.runtime.set("border", .double(0))
        view.runtime.set("op", .double(0.5))
        view.updateNow()
        CATransaction.flush()
        XCTAssertFalse(boxLayer.absorbedBackground)
        try verifyMatchesFresh(["fillColor": .string("#3366cc"), "op": .double(0.5)])
    }

    func testVideoBadgeChildrenAreNotDoubleCounterScaledDuringZoom() throws {
        let source = """
        state items = []
        state columns = 3
        ScrollView {
            LazyGrid(columns: columns, spacing: 2) {
                for it in items key it.id {
                    ZStack(align: .bottomTrailing) {
                        Rect().fill("#3366cc").fillWidth().fillHeight()
                        HStack(spacing: 2) {
                            Rect().fill("#ffffff").frame(width: 8, height: 8).id("dot\\(it.id)")
                            Text("0:44").font(size: 10).foreground("#ffffff").id("dur\\(it.id)")
                        }.padding(h: 4, v: 2).background("#000000@0.6").cornerRadius(4).margin(4).id("badge\\(it.id)")
                    }.frame(width: "100%").aspect(1).clip().animation(.snappy).id("c\\(it.id)")
                }
            }
        }
        """
        let view = try make(source, count: 18)
        let tile = try layer(view, "c0")
        let badge = try layer(view, "badge0")
        let dot = try layer(view, "dot0")
        let dur = try layer(view, "dur0")
        let startBadge = badge.convert(badge.bounds, to: view.layer)
        let startDot = dot.convert(dot.bounds, to: view.layer)
        view.runtime.set("columns", .int(6), animation: 0.3)
        view.updateNow()
        XCTAssertNotNil(tile.animation(forKey: "transform"))
        XCTAssertNotNil(badge.animation(forKey: "transform"))
        XCTAssertNil(dot.animation(forKey: "transform"))
        XCTAssertNil(dur.animation(forKey: "transform"))
        let shownBadge = badge.presentation() ?? badge
        let visualBadge = badge.convert(shownBadge.bounds, to: view.layer)
        XCTAssertEqual(visualBadge.width, startBadge.width, accuracy: 1.5)
        XCTAssertEqual(visualBadge.height, startBadge.height, accuracy: 1.5)
        let shownDot = dot.presentation() ?? dot
        let visualDot = dot.convert(shownDot.bounds, to: view.layer)
        XCTAssertEqual(visualDot.width, startDot.width, accuracy: 1.5)
        XCTAssertEqual(visualDot.height, startDot.height, accuracy: 1.5)
    }

    func testRandomizedColumnZoomAndScrollMatchesFreshRender() throws {
        let source = """
        state items = []
        state columns = 6
        state rounded = false
        state showBadge = true
        ScrollView {
            LazyGrid(columns: columns, spacing: 2) {
                for it in items key it.id {
                    if it.head {
                        Text("Section \\(it.id)").font(size: 13).padding(h: 8, v: 4).section().id("h\\(it.id)")
                    } else {
                        ZStack(align: .bottomTrailing) {
                            ZStack {
                                Rect().fill(it.color).fillWidth().fillHeight()
                            }.fillWidth().fillHeight().cornerRadius(rounded ? 6 : 0).clip()
                            if showBadge && it.video {
                                HStack(spacing: 2) {
                                    Rect().fill("#ffffff").frame(width: 6, height: 6)
                                    Text("0:44").font(size: 9).foreground("#ffffff")
                                }.padding(h: 3, v: 1).background("#000000@0.55").cornerRadius(3).margin(3)
                            }
                        }.frame(width: "100%").aspect(1).cornerRadius(rounded ? 6 : 0).clip().id("c\\(it.id)")
                    }
                }
            }
        }
        """
        let colors = ["#3366cc", "#cc5533", "#339966", "#8844aa"]
        let list = Value.list((0..<120).map { i in
            Value.record([
                "id": .int(i),
                "head": .bool(i % 30 == 0),
                "video": .bool(i % 4 == 1),
                "color": .string(colors[i % colors.count])
            ])
        })
        let view = try makeView(source, state: ["items": list], width: 320, height: 240)
        var rng: UInt64 = 0x5eed_1234_9876_5432
        func next(_ upper: Int) -> Int {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            return Int((rng >> 33) % UInt64(upper))
        }
        let colChoices = [3, 4, 6, 8, 10, 14]
        for step in 0..<24 {
            let cols = colChoices[next(colChoices.count)]
            let rounded = next(2) == 0
            let showBadge = next(2) == 0
            view.runtime.set("columns", .int(cols))
            view.runtime.set("rounded", .bool(rounded))
            view.runtime.set("showBadge", .bool(showBadge))
            view.updateNow()
            if let scroll = view.firstScroll() {
                let targetY = min(CGFloat(next(300)), scroll.maxScrollOffset)
                view.scroll(scroll, by: targetY - scroll.scrollOffset.y)
                view.updateNow()
            }
            CATransaction.flush()
            let state: [String: Value] = [
                "items": list,
                "columns": .int(cols),
                "rounded": .bool(rounded),
                "showBadge": .bool(showBadge)
            ]
            let fresh = try makeView(source, state: state, width: 320, height: 240)
            if let scroll = view.firstScroll(), let freshScroll = fresh.firstScroll() {
                fresh.scroll(freshScroll, by: scroll.scrollOffset.y)
                fresh.updateNow()
                CATransaction.flush()
            }
            let live = try pixels(view), cold = try pixels(fresh)
            XCTAssertEqual(live.count, cold.count)
            if live != cold {
                let largest = zip(live, cold).lazy.map { abs(Int($0) - Int($1)) }.max() ?? 0
                XCTAssertLessThanOrEqual(largest, 16, "step \(step) cols=\(cols) rounded=\(rounded) badge=\(showBadge)")
            }
            if let fe = view.runtime.lazyForEaches.first, let freshFe = fresh.runtime.lazyForEaches.first {
                for rowIndex in 0..<fe.rowCount {
                    guard let liveRow = fe.lazyRows?[rowIndex], let coldRow = freshFe.lazyRows?[rowIndex],
                          let liveTile = liveRow.layoutChildren.first, let coldTile = coldRow.layoutChildren.first else { continue }
                    XCTAssertEqual(liveTile.frame, coldTile.frame, "step \(step) row \(rowIndex)")
                }
            }
        }
    }

    func testCornerOnlyAndBoxShapeFastPathRespectsDynamicEffects() throws {
        let source = """
        state radius = 0
        state shaped = false
        state angle = 0.0
        state op = 1.0
        HStack(spacing: 4) {
            ZStack {
                Rect().fill("#3366cc").frame(width: 30, height: 30)
            }
            .frame(width: 44, height: 44)
            .cornerRadius(radius)
            .rotation(angle)
            .opacity(op)
            .id("plainBox")
            ZStack {
                Rect().fill("#cc5533").frame(width: 30, height: 30)
            }
            .frame(width: 44, height: 44)
            .background("#228855")
            .cornerRadius(topLeading: shaped ? 14 : 0, topTrailing: shaped ? 2 : 0, bottomTrailing: shaped ? 14 : 0, bottomLeading: shaped ? 2 : 0)
            .clip()
            .id("shapedBox")
        }.frame(width: 100, height: 60).background("#111111")
        """
        let view = try makeView(source, width: 100, height: 60)
        let states: [[String: Value]] = [
            ["radius": .double(8)],
            ["radius": .double(12), "shaped": .bool(true)],
            ["radius": .double(6), "shaped": .bool(false), "angle": .double(15)],
            ["radius": .double(6), "shaped": .bool(true), "angle": .double(0), "op": .double(0.4)],
            ["radius": .double(0), "shaped": .bool(false), "angle": .double(0), "op": .double(1.0)]
        ]
        for (i, state) in states.enumerated() {
            for (k, v) in state { view.runtime.set(k, v) }
            view.updateNow()
            CATransaction.flush()
            let fresh = try makeView(source, state: state, width: 100, height: 60)
            XCTAssertEqual(try pixels(view), try pixels(fresh), "step \(i)")
        }
    }

    func testFollowHubTracksStampsFollowsNativeControls() throws {
        let plainView = try makeView("""
        ZStack { Rect().fill("#3366cc").frame(width: 40, height: 40) }
        """, width: 80, height: 80)
        XCTAssertFalse(plainView.renderer.followHub.tracksStamps)

        let fieldView = try makeView("""
        state q = ""
        VStack { TextField("Query", text: $q) }
        """, width: 120, height: 60)
        XCTAssertTrue(fieldView.renderer.followHub.tracksStamps)
    }
}
