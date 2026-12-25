#if LOOM_PORTABLE
import LoomCompiler
import LoomCore

enum CodeEditorDocument {
    static let document: Document = {
        do { return try LoomCompiler.compile(source) } catch { fatalError("\(error)") }
    }()

    static let source = #"""
    state width = 0
    state height = 0
    state contentHeight = 0
    state y = 0
    state gutter = 40
    state rows = []
    state numbers = []
    state fills = []
    state boxes = []
    state waves = []
    state swatches = []
    state notes = []
    state caret = ["x": 0, "y": 0, "shown": false]
    state caretMoves = 0
    state text = ""
    state selection = [0, 0]
    state editable = true
    state completions = []
    state completionFrame = ["x": 0, "y": 0, "w": 0, "h": 0, "list": 0]
    state selected = 0
    state detail = []
    state help = []
    state finding = false
    state query = ""
    state found = ""
    state helpFrame = ["x": 0, "y": 0, "w": 0, "h": 0]

    on fieldKey(name, id, send, modifiers) {
        if id == "find.query" { emit("findKey", name, modifiers) } else { emit("key", name, modifiers) }
    }

    component FindButton(icon, label, action) {
        Button { Image(icon).frame(width: 12, height: 12).color(.secondary) }.onTap { emit("find", action) }
            .frame(width: 24, height: 24).hoverColor(.surface).cornerRadius(6).accessibility(label, role: "button").id("find.\(action)")
    }

    component Badge(badge) {
        Text(badge.text).font(size: 9, weight: .semibold).color(badge.color).lineLimit(1).padding(h: 5, v: 2)
            .background(badge.plate).cornerRadius(4)
    }

    component Blocks(blocks) {
        VStack(alignment: .leading, spacing: 7) {
            for block in blocks key block.id {
                if block.kind == "badges" {
                    HStack(spacing: 5) { for badge in block.badges key badge.text { Badge(badge) } }
                } else {
                    Text(spans: block.spans).fillWidth()
                }
            }
        }
    }

    ZStack(alignment: .topLeading) {
        ScrollView(offset: $y) {
            ZStack(alignment: .topLeading) {
                Rect().fill(.gutter).frame(width: gutter - 1, height: contentHeight).onTap { emit("gutter", y) }.id("gutter")
                Rect().fill(.separator).frame(width: 1, height: contentHeight).offset(x: gutter - 1)
                for fill in fills key fill.id {
                    Rect().fill(fill.color).cornerRadius(fill.radius).frame(width: fill.w, height: fill.h).offset(x: fill.x, y: fill.y)
                }
                for box in boxes key box.id {
                    Rect().fill(.bracketFill).cornerRadius(3).border(.bracketBorder, 1).frame(width: box.w, height: box.h).offset(x: box.x, y: box.y)
                }
                for number in numbers key number.id {
                    Text(number.text).font(size: 10.5, weight: number.weight).monospaced("digits").color(number.color).textAlign(.trailing)
                        .frame(width: gutter - 9, height: 19).offset(y: number.y)
                }
                for row in rows key row.id {
                    Text(spans: row.spans).font(size: 12.5).monospaced().lineLimit(1).frame(height: 19).offset(x: row.x, y: row.y)
                }
                for wave in waves key wave.id {
                    Path(wave.path).border(wave.color, 1.25).frame(width: wave.w, height: 3).offset(x: wave.x, y: wave.y)
                }
                for swatch in swatches key swatch.id {
                    Rect().fill(swatch.color).cornerRadius(3).border(.swatchBorder, 0.75).frame(width: 11, height: 11).offset(x: swatch.x, y: swatch.y)
                }
                for note in notes key note.id {
                    Text(note.text).font(size: 10.5, weight: .medium).color(note.color).lineLimit(1).padding(h: 7).frame(height: 16)
                        .background(note.plate).cornerRadius(4).border(note.border, 0.75).frame(maxWidth: note.w).offset(x: note.x, y: note.y)
                }
                if caret.shown {
                    Rect().fill(.accent).frame(width: 1.5, height: 17).offset(x: caret.x, y: caret.y + 1)
                        .keyframes(opacity: [1, 1, 0, 0], times: [0, 0.5, 0.5, 1], duration: 1.06, repeat: true, restart: caretMoves).id("caret")
                }
                KeyEntry(text: text, selection: selection).frame(width: max(0, width - gutter), height: contentHeight).offset(x: gutter)
                    .cursor("iBeam").accessibility(label: "Loom code editor")
                    .onChange { emit("edit", newValue) }
                    .onTap { emit("key", "return", []) }
                    .onHover { emit("hover", hovering, x, y) }
                    .id("code")
            }.frame(width: width, height: contentHeight)
        }.onChange { emit("scrolled") }.frame(width: width, height: height).id("scroll")

        if finding {
            HStack(spacing: 4) {
                TextField("Find", text: $query).font(size: 12).grow().onChange { emit("query", newValue) }.onTap { emit("find", "next") }.id("find.query")
                Text(found).font(size: 11).color(.secondary).lineLimit(1).id("find.count")
                FindButton("chevron.up", "Previous match", "previous")
                FindButton("chevron.down", "Next match", "next")
                FindButton("xmark", "Close find", "close")
            }.padding(h: 8, v: 5).frame(width: min(340, width)).background(.card).cornerRadius(9).border(.separator, 1)
                .shadow(color: "#00000040", radius: 12, y: 4).offset(x: max(0, width - 352), y: 8).id("find")
        }

        if count(completions) > 0 {
            HStack(alignment: .top, spacing: 0) {
                ScrollView {
                    VStack(spacing: 0) {
                        for item in completions key item.id {
                            HStack(spacing: 8) {
                                Badge(item.badge)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(spans: item.id == selected ? item.selectedTitle : item.title).lineLimit(1)
                                    if item.summary != "" {
                                        Text(item.summary).font(size: 10.5).color(item.id == selected ? .accentText : .secondary).lineLimit(1)
                                    }
                                }.grow()
                                for badge in item.trust key badge.text { Badge(badge) }
                            }.padding(h: 8).frame(height: 40).fillWidth()
                                .background(item.id == selected ? .listSelection : .clear).cornerRadius(6)
                                .onTap { emit("pick", item.id) }.focusable(false).accessibility(item.label, role: "button").id("completion.\(item.id)")
                        }
                    }.fillWidth()
                }.frame(width: completionFrame.list, height: completionFrame.h - 8).padding(v: 4).id("completions")
                if count(detail) > 0 && completionFrame.w > completionFrame.list {
                    Rect().fill(.separator).frame(width: 1, height: completionFrame.h)
                    ScrollView { Blocks(detail).padding(12) }.frame(width: completionFrame.w - completionFrame.list - 1, height: completionFrame.h).id("detail")
                }
            }.frame(width: completionFrame.w, height: completionFrame.h).background(.card).cornerRadius(9).border(.separator, 1)
                .shadow(color: "#00000040", radius: 12, y: 4).offset(x: completionFrame.x, y: completionFrame.y).id("popup")
        }

        if count(help) > 0 {
            ScrollView {
                Blocks(help).padding(10).fillWidth().id("help.content")
            }.frame(width: helpFrame.w, height: helpFrame.h).background(.card).cornerRadius(9).border(.separator, 1)
                .shadow(color: "#00000040", radius: 12, y: 4).offset(x: helpFrame.x, y: helpFrame.y).id("help")
        }
    }.frame(width: width, height: height).background(.editorBg)
    """#
}
#endif
