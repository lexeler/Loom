@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class HostMenuRowsTests: HostMenuTestCase {
    override func setUpWithError() throws {
        prepareDesktopText()
        try super.setUpWithError()
    }

    func testSliderRowDragsSnapsAndSurvivesMenuUpdateWithoutClosing() throws {
        let screen = try open("""
        state rate = 1.0
        func rows(r) {
            return [
                ["title": "Speed", "id": "rate", "slider": ["min": 0.2, "max": 2.5, "mid": 1.0, "value": r, "icon": "menu_speed"]],
                ["title": "1.0x", "follow": "x"],
                ["separator": true],
                ["title": "Normal", "id": "p1", "sliderPreset": 1.0],
                ["title": "Fast", "id": "p2", "sliderPreset": 2.0]
            ]
        }
        on picked(id) { emit("pick", id) }
        on slid(id, v, final) {
            rate = v
            emit("slide", id, round(v * 100), final)
            ui.menuUpdate(rows(v))
        }
        on opened() { emit("open") }
        on closed() { emit("close") }
        Rect().fillWidth().fillHeight().onMenu { ui.menu("picked", rows(rate), "", ["open": "opened", "close": "closed", "slide": "slid"]) }
        """)
        click(screen, CGPoint(x: 40, y: 20), button: 1)
        let level = try XCTUnwrap(screen.hostMenu?.levels.first)
        XCTAssertEqual(level.rows.count, 5)
        XCTAssertTrue(screen.takes("down", modifiers: 0))
        XCTAssertEqual(screen.hostMenu?.levels.first?.selected, 3)

        let rowFrame = level.frame(of: 0)
        let trackStart = rowFrame.minX + 42
        let trackWidth = rowFrame.width - 100
        let y = rowFrame.midY

        screen.down(CGPoint(x: trackStart + trackWidth * 0.99, y: y), button: 0, clicks: 1, modifiers: 0)
        XCTAssertNotNil(screen.hostMenu)
        XCTAssertEqual(delivered(), ["open", "slide rate 250 false"])

        let nearMidFrac = (1.03 - 0.2) / (2.5 - 0.2)
        screen.move(CGPoint(x: trackStart + trackWidth * nearMidFrac, y: y), held: true)
        XCTAssertEqual(delivered(), ["open", "slide rate 250 false", "slide rate 100 false"])

        screen.move(CGPoint(x: trackStart + 1, y: y), held: true)
        screen.up(CGPoint(x: trackStart + 1, y: y), button: 0, clicks: 1, modifiers: 0)
        XCTAssertNotNil(screen.hostMenu)
        XCTAssertEqual(delivered(), ["open", "slide rate 250 false", "slide rate 100 false", "slide rate 20 false", "slide rate 20 true"])

        click(screen, CGPoint(x: 390, y: 290))
        XCTAssertNil(screen.hostMenu)
        XCTAssertEqual(delivered().last, "close")
    }

    func testExtremeSpeedSliderAndFollowAfterDrag() throws {
        let screen = try open("Rect().fillWidth().fillHeight()")
        let speed: Value = .record(["icon": .string("menu_speed"), "min": .int(0), "max": .double(1e300), "value": .double(1e300)])
        screen.showMenu([.record(["slider": speed]), .record(["title": .string("Speed"), "follow": .string("x")])]) { _ in }
        let menu = try XCTUnwrap(screen.hostMenu)
        let level = try XCTUnwrap(menu.levels.first)
        let slider = try XCTUnwrap(level.rows.first?.item.slider)
        XCTAssertEqual(slider.value, 1e300)
        screen.frame(size, scale: 1, time: 0.1)

        let track = level.sliderTrack(of: 0, slider: slider, rightToLeft: false)
        let middle = CGPoint(x: track.midX, y: track.midY)
        screen.down(CGPoint(x: track.minX, y: track.midY), button: 0, clicks: 1, modifiers: 0)
        screen.move(middle, held: true)
        screen.up(middle, button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(menu.latestSlide, 5e299)
        screen.frame(size, scale: 1, time: 0.2)
    }

    func testAScreenReaderMovesASliderRowAndPicksATile() throws {
        let screen = try open("""
        on picked(id) { emit("pick", id) }
        on slid(id, v, final) { emit("slide", id, round(v * 100), final) }
        Rect().fillWidth().fillHeight().onMenu {
            ui.menu("picked", [
                ["title": "Speed", "id": "rate", "slider": ["min": 0, "max": 2, "value": 1, "icon": "menu_speed"]],
                ["title": "1.0x", "follow": "x"],
                ["title": "Volume", "id": "volume", "slider": ["value": 0.8]],
                ["title": "Reactions", "header": true],
                ["strip": [["id": "like", "label": "Like", "media": "emoji:like"], ["media": "emoji:love"], ["id": "wow", "media": "emoji:wow"]]]
            ], "", ["slide": "slid"])
        }
        """)
        click(screen, CGPoint(x: 40, y: 20), button: 1)
        func node(_ label: String) throws -> Access.Node { try XCTUnwrap(screen.accessNodes().first { $0.label == label }) }
        let nodes = screen.accessNodes()
        XCTAssertEqual(nodes.map(\.label), ["Speed", "1.0x", "Volume", "Reactions", "Like", "wow"])
        XCTAssertEqual(nodes.map(\.value), ["1.0x", "", "80%", "", "", ""])
        XCTAssertEqual(nodes.map(\.role), [.slider, .text, .slider, .text, .button, .button])
        XCTAssertEqual(nodes.map(\.enabled), Array(repeating: true, count: 6))
        XCTAssertEqual(Set(nodes.map(\.part)).count, 6)
        XCTAssertEqual(nodes.first?.range?.value, 1)
        screen.perform(try node("Speed"), .increment, value: .nan, text: "")
        XCTAssertEqual(delivered(), ["slide rate 110 true"])
        XCTAssertEqual(try XCTUnwrap(try node("Speed").range).value, 1.1, accuracy: 0.001)
        XCTAssertEqual(try node("Speed").value, "1.1x")
        XCTAssertNoThrow(try node("1.1x"))
        screen.perform(try node("Speed"), .edit, value: 9, text: "")
        screen.perform(try node("Speed"), .increment, value: .nan, text: "")
        XCTAssertEqual(delivered(), ["slide rate 110 true", "slide rate 200 true"])
        screen.perform(try node("wow"), .press, value: .nan, text: "")
        XCTAssertNil(screen.hostMenu)
        XCTAssertEqual(delivered().last, "pick wow")
    }

    func testSliderOnChangeHandlerRunsWithoutOptionsSlideAndInAsyncMenu() throws {
        let screen = try open("""
        on rateChanged(v, final) { emit("rate", round(v * 100), final) }
        Rect().fillWidth().fillHeight().onTap {
            let picked = await ui.menu([
                ["title": "Speed", "id": "s", "slider": ["min": 0, "max": 2, "value": 1, "onChange": "rateChanged"]],
                ["title": "Done", "id": "done"]
            ])
            emit("done", picked ?? "none")
        }
        """)
        click(screen, CGPoint(x: 30, y: 20))
        let level = try XCTUnwrap(screen.hostMenu?.levels.first)
        XCTAssertEqual(level.rows.count, 2)
        let rowFrame = level.frame(of: 0)
        let rightEnd = CGPoint(x: rowFrame.maxX - 18, y: rowFrame.midY)
        screen.down(rightEnd, button: 0, clicks: 1, modifiers: 0)
        screen.up(rightEnd, button: 0, clicks: 1, modifiers: 0)
        XCTAssertNotNil(screen.hostMenu)
        XCTAssertEqual(delivered(), ["rate 200 false", "rate 200 true"])
        click(screen, try middle(screen, 0, 1))
        XCTAssertNil(screen.hostMenu)
        XCTAssertEqual(delivered(), ["rate 200 false", "rate 200 true", "done done"])
    }

    func testVolumeSliderSwitchesToMutedIconAtMinimum() throws {
        let screen = try open("""
        on picked(id) { emit("pick", id) }
        on vol(id, v, final) { emit("vol", round(v * 100), final) }
        Rect().fillWidth().fillHeight().onMenu {
            ui.menu("picked", [
                ["title": "Volume", "id": "vol", "slider": ["min": 0, "max": 1, "value": 0.5, "icon": "menu_speaker", "mutedIcon": "menu_speaker_muted"]],
                "Mute"
            ], "", ["slide": "vol"])
        }
        """)
        var drawn: [String] = []
        screen.painter.art = { name, _, _ in
            drawn.append(name)
            return true
        }
        click(screen, CGPoint(x: 30, y: 20), button: 1)
        let level = try XCTUnwrap(screen.hostMenu?.levels.first)
        XCTAssertEqual(level.rows.count, 2)
        screen.frame(size, scale: 1, time: 0.1)
        XCTAssertTrue(drawn.contains("menu_speaker"))
        XCTAssertFalse(drawn.contains("menu_speaker_muted"))

        let rowFrame = level.frame(of: 0)
        let leftEnd = CGPoint(x: rowFrame.minX + 44, y: rowFrame.midY)
        screen.down(leftEnd, button: 0, clicks: 1, modifiers: 0)
        screen.up(leftEnd, button: 0, clicks: 1, modifiers: 0)
        drawn = []
        screen.frame(size, scale: 1, time: 0.2)
        XCTAssertTrue(drawn.contains("menu_speaker_muted"))
        XCTAssertFalse(drawn.contains("menu_speaker"))
    }

    func testStripRowDrawsTilesAndPicksClickedTile() throws {
        let screen = try open("""
        on picked(id) { emit("pick", id) }
        Rect().fillWidth().fillHeight().onMenu {
            ui.menu("picked", [
                ["title": "Reactions", "strip": [["id": "like", "media": "emoji:like", "size": 26], ["id": "love", "media": "emoji:love", "size": 26]]],
                ["separator": true],
                ["title": "Reply", "id": "reply"]
            ])
        }
        """)
        var drawn: [(String, CGRect)] = []
        screen.painter.art = { name, _, rect in
            drawn.append((name, rect))
            return true
        }
        click(screen, CGPoint(x: 30, y: 20), button: 1)
        let level = try XCTUnwrap(screen.hostMenu?.levels.first)
        XCTAssertEqual(level.rows.count, 3)
        XCTAssertTrue(screen.takes("down", modifiers: 0))
        XCTAssertEqual(screen.hostMenu?.levels.first?.selected, 2)

        screen.frame(size, scale: 1, time: 0.1)
        let like = try XCTUnwrap(drawn.first { $0.0 == "emoji:like" }?.1)
        let love = try XCTUnwrap(drawn.first { $0.0 == "emoji:love" }?.1)
        XCTAssertEqual(like.size, CGSize(width: 26, height: 26))
        XCTAssertGreaterThan(love.minX, like.maxX)

        click(screen, CGPoint(x: love.midX, y: love.midY))
        XCTAssertNil(screen.hostMenu)
        XCTAssertEqual(delivered(), ["pick love"])
    }

    func testHoverEventFiresAfterDelayAndCancelsOnLeaveOrKey() throws {
        let screen = try open("""
        on picked(id) { emit("pick", id) }
        on hovered(id) { emit("hover", id) }
        Rect().fillWidth().fillHeight().onMenu {
            ui.menu("picked", [
                ["title": "Note", "id": "note", "hover": true],
                ["title": "Silent", "id": "silent"],
                ["title": "More", "id": "more", "items": [["title": "Chime", "id": "chime", "hover": true]]]
            ], "hovered")
        }
        """)
        click(screen, CGPoint(x: 40, y: 30), button: 1)
        let note = try middle(screen, 0, 0), silent = try middle(screen, 0, 1)
        screen.move(note, held: false)
        screen.frame(size, scale: 1, time: 0.4)
        XCTAssertEqual(delivered(), [])
        screen.frame(size, scale: 1, time: 0.55)
        XCTAssertEqual(delivered(), ["hover note"])

        screen.move(CGPoint(x: note.x + 2, y: note.y), held: false)
        screen.frame(size, scale: 1, time: 1.2)
        XCTAssertEqual(delivered(), ["hover note"])

        screen.move(silent, held: false)
        screen.frame(size, scale: 1, time: 2.0)
        XCTAssertEqual(delivered(), ["hover note"])

        screen.move(note, held: false)
        screen.frame(size, scale: 1, time: 2.3)
        screen.move(CGPoint(x: 380, y: 280), held: false)
        screen.frame(size, scale: 1, time: 3.0)
        XCTAssertEqual(delivered(), ["hover note"])

        screen.move(note, held: false)
        screen.frame(size, scale: 1, time: 3.2)
        XCTAssertTrue(screen.takes("down", modifiers: 0))
        screen.frame(size, scale: 1, time: 4.0)
        XCTAssertEqual(delivered(), ["hover note"])

        screen.move(try middle(screen, 0, 2), held: false)
        screen.frame(size, scale: 1, time: 4.3)
        XCTAssertEqual(screen.hostMenu?.levels.count, 2)
        screen.move(try middle(screen, 1, 0), held: false)
        screen.frame(size, scale: 1, time: 4.9)
        XCTAssertEqual(delivered(), ["hover note", "hover chime"])
    }

    func testTrailingAnchorPlacesMenuAtAnchorEdgeInLTRAndRTL() throws {
        let source = """
        on picked(id) { emit("pick", id) }
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 48, height: 37).margin(leading: 260, top: 20).id("account-edit")
            Rect().fillWidth().fillHeight().onMenu {
                ui.menu("picked", ["Add", "Edit"], "", ["trailingAnchor": "account-edit", "anchorX": 48, "anchorY": 37])
            }
        }
        """
        let ltr = try open(source)
        click(ltr, CGPoint(x: 40, y: 200), button: 1)
        let ltrFrame = try XCTUnwrap(ltr.hostMenu?.levels.first?.frame)
        XCTAssertEqual(ltrFrame.maxX, 308, accuracy: 0.5)
        XCTAssertEqual(ltrFrame.minY, 57, accuracy: 0.5)

        let rtl = try open(source, rightToLeft: true)
        click(rtl, CGPoint(x: 350, y: 200), button: 1)
        let rtlFrame = try XCTUnwrap(rtl.hostMenu?.levels.first?.frame)
        XCTAssertEqual(rtlFrame.minX, 92, accuracy: 0.5)
        XCTAssertEqual(rtlFrame.minY, 57, accuracy: 0.5)
    }

    func testAMenuHangsOnThePictureOfAPaddedAnchor() throws {
        let screen = try open("""
        on picked(id) { emit("pick", id) }
        ZStack(alignment: .topLeading) {
            Image("").frame(width: 120, height: 40).padding(leading: 40, top: 10).margin(leading: 180, top: 20).id("face")
            Rect().fillWidth().fillHeight().onMenu { ui.menu("picked", ["Add", "Edit"], "", ["trailingAnchor": "face", "anchorX": 80, "anchorY": 30]) }
        }
        """)
        click(screen, CGPoint(x: 40, y: 200), button: 1)
        let frame = try XCTUnwrap(screen.hostMenu?.levels.first?.frame)
        XCTAssertEqual(frame.maxX, 300, accuracy: 0.5)
        XCTAssertEqual(frame.minY, 60, accuracy: 0.5)
    }

    func testScrollNearBottomTriggersOptionsMoreOncePerPageAndForSubmenu() throws {
        let screen = try open("""
        state countItems = 40
        func list(n) { return map(range(n), i => ["title": "Row " + str(i), "id": i]) }
        on picked(id) { emit("pick", id) }
        on loadMore(target) {
            emit("more", target ?? "root")
            if target == nil && countItems == 40 {
                countItems = 60
                ui.menuUpdate(list(60))
            }
        }
        Rect().fillWidth().fillHeight().onMenu { ui.menu("picked", list(countItems), "", ["more": "loadMore"]) }
        """)
        click(screen, CGPoint(x: 40, y: 20), button: 1)
        let level = try XCTUnwrap(screen.hostMenu?.levels.first)
        let inside = CGPoint(x: level.frame.midX, y: level.frame.midY)

        XCTAssertTrue(screen.scroll(inside, dx: 0, dy: -40, precise: false))
        XCTAssertEqual(delivered(), [])

        XCTAssertTrue(screen.scroll(inside, dx: 0, dy: -2000, precise: false))
        XCTAssertEqual(delivered(), ["more root"])
        XCTAssertEqual(screen.hostMenu?.levels.first?.rows.count, 60)

        XCTAssertTrue(screen.scroll(inside, dx: 0, dy: -2000, precise: false))
        XCTAssertEqual(delivered(), ["more root", "more root"])

        XCTAssertTrue(screen.scroll(inside, dx: 0, dy: -200, precise: false))
        XCTAssertEqual(delivered(), ["more root", "more root"])

        let subScreen = try open("""
        on picked(id) { emit("pick", id) }
        on loadMore(target) { emit("more", target ?? "root") }
        Rect().fillWidth().fillHeight().onMenu {
            ui.menu("picked", [["title": "Readers", "id": "readers", "items": map(range(40), i => "User " + str(i))]], "", ["more": "loadMore"])
        }
        """)
        events = []
        click(subScreen, CGPoint(x: 40, y: 20), button: 1)
        subScreen.move(try middle(subScreen, 0, 0), held: false)
        subScreen.frame(size, scale: 1, time: 0.25)
        let sub = try XCTUnwrap(subScreen.hostMenu?.levels[1])
        XCTAssertTrue(subScreen.scroll(CGPoint(x: sub.frame.midX, y: sub.frame.midY), dx: 0, dy: -2000, precise: false))
        XCTAssertEqual(delivered(), ["more readers"])
    }

    func testFullTitleOmitEmptySubtitleAccessoryAndSpans() throws {
        let longTitle = "This is a deliberately long menu item title that exceeds thirty characters"
        let truncated = try open("""
        on picked(id) { emit("pick", id) }
        Rect().fillWidth().fillHeight().onMenu { ui.menu("picked", [["title": "\(longTitle)", "id": "a"]]) }
        """)
        click(truncated, CGPoint(x: 10, y: 10), button: 1)
        let truncWidth = try XCTUnwrap(truncated.hostMenu?.levels.first?.frame.width)

        let screen = try open("""
        on picked(id) { emit("pick", id) }
        Rect().fillWidth().fillHeight().onMenu {
            ui.menu("picked", [
                ["title": "\(longTitle)", "id": "full", "full": true],
                ["title": "Empty", "id": "empty", "omitEmpty": true, "items": []],
                ["title": "Broken", "id": "bad", "slider": ["min": 2, "max": 1]],
                ["title": "Account", "id": "sub", "subtitle": "Secondary info"],
                ["title": "Loading", "id": "spin", "accessory": ["spinner": true, "width": 16, "height": 16]],
                ["title": "Unread", "id": "cnt", "accessory": ["text": "3"]],
                ["id": "rich", "spans": [["text": "Bold", "weight": "bold", "color": "accent"], ["text": " item"]]]
            ])
        }
        """)
        click(screen, CGPoint(x: 10, y: 10), button: 1)
        let level = try XCTUnwrap(screen.hostMenu?.levels.first)
        XCTAssertEqual(level.rows.count, 5)
        XCTAssertEqual(level.entries.map(\.title), [longTitle, "Account", "Loading", "Unread", "Bold item"])
        XCTAssertGreaterThan(level.frame.width, truncWidth)
        XCTAssertNotNil(level.rows[1].detail)

        screen.frame(size, scale: 1, time: 0.1)
        click(screen, try middle(screen, 0, 4))
        XCTAssertEqual(delivered(), ["pick rich"])
    }

    func testRTLStripAndSliderMirrorHorizontally() throws {
        let screen = try open("""
        on picked(id) { emit("pick", id) }
        on slid(id, v, final) { emit("slide", round(v * 100), final) }
        Rect().fillWidth().fillHeight().onMenu {
            ui.menu("picked", [
                ["title": "Strip", "strip": [["id": "first", "media": "emoji:one", "size": 26], ["id": "second", "media": "emoji:two", "size": 26]]],
                ["title": "Volume", "id": "vol", "slider": ["min": 0, "max": 1, "value": 0.5]]
            ], "", ["slide": "slid"])
        }
        """, rightToLeft: true)
        var drawn: [(String, CGRect)] = []
        screen.painter.art = { name, _, rect in
            drawn.append((name, rect))
            return true
        }
        click(screen, CGPoint(x: 350, y: 20), button: 1)
        let level = try XCTUnwrap(screen.hostMenu?.levels.first)
        XCTAssertEqual(level.rows.count, 2)
        screen.frame(size, scale: 1, time: 0.1)
        let first = try XCTUnwrap(drawn.first { $0.0 == "emoji:one" }?.1)
        let second = try XCTUnwrap(drawn.first { $0.0 == "emoji:two" }?.1)
        XCTAssertGreaterThan(first.minX, second.maxX)

        let sliderRow = level.frame(of: 1)
        let leftEdge = CGPoint(x: sliderRow.minX + 18, y: sliderRow.midY)
        screen.down(leftEdge, button: 0, clicks: 1, modifiers: 0)
        screen.up(leftEdge, button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(delivered(), ["slide 100 false", "slide 100 true"])

        click(screen, CGPoint(x: first.midX, y: first.midY))
        XCTAssertEqual(delivered(), ["slide 100 false", "slide 100 true", "pick first"])
    }

    func testSpansDrawsCustomEmojiAndInlineImageAttachments() throws {
        let screen = try open("""
        on picked(id) { emit("pick", id) }
        Rect().fillWidth().fillHeight().onMenu {
            ui.menu("picked", [
                ["title": "Work", "spans": [["text": "*", "emoji": "emoji:5373001317042101552:still", "color": "text"], ["text": " Work", "color": "text"]], "id": ["folder", 1], "checked": true],
                ["title": "Star", "spans": [["text": "#", "image": "inline:star"], ["text": " Star"]], "id": ["folder", 2]]
            ])
        }
        """)
        var drawn: [(String, CGRect)] = []
        screen.painter.art = { name, _, rect in
            drawn.append((name, rect))
            return true
        }
        click(screen, CGPoint(x: 20, y: 20), button: 1)
        let level = try XCTUnwrap(screen.hostMenu?.levels.first)
        XCTAssertEqual(level.rows.count, 2)
        screen.frame(size, scale: 1, time: 0.1)
        let emojiRect = try XCTUnwrap(drawn.first { $0.0 == "emoji:5373001317042101552:still" }?.1)
        let inlineRect = try XCTUnwrap(drawn.first { $0.0 == "inline:star" }?.1)
        XCTAssertGreaterThan(emojiRect.width, 0)
        XCTAssertGreaterThan(emojiRect.height, 0)
        XCTAssertTrue(level.frame(of: 0).intersects(emojiRect))
        XCTAssertGreaterThan(inlineRect.width, 0)
        XCTAssertTrue(level.frame(of: 1).intersects(inlineRect))

        var hostedNames: [String] = []
        screen.painter.art = nil
        screen.images.host = { name, _ in
            hostedNames.append(name)
            return HostPicture(id: 0)
        }
        screen.frame(size, scale: 1, time: 0.2)
        XCTAssertTrue(hostedNames.contains("emoji:5373001317042101552:still"))
        XCTAssertTrue(hostedNames.contains("inline:star"))
    }

    func testWindowExitCancelsHoverWithoutClosingMenuOrMovingActiveSlider() throws {
        let screen = try open("""
        on picked(id) { emit("pick", id) }
        on hovered(id) { emit("hover", id) }
        on slid(id, v, final) { emit("slide", id, round(v * 100), final) }
        Rect().fillWidth().fillHeight().onMenu {
            ui.menu("picked", [
                ["title": "Sound", "id": "sound", "items": [
                    ["title": "Note", "id": ["sound", "modern:0"], "hover": true],
                    ["title": "Default", "id": ["sound", "default"], "hover": true]
                ]],
                ["title": "Reactions", "strip": [["id": "like", "media": "emoji:like", "size": 26]]],
                ["title": "Volume", "id": "vol", "slider": ["min": 0, "max": 1, "value": 0.5]]
            ], "hovered", ["slide": "slid"])
        }
        """)
        click(screen, CGPoint(x: 20, y: 20), button: 1)
        screen.move(try middle(screen, 0, 0), held: false)
        screen.frame(size, scale: 1, time: 0.25)
        XCTAssertEqual(screen.hostMenu?.levels.count, 2)

        let note = try middle(screen, 1, 0)
        screen.move(note, held: false)
        screen.frame(size, scale: 1, time: 0.55)
        XCTAssertEqual(delivered(), [])
        screen.exit()
        XCTAssertNotNil(screen.hostMenu)
        XCTAssertNil(screen.hostMenu?.levels[1].selected)
        screen.frame(size, scale: 1, time: 1.5)
        XCTAssertEqual(delivered(), [])

        screen.move(note, held: false)
        screen.frame(size, scale: 1, time: 2.1)
        XCTAssertEqual(delivered(), ["hover [sound, modern:0]"])

        let level = try XCTUnwrap(screen.hostMenu?.levels.first)
        XCTAssertEqual(level.rows.count, 3)
        guard level.rows.count == 3 else { return }
        let sliderRow = level.frame(of: 2)
        let midPoint = CGPoint(x: sliderRow.midX, y: sliderRow.midY)
        let rightPoint = CGPoint(x: sliderRow.maxX - 18, y: sliderRow.midY)
        screen.move(midPoint, held: false)
        screen.down(midPoint, button: 0, clicks: 1, modifiers: 0)
        let afterPress = delivered()
        XCTAssertEqual(afterPress.count, 2)
        screen.exit()
        XCTAssertNotNil(screen.hostMenu)
        XCTAssertEqual(delivered(), afterPress)

        screen.move(rightPoint, held: true)
        screen.up(rightPoint, button: 0, clicks: 1, modifiers: 0)
        XCTAssertNotNil(screen.hostMenu)
        XCTAssertEqual(delivered().suffix(2), ["slide vol 100 false", "slide vol 100 true"])
    }

    func testOnlyAnEmojiOfAReactionIsWrittenAsText() throws {
        func texts(_ reaction: String) throws -> Int {
            let screen = try Screen(document: LoomCompiler.compile("Media(\"chat-reaction-emoji:\(reaction)\").frame(width: 16, height: 16)"), title: "", size: size, state: [:])
            screen.type.recorded = []
            screen.frame(size, scale: 1, time: 0)
            return try XCTUnwrap(screen.type.recorded).count
        }
        for emoji in ["🔥", "👍🏽", "❤️", "👩‍💻"] { XCTAssertEqual(try texts(emoji), 1, emoji) }
        for name in ["bubble.12.sticker.16.0.👍.", "chathost:e:12:loop", ""] { XCTAssertEqual(try texts(name), 0, name) }
    }

    func testHostOnlySliderAndStripIconsAndMediaDrawThroughPainter() throws {
        let screen = try open("""
        on picked(id) { emit("pick", id) }
        on vol(id, v, final) { emit("vol", round(v * 100), final) }
        Rect().fillWidth().fillHeight().onMenu {
            ui.menu("picked", [
                ["title": "Volume", "id": "vol", "slider": ["min": 0, "max": 1, "value": 0.5, "icon": "menu_speaker", "mutedIcon": "menu_speaker_muted"]],
                ["title": "Strip", "strip": [
                    ["id": "like", "media": "emoji:like", "size": 26],
                    ["id": "fire", "media": "chat-reaction-emoji:🔥", "size": 26],
                    ["id": "more", "icon": "menu_expand", "size": 26]
                ]]
            ], "", ["slide": "vol"])
        }
        """)
        var requested: [String] = []
        screen.images.host = { name, _ in
            requested.append(name)
            if ["menu_speaker", "lottie:menu_speaker_muted", "emoji:like", "lottie:menu_expand"].contains(name) {
                return HostPicture(id: 0)
            }
            return nil
        }
        click(screen, CGPoint(x: 20, y: 20), button: 1)
        let level = try XCTUnwrap(screen.hostMenu?.levels.first)
        screen.frame(size, scale: 1, time: 0.1)
        XCTAssertTrue(requested.contains("menu_speaker"))
        XCTAssertFalse(requested.contains("lottie:menu_speaker"))
        XCTAssertTrue(requested.contains("emoji:like"))
        XCTAssertTrue(requested.contains("menu_expand"))
        XCTAssertTrue(requested.contains("lottie:menu_expand"))

        requested = []
        let rowFrame = level.frame(of: 0)
        let leftEnd = CGPoint(x: rowFrame.minX + 44, y: rowFrame.midY)
        screen.down(leftEnd, button: 0, clicks: 1, modifiers: 0)
        screen.up(leftEnd, button: 0, clicks: 1, modifiers: 0)
        screen.frame(size, scale: 1, time: 0.2)
        XCTAssertTrue(requested.contains("menu_speaker_muted"))
        XCTAssertTrue(requested.contains("lottie:menu_speaker_muted"))
    }
}
