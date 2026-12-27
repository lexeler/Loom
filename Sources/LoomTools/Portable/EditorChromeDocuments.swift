import LoomCore

public enum LoomToolbarActionState: String, Equatable {
    case idle
    case running
    case passed
    case failed
    case disabled
}

public struct LoomEditorToolbarState: Equatable {
    public var run: LoomToolbarActionState = .idle
    public var test: LoomToolbarActionState = .idle
    public var build: LoomToolbarActionState = .idle
    public var export: LoomToolbarActionState = .idle
    public var install: LoomToolbarActionState = .disabled
    public var installTitle: String = "Install"
    public var testSummary: String = ""

    public init() {}

    func apply(to set: (String, Value) -> Void) {
        set("runState", .string(run.rawValue))
        set("testState", .string(test.rawValue))
        set("testBadge", .string(testSummary))
        set("buildState", .string(build.rawValue))
        set("exportState", .string(export.rawValue))
        set("installState", .string(install.rawValue))
        set("installTitle", .string(installTitle))
    }
}

enum EditorChromeDocuments {
    static let consentGate = #"""
    state title = ""
    state detail = ""

    VStack(spacing: 10, alignment: .center) {
        Spacer()
        ZStack(alignment: .center) {
            Circle().frame(width: 56, height: 56).fill(.orangeSoft)
            Image("lock.shield").frame(width: 26, height: 26).color(.orange)
        }.frame(width: 56, height: 56)
        Text(title).font(size: 15, weight: .semibold).color(.text).textAlign(.center).frame(maxWidth: 360).id("consent.title")
        Text(detail).font(size: 12).color(.secondary).textAlign(.center).lineLimit(6).frame(maxWidth: 360).id("consent.detail")
        Button {
            Text("Review Permissions").font(size: 13, weight: .semibold).color(.accentText).padding(h: 16, v: 7)
        }.onTap { emit("review") }
            .background(.accent)
            .cornerRadius(8)
            .cursor("pointingHand")
            .accessibility("Review Permissions", role: "button")
            .id("consent.review")
            .margin(top: 6)
        Spacer()
    }.fillWidth().fillHeight().padding(24).background(.editorBg)
    """#

    static let toolbar = #"""
    state leadingInset = 12
    state title = ""
    state subtitle = ""
    state dirty = false
    state trust = "user"
    state runState = "idle"
    state testState = "idle"
    state testBadge = ""
    state buildState = "idle"
    state exportState = "idle"
    state installState = "disabled"
    state installTitle = "Install"
    state showRevert = false
    state showLive = false
    state liveOn = false
    state minimapOn = false
    state libraryOn = false
    state showAssistant = true
    state assistantTip = "Ask the AI Assistant with Loom context (⌘K)"
    state assistantOn = false
    state panelOpen = true
    state focusOn = false

    func actionBg(s) = s == "running" ? "accentSoft" : (s == "passed" ? "greenSoft" : (s == "failed" ? "redSoft" : "surface"))
    func actionFg(s) = s == "running" ? "accent" : (s == "passed" ? "green" : (s == "failed" ? "red" : (s == "disabled" ? "muted" : "text")))
    func trustBg(t) = t == "app" ? "greenSoft" : (t == "user" ? "orangeSoft" : "redSoft")
    func trustFg(t) = t == "app" ? "green" : (t == "user" ? "orange" : "red")

    component IconToggle(icon, active, tip, label, action) {
        Button {
            ZStack {
                Image(icon).frame(width: 14, height: 14).color(active ? .accent : .secondary)
            }.frame(width: 28, height: 28)
        }.onTap { emit("action", action) }
            .background(active ? .accentSoft : .clear)
            .hoverColor(active ? .accentSoft : .surface)
            .cornerRadius(8)
            .cursor("pointingHand")
            .tooltip(tip)
            .accessibility(label, role: "button", help: tip)
            .id("tb.\(action)")
    }

    component ActionPill(icon, label, stateName, badge, tip, action) {
        Button {
            HStack(spacing: 5) {
                if stateName == "running" {
                    Spinner().frame(width: 11, height: 11)
                } else {
                    Image(icon).frame(width: 11, height: 11).color(actionFg(stateName))
                }
                Text(label).font(size: 12, weight: .medium).color(actionFg(stateName))
                if badge != "" {
                    Text(badge).font(size: 10, weight: .semibold).monospaced("digits").color(actionFg(stateName))
                }
            }.padding(h: 9, v: 5)
        }.onTap { emit("action", action) }
            .background(actionBg(stateName))
            .hoverColor(.surfaceStrong)
            .cornerRadius(8)
            .disabled(stateName == "disabled")
            .opacity(stateName == "disabled" ? 0.50 : 1)
            .cursor("pointingHand")
            .tooltip(tip)
            .accessibility(label, role: "button", help: tip)
            .id("tb.\(action)")
    }

    HStack(spacing: 6) {
        if leadingInset > 12 {
            Rect().frame(width: leadingInset - 12, height: 1).fill(.clear)
        }
        HStack(spacing: 7) {
            Text(title).font(size: 13.5, weight: .semibold).color(.text).lineLimit(1).id("tb.title")
            if dirty {
                Circle().frame(width: 6, height: 6).fill(.accent).tooltip("Unsaved changes")
            }
            Text(trust).font(size: 10, weight: .semibold).color(trustFg(trust)).padding(h: 6, v: 2).background(trustBg(trust)).cornerRadius(5).id("tb.trust")
            Spacer()
        }.padding(h: 2, v: 0).grow(1)

        HStack(spacing: 5) {
            ActionPill(icon: "play.fill", label: "Run", stateName: runState, badge: "", tip: "Run preview or extension point", action: "run")
            ActionPill(icon: "checkmark.diamond", label: "Test", stateName: testState, badge: testBadge, tip: "Run tests (⌘R)", action: "test")
            ActionPill(icon: "hammer", label: "Build", stateName: buildState, badge: "", tip: "Build and validate", action: "build")
            ActionPill(icon: "square.and.arrow.up", label: "Export", stateName: exportState, badge: "", tip: "Export package or bytecode", action: "export")
            if installState != "disabled" {
                ActionPill(icon: "arrow.down.circle", label: installTitle, stateName: installState, badge: "", tip: "Install plugin or apply override (⌘S)", action: "install")
            }
        }

        Rect().frame(width: 1, height: 18).fill(.separator).padding(h: 2, v: 0)

        HStack(spacing: 2) {
            if showLive {
                Button {
                    HStack(spacing: 4) {
                        Circle().frame(width: 6, height: 6).fill(liveOn ? .green : .muted)
                        Text("Live").font(size: 11.5, weight: .medium).color(liveOn ? .green : .secondary)
                    }.padding(h: 8, v: 5)
                }.onTap { emit("action", "live") }
                    .background(liveOn ? .greenSoft : .clear)
                    .hoverColor(.surface)
                    .cornerRadius(8)
                    .cursor("pointingHand")
                    .tooltip("Apply every successful compile to the running screen")
                    .accessibility("Live reload", role: "button", value: liveOn ? "on" : "off")
                    .id("tb.live")
            }
            if showRevert {
                IconToggle(icon: "arrow.uturn.backward", active: false, tip: "Revert to bundled source", label: "Revert", action: "revert")
            }
            IconToggle(icon: "text.alignleft", active: false, tip: "Format code (⌃I)", label: "Format", action: "format")
            IconToggle(icon: "map", active: minimapOn, tip: "Toggle minimap", label: "Minimap", action: "minimap")
            IconToggle(icon: "books.vertical", active: libraryOn, tip: "Library browser (⌘⇧L)", label: "Library", action: "library")
            IconToggle(icon: "rectangle.bottomthird.inset.filled", active: panelOpen, tip: "Toggle bottom panel (⌘J)", label: "Bottom panel", action: "panel")
            IconToggle(icon: "arrow.up.left.and.arrow.down.right", active: focusOn, tip: "Focus mode (⌘⇧F)", label: "Focus mode", action: "focus")
            IconToggle(icon: "command", active: false, tip: "Command palette (⌘⇧P)", label: "Command palette", action: "palette")
            if showAssistant {
                Button {
                    ZStack {
                        Image("sparkles").frame(width: 14, height: 14).color(assistantOn ? .accentText : .accent)
                    }.frame(width: 28, height: 28)
                }.onTap { emit("action", "assistant") }
                    .background(assistantOn ? .accent : .accentSoft)
                    .hoverColor(assistantOn ? .accent : .surfaceStrong)
                    .cornerRadius(14)
                    .cursor("pointingHand")
                    .tooltip(assistantTip)
                    .accessibility("AI Assistant", role: "button", value: assistantOn ? "open" : "closed")
                    .id("tb.assistant")
            }
        }
    }.padding(h: 12, v: 0).fillWidth().fillHeight().background(.background)
    """#

    static let barMenu = #"""
    state items = []
    state selected = -1
    state hovered = -1
    state checks = false
    state labelWidth = 640
    func highlighted(i) = (selected >= 0 ? selected : hovered) == i
    ScrollView {
        VStack(spacing: 0) {
            for item, i in items {
                if item.separator {
                    VStack { Rect().fill(.text).opacity(0.12).frame(height: 1).fillWidth() }.frame(height: 11).padding(h: 9)
                } else {
                    HStack(spacing: 0) {
                        if checks { Text(item.checked ? "✓" : "").font(size: 13, weight: .semibold).frame(width: 14).color(highlighted(i) ? .accentText : .text) }
                        Text(item.title).font(size: 13).lineLimit(1).frame(maxWidth: labelWidth).color(highlighted(i) ? .accentText : .text)
                        Spacer()
                    }.padding(left: checks ? 5 : 9, right: 9).frame(height: 22).fillWidth()
                        .background(highlighted(i) ? .accent : .clear).cornerRadius(5)
                        .accessibility(item.title, role: "menuItem", selected: item.checked).onTap { emit("menuPick", i) }.id("menu.\(i)")
                }
            }
        }.padding(5)
    }
    """#

    static let previewBar = #"""
    state inspecting = false
    state presetTitle = "Fit"
    state presetIcon = "arrow.up.left.and.arrow.down.right"
    state zoomLabel = "100%"
    state themes = ["Day", "Night"]
    state selectedTheme = 0
    state rtl = false
    state scaleLabel = "Auto"
    state localeLabel = "Sys"
    state boundsOn = false
    state perfOn = false
    state keysOn = false
    state hasScenarios = false
    state scenarioTitle = "Live state"
    state hasBreakpoints = false
    state breakpointLabel = ""

    component MiniToggle(icon, label, active, tip, action) {
        Button {
            HStack(spacing: 4) {
                if icon != "" {
                    Image(icon).frame(width: 11, height: 11).color(active ? .accent : .secondary)
                }
                if label != "" {
                    Text(label).font(size: 11, weight: active ? .semibold : .medium).color(active ? .accent : .secondary)
                }
            }.padding(h: 6, v: 3)
        }.onTap { emit("preview", action) }
            .background(active ? .accentSoft : .clear)
            .hoverColor(active ? .accentSoft : .surface)
            .cornerRadius(6)
            .cursor("pointingHand")
            .tooltip(tip)
            .accessibility(label != "" ? label : tip, role: "button", value: active ? "on" : "off", help: tip)
            .id("pv.\(action)")
    }

    HStack(spacing: 5) {
        MiniToggle(icon: "viewfinder", label: "Inspect", active: inspecting, tip: "Pick element in preview (or ⌥-click)", action: "inspect")

        Button {
            HStack(spacing: 4) {
                Image(presetIcon).frame(width: 11, height: 11).color(.secondary)
                Text(presetTitle).font(size: 11, weight: .medium).color(.text).lineLimit(1)
                Image("chevron.down").frame(width: 8, height: 8).color(.muted)
            }.padding(h: 7, v: 3)
        }.onTap { emit("preview", "presetMenu") }
            .background(.surface)
            .hoverColor(.surfaceStrong)
            .cornerRadius(6)
            .cursor("pointingHand")
            .tooltip("Device frame and viewport preset")
            .accessibility("Viewport preset", role: "button", value: presetTitle)
            .id("pv.preset")

        HStack(spacing: 1) {
            Button {
                ZStack {
                    Image("minus").frame(width: 10, height: 10).color(.secondary)
                }.frame(width: 20, height: 20)
            }.onTap { emit("preview", "zoomOut") }.hoverColor(.surfaceStrong).cornerRadius(5).cursor("pointingHand").tooltip("Zoom out (⌘-)").accessibility("Zoom out", role: "button").id("pv.zoomOut")
            Button {
                Text(zoomLabel).font(size: 10.5, weight: .medium).monospaced("digits").color(.text).padding(h: 5, v: 3)
            }.onTap { emit("preview", "zoomReset") }.hoverColor(.surfaceStrong).cornerRadius(5).cursor("pointingHand").tooltip("Reset zoom to 100% (⌘0)").accessibility("Zoom level", role: "button", value: zoomLabel).id("pv.zoomReset")
            Button {
                ZStack {
                    Image("plus").frame(width: 10, height: 10).color(.secondary)
                }.frame(width: 20, height: 20)
            }.onTap { emit("preview", "zoomIn") }.hoverColor(.surfaceStrong).cornerRadius(5).cursor("pointingHand").tooltip("Zoom in (⌘+)").accessibility("Zoom in", role: "button").id("pv.zoomIn")
        }.padding(1).background(.surface).cornerRadius(7)

        if count(themes) >= 2 {
            HStack(spacing: 1) {
                for name, idx in themes key name {
                    Button {
                        HStack(spacing: 3) {
                            if name == "Day" || name == "Light" {
                                Image("sun.max").frame(width: 10, height: 10).color(selectedTheme == idx ? .accentText : .secondary)
                            } else if name == "Night" || name == "Dark" {
                                Image("moon").frame(width: 10, height: 10).color(selectedTheme == idx ? .accentText : .secondary)
                            }
                            Text(name).font(size: 10.5, weight: selectedTheme == idx ? .semibold : .regular).color(selectedTheme == idx ? .accentText : .secondary)
                        }.padding(h: 6, v: 3)
                    }.onTap { emit("theme", idx) }
                        .background(selectedTheme == idx ? .accent : .clear)
                        .cornerRadius(5)
                        .cursor("pointingHand")
                        .accessibility("Theme \(name)", role: "button", value: selectedTheme == idx ? "selected" : "")
                        .id("pv.theme.\(idx)")
                }
            }.padding(2).background(.surface).cornerRadius(7)
        }

        Spacer()

        if hasScenarios {
            Button {
                HStack(spacing: 3) {
                    Text(scenarioTitle).font(size: 10.5, weight: .medium).color(.text).lineLimit(1)
                    Image("chevron.down").frame(width: 8, height: 8).color(.muted)
                }.padding(h: 6, v: 3)
            }.onTap { emit("preview", "scenarioMenu") }.background(.surface).hoverColor(.surfaceStrong).cornerRadius(6).cursor("pointingHand").tooltip("Preview scenario").id("pv.scenario")
        }

        MiniToggle(icon: "", label: "RTL", active: rtl, tip: "Toggle right-to-left layout", action: "rtl")
        MiniToggle(icon: "", label: scaleLabel, active: scaleLabel != "Auto", tip: "Cycle raster scale (Auto / 1× / 2× / 3×)", action: "scale")
        MiniToggle(icon: "globe", label: localeLabel, active: localeLabel != "Sys", tip: "Cycle preview locale", action: "locale")
        MiniToggle(icon: "slider.horizontal.3", label: "", active: boundsOn || perfOn || keysOn || breakpointLabel != "", tip: "Preview overlays and debugger options", action: "optionsMenu")
        MiniToggle(icon: "arrow.counterclockwise", label: "", active: false, tip: "Reset state", action: "reset")
    }.padding(h: 10, v: 0).fillWidth().fillHeight().background(.background)
    """#

    static let statusBar = #"""
    state errorCount = 0
    state warningCount = 0
    state statusSummary = "Ready"
    state compileMs = ""
    state renderMs = ""
    state nodeCount = 0
    state layerCount = 0
    state byteSize = ""
    state signature = ""
    state cursorPos = "Ln 1, Col 1"
    state fileName = ""
    state trust = "user"
    state isPlain = false

    func trustColor(t) = t == "app" ? "green" : (t == "user" ? "orange" : "red")

    HStack(spacing: 10) {
        Button {
            HStack(spacing: 6) {
                if errorCount > 0 {
                    HStack(spacing: 3) {
                        Image("xmark.circle.fill").frame(width: 11, height: 11).color(.red)
                        Text("\(errorCount)").font(size: 10.5, weight: .semibold).monospaced("digits").color(.red)
                    }
                }
                if warningCount > 0 {
                    HStack(spacing: 3) {
                        Image("exclamationmark.triangle.fill").frame(width: 11, height: 11).color(.orange)
                        Text("\(warningCount)").font(size: 10.5, weight: .semibold).monospaced("digits").color(.orange)
                    }
                }
                if errorCount == 0 && warningCount == 0 {
                    HStack(spacing: 4) {
                        Image("checkmark.circle.fill").frame(width: 11, height: 11).color(.green)
                        Text(statusSummary).font(size: 10.5, weight: .medium).color(.secondary).lineLimit(1)
                    }
                }
            }.padding(h: 6, v: 2)
        }.onTap { emit("status", "diagnostics") }
            .background(errorCount > 0 ? .redSoft : (warningCount > 0 ? .orangeSoft : .clear))
            .hoverColor(.surface)
            .cornerRadius(4)
            .cursor("pointingHand")
            .tooltip("Click to inspect diagnostics and jump to error")
            .accessibility("Diagnostics status", role: "button", value: "\(errorCount) errors, \(warningCount) warnings")
            .id("st.diagnostics")

        if !isPlain && compileMs != "" {
            HStack(spacing: 8) {
                Text("compile \(compileMs)").font(size: 10.5).monospaced("digits").color(.secondary)
                Text("render \(renderMs)").font(size: 10.5).monospaced("digits").color(.secondary)
                Text("\(nodeCount) nodes · \(layerCount) layers").font(size: 10.5).monospaced("digits").color(.muted)
                if byteSize != "" {
                    Text(byteSize).font(size: 10.5).monospaced("digits").color(.muted)
                }
            }
        }

        Spacer()

        if signature != "" {
            Text(signature).font(size: 10.5).monospaced().color(.secondary).lineLimit(1).id("st.signature")
        }

        Text(cursorPos).font(size: 10.5).monospaced("digits").color(.secondary).id("st.cursor")

        if fileName != "" {
            Text(fileName).font(size: 10.5, weight: .medium).color(.secondary).lineLimit(1).id("st.file")
        }

        HStack(spacing: 4) {
            Circle().frame(width: 5, height: 5).fill(trustColor(trust))
            Text(trust).font(size: 10, weight: .semibold).color(trustColor(trust))
        }.padding(h: 5, v: 1).background(.surface).cornerRadius(4).tooltip("Document trust level: \(trust)").id("st.trust")
    }.padding(h: 10, v: 0).fillWidth().fillHeight().background(.background)
    """#

    static let bottomHeader = #"""
    state selected = "state"
    state errorCount = 0
    state warningCount = 0
    state eventCount = 0
    state testStatus = ""
    state extraToolTitle = ""
    state showMoreTools = true

    component TabPill(id, label, icon, badge, badgeColor) {
        Button {
            HStack(spacing: 4) {
                Image(icon).frame(width: 11, height: 11).color(selected == id ? .accent : .secondary)
                Text(label).font(size: 11.5, weight: selected == id ? .semibold : .medium).color(selected == id ? .text : .secondary)
                if badge != "" {
                    Text(badge).font(size: 9.5, weight: .semibold).monospaced("digits").color(badgeColor == "red" ? .red : (badgeColor == "orange" ? .orange : (badgeColor == "green" ? .green : .secondary)))
                        .padding(h: 4, v: 1)
                        .background(badgeColor == "red" ? .redSoft : (badgeColor == "orange" ? .orangeSoft : (badgeColor == "green" ? .greenSoft : .surface)))
                        .cornerRadius(4)
                }
            }.padding(h: 8, v: 4)
        }.onTap { emit("tab", id) }
            .background(selected == id ? .accentSoft : .clear)
            .hoverColor(selected == id ? .accentSoft : .surface)
            .cornerRadius(7)
            .cursor("pointingHand")
            .accessibility("\(label) tab", role: "button", value: selected == id ? "selected" : "")
            .id("bp.\(id)")
    }

    HStack(spacing: 3) {
        TabPill(id: "state", label: "State", icon: "slider.horizontal.3", badge: "", badgeColor: "")
        TabPill(id: "events", label: "Events", icon: "bolt", badge: eventCount > 0 ? "\(eventCount)" : "", badgeColor: "")
        TabPill(id: "tree", label: "Tree", icon: "list.bullet.indent", badge: "", badgeColor: "")
        TabPill(id: "journal", label: "Journal", icon: "text.alignleft", badge: "", badgeColor: "")
        TabPill(id: "profile", label: "Profile", icon: "gauge.medium", badge: "", badgeColor: "")
        TabPill(id: "bytecode", label: "Bytecode", icon: "cpu", badge: "", badgeColor: "")
        TabPill(id: "tests", label: "Tests", icon: "checkmark.diamond", badge: testStatus, badgeColor: testStatus == "FAIL" ? "red" : (testStatus == "PASS" ? "green" : ""))
        TabPill(id: "diagnostics", label: "Diagnostics", icon: "exclamationmark.triangle", badge: errorCount > 0 ? "\(errorCount)" : (warningCount > 0 ? "\(warningCount)" : ""), badgeColor: errorCount > 0 ? "red" : (warningCount > 0 ? "orange" : ""))
        if showMoreTools {
            Button {
                HStack(spacing: 4) {
                    Image("ellipsis.circle").frame(width: 11, height: 11).color(extraToolTitle != "" ? .accent : .secondary)
                    Text(extraToolTitle != "" ? extraToolTitle : "Tools").font(size: 11.5, weight: extraToolTitle != "" ? .semibold : .medium).color(extraToolTitle != "" ? .accent : .secondary)
                    Image("chevron.down").frame(width: 8, height: 8).color(.muted)
                }.padding(h: 7, v: 4)
            }.onTap { emit("more", "") }
                .background(extraToolTitle != "" ? .accentSoft : .clear)
                .hoverColor(.surface)
                .cornerRadius(7)
                .cursor("pointingHand")
                .tooltip("Properties, Preview settings, Accessibility, Live store, Sources, Timers, Snapshots, Replay, Agent console")
                .accessibility("More developer tools", role: "button")
                .id("bp.more")
        }
        Spacer()
        Button {
            ZStack {
                Image("chevron.down").frame(width: 11, height: 11).color(.secondary)
            }.frame(width: 24, height: 22)
        }.onTap { emit("collapse", "") }
            .hoverColor(.surface)
            .cornerRadius(6)
            .cursor("pointingHand")
            .tooltip("Hide bottom panel (⌘J)")
            .accessibility("Hide bottom panel", role: "button")
            .id("bp.collapse")
    }.padding(h: 8, v: 0).fillWidth().fillHeight().background(.background)
    """#

    static let diagnosticsList = #"""
    state items = []

    VStack(spacing: 0, alignment: .leading) {
        if count(items) == 0 {
            VStack(spacing: 6, alignment: .center) {
                Spacer()
                Image("checkmark.seal.fill").frame(width: 24, height: 24).color(.green)
                Text("No compiler issues").font(size: 13, weight: .semibold).color(.text)
                Text("Your Loom document compiled cleanly with zero errors or warnings.").font(size: 11.5).color(.secondary)
                Spacer()
            }.fillWidth().fillHeight()
        } else {
            ScrollView {
                VStack(spacing: 4, alignment: .leading) {
                    for item in items key item.index {
                        HStack(spacing: 8) {
                            Image(item.isError ? "xmark.circle.fill" : "exclamationmark.triangle.fill")
                                .frame(width: 13, height: 13)
                                .color(item.isError ? .red : .orange)
                            if item.location != "" {
                                Text(item.location).font(size: 10.5, weight: .semibold).monospaced("digits")
                                    .color(item.isError ? .red : .orange)
                                    .padding(h: 6, v: 2)
                                    .background(item.isError ? .redSoft : .orangeSoft)
                                    .cornerRadius(4)
                            }
                            Text(item.message).font(size: 11.5).color(.text).lineLimit(2).grow(1)
                            if item.hasQuickFix {
                                Button {
                                    Text("Quick Fix").font(size: 11, weight: .semibold).color(.accentText).padding(h: 8, v: 3)
                                }.onTap { emit("quickfix", item.index) }
                                    .background(.accent)
                                    .cornerRadius(6)
                                    .cursor("pointingHand")
                                    .id("diag.fix.\(item.index)")
                            }
                        }.padding(h: 10, v: 7)
                            .fillWidth()
                            .background(.card)
                            .hoverColor(.surface)
                            .cornerRadius(8)
                            .border(.separator, 1)
                            .cursor("pointingHand")
                            .onTap { emit("jump", item.index) }
                            .id("diag.row.\(item.index)")
                    }
                }.padding(8).fillWidth()
            }.fillWidth().fillHeight()
        }
    }.fillWidth().fillHeight().background(.editorBg)
    """#

    static let testsList = #"""
    state running = false
    state summary = ""
    state items = []
    state hasFailures = false
    state hint = "Press ⌘R or click Run Tests to verify this document and its assertions."

    VStack(spacing: 0, alignment: .leading) {
        HStack(spacing: 8) {
            Button {
                HStack(spacing: 5) {
                    if running {
                        Spinner().frame(width: 11, height: 11)
                    } else {
                        Image("play.fill").frame(width: 10, height: 10).color(.accentText)
                    }
                    Text(running ? "Running…" : "Run Tests").font(size: 11.5, weight: .semibold).color(.accentText)
                }.padding(h: 10, v: 4)
            }.onTap { emit("run", "") }
                .background(.accent)
                .cornerRadius(7)
                .disabled(running)
                .cursor("pointingHand")
                .id("tests.run")
            if hasFailures {
                Button {
                    HStack(spacing: 5) {
                        Image("sparkles").frame(width: 11, height: 11).color(.accent)
                        Text("Fix with AI").font(size: 11.5, weight: .semibold).color(.accent)
                    }.padding(h: 9, v: 4)
                }.onTap { emit("fix", "") }
                    .background(.accentSoft)
                    .hoverColor(.surfaceStrong)
                    .cornerRadius(7)
                    .disabled(running)
                    .cursor("pointingHand")
                    .id("tests.fix")
            }
            if summary != "" {
                Text(summary).font(size: 11.5, weight: .medium).color(.secondary).lineLimit(1)
            }
            Spacer()
            Text("⌘R").font(size: 10.5, weight: .medium).monospaced().color(.muted).padding(h: 5, v: 2).background(.surface).cornerRadius(4)
        }.padding(h: 10, v: 7).fillWidth().background(.background)
        Divider()
        if count(items) == 0 {
            VStack(spacing: 6, alignment: .center) {
                Spacer()
                Image("checkmark.diamond").frame(width: 24, height: 24).color(.secondary)
                Text("No test results yet").font(size: 13, weight: .semibold).color(.text)
                Text(hint).font(size: 11.5).color(.secondary)
                Spacer()
            }.fillWidth().fillHeight()
        } else {
            ScrollView {
                VStack(spacing: 6, alignment: .leading) {
                    for item in items key item.index {
                        VStack(spacing: 3, alignment: .leading) {
                            HStack(spacing: 7) {
                                Image(item.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .frame(width: 13, height: 13)
                                    .color(item.passed ? .green : .red)
                                Text(item.name).font(size: 12, weight: .medium).color(.text).grow(1)
                                if item.location != "" {
                                    Text(item.location).font(size: 10.5).monospaced("digits").color(.secondary)
                                }
                                if !item.passed {
                                    Button {
                                        HStack(spacing: 4) {
                                            Image("sparkles").frame(width: 10, height: 10).color(.accent)
                                            Text("Ask AI").font(size: 10.5, weight: .semibold).color(.accent)
                                        }.padding(h: 7, v: 2)
                                    }.onTap { emit("fixRow", item.index) }
                                        .background(.accentSoft)
                                        .cornerRadius(5)
                                        .cursor("pointingHand")
                                        .id("tests.fix.\(item.index)")
                                }
                            }.fillWidth()
                            if item.error != "" {
                                Text(item.error).font(size: 11).monospaced().color(.red).lineLimit(4).fillWidth()
                            }
                        }.padding(h: 10, v: 7).fillWidth().background(.card).cornerRadius(8).border(.separator, 1).id("tests.row.\(item.index)")
                    }
                }.padding(8).fillWidth()
            }.fillWidth().fillHeight()
        }
    }.fillWidth().fillHeight().background(.editorBg)
    """#

    static let tabsBar = #"""
    state tabs = []
    state activeIndex = -1

    HStack(spacing: 3) {
        for tab in tabs key tab.index {
            HStack(spacing: 6) {
                Image(tab.icon).frame(width: 11, height: 11).color(tab.index == activeIndex ? .accent : .secondary)
                Text(tab.title).font(size: 11.5, weight: tab.index == activeIndex ? .semibold : .regular).color(tab.index == activeIndex ? .text : .secondary).lineLimit(1)
                if tab.dirty {
                    Circle().frame(width: 5, height: 5).fill(.accent)
                }
                Button {
                    ZStack {
                        Image("xmark").frame(width: 8, height: 8).color(.muted)
                    }.frame(width: 16, height: 16)
                }.onTap { emit("close", tab.index) }
                    .hoverColor(.surfaceStrong)
                    .cornerRadius(4)
                    .cursor("pointingHand")
                    .accessibility("Close \(tab.title)", role: "button")
                    .id("tab.close.\(tab.index)")
            }.padding(h: 10, v: 4)
                .background(tab.index == activeIndex ? .surface : .clear)
                .hoverColor(tab.index == activeIndex ? .surface : .surface)
                .cornerRadius(7)
                .cursor("pointingHand")
                .onTap { emit("select", tab.index) }
                .accessibility(tab.title, role: "button", value: tab.index == activeIndex ? "selected" : "")
                .id("tab.item.\(tab.index)")
        }
        Spacer()
    }.padding(h: 10, v: 3).fillWidth().fillHeight().background(.background)
    """#

    static let paletteList = #"""
    state items = []
    state selectedIndex = 0
    state emptyTitle = "No matches"
    state emptyHint = "Try another search query."
    state query = ""
    state placeholder = ""

    on fieldKey(name, id, send, modifiers) {
        if name == "up" { emit("move", -1) }
        else if name == "down" { emit("move", 1) }
        else if name == "escape" { emit("close") }
        else if name != "tab" { emit("pass") }
    }

    VStack(spacing: 0, alignment: .leading) {
        HStack(spacing: 8) {
            Image("magnifyingglass").frame(width: 16, height: 16).color(.secondary)
            TextField(placeholder, text: $query).font(size: 14).color(.text).background("#00000000").fillWidth().grow(1)
                .onChange { emit("query", newValue) }.onTap { emit("confirm") }.accessibilityLabel(placeholder).id("palette.search")
            Text("ESC").font(size: 9.5, weight: .semibold).monospaced().color(.muted)
        }.padding(h: 14).frame(height: 44).fillWidth()
        Rect().fill(.separator).frame(height: 1).fillWidth()
        if count(items) == 0 {
            VStack(spacing: 5, alignment: .center) {
                Spacer()
                Image("magnifyingglass").frame(width: 22, height: 22).color(.muted)
                Text(emptyTitle).font(size: 13, weight: .semibold).color(.text)
                Text(emptyHint).font(size: 11.5).color(.secondary)
                Spacer()
            }.fillWidth().fillHeight().background(.background)
        } else {
            ScrollView {
                VStack(spacing: 2, alignment: .leading) {
                    for item, idx in items key item.id {
                        HStack(spacing: 9) {
                            Image(item.icon).frame(width: 14, height: 14).color(idx == selectedIndex ? .accentText : .accent)
                            VStack(spacing: 1, alignment: .leading) {
                                Text(item.title).font(size: 12.5, weight: .medium).color(idx == selectedIndex ? .accentText : .text).lineLimit(1)
                                if item.subtitle != "" {
                                    Text(item.subtitle).font(size: 10.5).color(idx == selectedIndex ? .accentText : .secondary).opacity(idx == selectedIndex ? 0.85 : 1).lineLimit(1)
                                }
                            }.grow(1)
                            if item.shortcut != "" {
                                Text(item.shortcut).font(size: 10.5, weight: .medium).monospaced()
                                    .color(idx == selectedIndex ? .accentText : .secondary)
                                    .padding(h: 6, v: 2)
                                    .background(idx == selectedIndex ? .overlay : .surface)
                                    .cornerRadius(4)
                            }
                        }.padding(h: 10, v: 6)
                            .fillWidth()
                            .background(idx == selectedIndex ? .listSelection : .clear)
                            .hoverColor(idx == selectedIndex ? .listSelection : .surface)
                            .cornerRadius(9)
                            .cursor("pointingHand")
                            .onTap { emit("pick", idx) }
                            .id("pal.\(idx)")
                    }
                }.padding(6).fillWidth()
            }.fillWidth().fillHeight().background(.background)
        }
    }.fillWidth().fillHeight().background(.clear)
    """#

    static let libraryBrowser = #"""
    import scroll

    state plate = "#F7F7F8"
    state countText = "0 items"
    state query = ""
    state filters = []
    state filter = 0
    state rows = []
    state order = []
    state selected = -1
    state detail = nil
    state insertTitle = "Insert"
    state insertEnabled = false
    state area = ["width": 0, "height": 0]
    state listHeight = -1
    state anchor = 0

    func listShown() = clamp(listHeight < 0 ? area.height / 2 : listHeight, 140, max(140, area.height - 185))

    func step(by) {
        if count(order) > 0 {
            selected = order[clamp(findIndex(order, i => i == selected) + by, 0, count(order) - 1)]
            scroll.to("row-\(selected)", "nearest", false)
            emit("select", selected)
        }
    }

    on showSelected() { scroll.to("row-\(selected)", "nearest", false) }

    on key(name, modifiers) {
        if name == "down" { step(1) }
        else if name == "up" { step(-1) }
    }

    component Pill(badge, height, plate) {
        Text(badge.text).font(size: 9.5, weight: .semibold).color(badge.color).lineLimit(1).padding(h: 4)
            .frame(height: height).background(plate == "" ? badge.plate : plate).cornerRadius(4).border(badge.edge, 0.5)
    }

    component Section(text) {
        Text(text).font(size: 10.5, weight: .semibold).color(.secondary)
    }

    component Card(text, size, weight) {
        Text(text).font(size: size, weight: weight).monospaced().color(.text).selectable().padding(h: 8, v: 6).fillWidth()
            .background(.surface).cornerRadius(6).border(.separator, 0.5)
    }

    VStack(spacing: 0, alignment: .leading) {
        HStack(spacing: 6) {
            Text("Library Browser").font(size: 12, weight: .semibold).color(.text)
            Text(countText).font(size: 10.5).monospaced("digits").color(.secondary).id("lib.count")
            Spacer()
            Button { Text("×").font(size: 14, weight: .medium).color(.secondary).padding(h: 5) }
                .onTap { emit("close") }.hoverColor(.surface).cornerRadius(5).cursor("pointingHand")
                .tooltip("Hide Library Browser").accessibility("Hide Library Browser", role: "button").id("lib.close")
        }.padding(left: 10, right: 8, top: 6, bottom: 4).frame(height: 30).fillWidth()

        VStack(spacing: 0) {
            SearchField("Search functions, views, modifiers…", text: $query).font(size: 11)
                .onChange { emit("query", newValue) }.frame(height: 22).fillWidth().id("lib.search")
        }.padding(left: 8, right: 8, top: 2).fillWidth()

        VStack(spacing: 0) {
            HStack(spacing: 0) {
                for tab, idx in filters key tab {
                    Text(tab).font(size: 11, weight: idx == filter ? .medium : .regular).color(.text).lineLimit(1).textAlign(.center)
                        .frame(height: 20).fillWidth().grow(1)
                        .background(idx == filter ? .card : .clear).cornerRadius(5).border(idx == filter ? .muted : .clear, 0.5)
                        .cursor("pointingHand").onTap { emit("filter", idx) }
                        .accessibility(tab, role: "tab", value: idx == filter ? "selected" : "").id("lib.tab.\(idx)")
                }
            }.padding(1).fillWidth().background(.surface).cornerRadius(6)
        }.padding(left: 8, right: 8, top: 6).fillWidth()

        Rect().fill(.separator).frame(height: 1).fillWidth().margin(top: 6)

        VStack(spacing: 0, alignment: .leading) {
            ScrollView {
                LazyVStack(spacing: 0) {
                    for row, idx in rows key row.id {
                        if row.header {
                            HStack(spacing: 6) {
                                Text(row.title).font(size: 10.5, weight: .semibold).color(.secondary).lineLimit(1)
                                if row.imported != nil { Pill(badge: row.imported, height: 14, plate: "") }
                                Spacer()
                                Text("\(row.count)").font(size: 10).monospaced("digits").color(.muted)
                            }.padding(h: 8).frame(height: 24).fillWidth()
                        } else {
                            VStack(spacing: 2, alignment: .leading) {
                                HStack(spacing: 6) {
                                    Text(row.kind.text).font(size: 9.5, weight: .semibold).color(.white).lineLimit(1).textAlign(.center)
                                        .frame(width: 48, height: 15).background(row.kind.plate).cornerRadius(4)
                                    Text(row.name).font(size: 11.5, weight: .medium).monospaced().color(idx == selected ? .accentText : .text).lineLimit(1).grow(1)
                                    if row.trust != nil { Pill(badge: row.trust, height: 15, plate: idx == selected ? "#FFFFFF3D" : "") }
                                }
                                Text(row.summary).font(size: 10).color(idx == selected ? .accentText : .secondary).opacity(idx == selected ? 0.82 : 1)
                                    .lineLimit(1).padding(left: 54)
                            }.padding(left: 8, right: 8, top: 4, bottom: 0).frame(height: 36).fillWidth()
                                .background(idx == selected ? .listSelection : .clear).cursor("pointingHand")
                                .onTap { emit("select", idx) }.onDoubleTap { emit("insert") }.id("row-\(idx)")
                        }
                    }
                }.fillWidth()
            }.fillWidth().frame(height: listShown()).id("lib.list")

            VStack(spacing: 0) {
                Rect().fill(.separator).frame(height: 1).fillWidth()
            }.padding(v: 2).fillWidth().cursor("resizeUpDown")
                .onDrag { if began { anchor = listShown() }; listHeight = max(0, anchor + dy) }.id("lib.divider")

            if detail == nil {
                VStack(spacing: 0, alignment: .center) {
                    Spacer()
                    Text("Select an item to inspect its documentation.").font(size: 11.5).color(.muted).textAlign(.center).padding(h: 12)
                    Spacer()
                }.fillWidth().grow(1)
            } else {
                ScrollView {
                    VStack(spacing: 7, alignment: .leading) {
                        Text(detail.title).font(size: 12.5, weight: .semibold).monospaced().color(.text).lineLimit(1).lineBreak(.middle).selectable()
                        HStack(spacing: 6) {
                            Pill(badge: detail.kind, height: 16, plate: "")
                            if detail.trust != nil { Pill(badge: detail.trust, height: 16, plate: "") }
                            Text(detail.category).font(size: 10.5).color(.muted).lineLimit(1)
                        }
                        Card(text: detail.signature, size: 11, weight: "medium")
                        if detail.body != "" { Text(detail.body).font(size: 11.5).color(.text).selectable().fillWidth() }
                        if detail.parameters != nil { Section(text: "Parameters"); Text(spans: detail.parameters).selectable().fillWidth() }
                        if detail.returns != nil { Section(text: "Returns"); Text(spans: detail.returns).selectable().fillWidth() }
                        if detail.example != "" { Section(text: "Example"); Card(text: detail.example, size: 11, weight: "regular") }
                        if detail.snippet != "" { Section(text: "Definition"); Card(text: detail.snippet, size: 10.5, weight: "regular") }
                    }.padding(h: 12, v: 10).fillWidth()
                }.fillWidth().grow(1).id("detail.\(selected)")
            }
        }.fillWidth().grow(1).geometry($area)

        Rect().fill(.separator).frame(height: 1).fillWidth()

        HStack(spacing: 0) {
            Spacer()
            Button { Text(insertTitle).font(size: 11, weight: .medium).color(insertEnabled ? .text : .muted).padding(h: 10).frame(height: 22) }
                .onTap { emit("insert") }.background(.card).cornerRadius(5).border(.separator, 0.5)
                .disabled(!insertEnabled).cursor("pointingHand").accessibility(insertTitle, role: "button").id("lib.insert")
        }.padding(left: 10, right: 10, top: 6, bottom: 6).frame(height: 34).fillWidth()
    }.fillWidth().fillHeight().background(plate)
    """#

    static let previewStage = #"""
    state dots = ""
    state look = ["plate": "#F4F4F4", "dotInk": "#00000000", "chrome": "#FFFFFF", "rule": "#EAEAEA", "titleInk": "#707579", "edge": "#00000000", "shade": 0, "blur": 10, "title": "Preview", "framed": false, "lights": false, "pointer": "arrow"]
    state frame = ["x": 0, "y": 0, "width": 0, "height": 0, "header": 0, "bodyWidth": 0, "bodyHeight": 0, "radius": 0, "bodyRadius": 0, "headerRadius": 10, "inset": 12]
    state picking = false
    state note = nil
    state measure = nil

    component Tag(box, size, weight, plate, corner) {
        Text(box.text).font(size: size, weight: weight).monospaced().color("#FFFFFF").lineLimit(1).textAlign(.center)
            .frame(width: box.width, height: box.height).background(plate).cornerRadius(corner).aboveNatives()
    }

    ZStack(alignment: .topLeading) {
        Rect().fill(look.plate).fillWidth().fillHeight()
        if dots != "" { Path(dots).contentMode("original").fill(look.dotInk).fillWidth().fillHeight() }
        VStack(spacing: 0, alignment: .leading) {
            if frame.header > 0 {
                ZStack(alignment: .leading) {
                    Rect().fill(look.chrome).cornerRadius(topLeading: frame.headerRadius, topTrailing: frame.headerRadius)
                    if look.lights {
                        HStack(spacing: 5) {
                            for ink in ["#FF5F57", "#FEBC2E", "#28C840"] key ink { Circle().fill(ink).frame(width: 9, height: 9) }
                        }.margin(left: 11).id("stage.lights")
                    }
                    Text(look.title).font(size: 11, weight: .semibold).color(look.titleInk).lineLimit(1).lineBreak(.middle).textAlign(.center)
                        .padding(h: frame.inset).frame(width: frame.width).id("stage.title")
                    Rect().fill(look.rule).frame(height: 1).fillWidth().margin(top: frame.header - 1)
                }.frame(width: frame.width, height: frame.header)
            }
            VStack(spacing: 0) {
                Media("preview").frame(width: frame.bodyWidth, height: frame.bodyHeight).id("stage.preview")
            }.cornerRadius(frame.bodyRadius).clip()
        }.frame(width: frame.width, height: frame.height).background(look.framed ? look.plate : "#00000000").cornerRadius(frame.radius)
            .shadow(color: "#000000", radius: look.blur, y: -4, opacity: look.shade).margin(left: frame.x, top: frame.y).id("stage.frame")
        if look.framed {
            Rect().fill(.clear).frame(width: frame.width, height: frame.height).cornerRadius(frame.radius).border(look.edge, 1)
                .aboveNatives().hitThrough().margin(left: frame.x, top: frame.y).id("stage.edge")
        }
        if picking {
            Rect().fill(.clear).frame(width: frame.bodyWidth, height: frame.bodyHeight).aboveNatives().cursor(look.pointer)
                .onTap { emit("pick", x, y) }
                .onHover { if hovering { emit("hover", x, y) } else { emit("leave") } }
                .margin(left: frame.x, top: frame.y + frame.header).id("stage.pick")
        }
        if note != nil { Tag(box: note, size: 10.5, weight: .semibold, plate: "#1C212BEB", corner: 5).margin(left: note.x, top: note.y).id("stage.note") }
        if measure != nil { Tag(box: measure, size: 10, weight: .medium, plate: "#1A1F29E0", corner: 6).margin(left: measure.x, top: measure.y).id("stage.measure") }
    }
    """#

    static let elementTree = #"""
    import scroll
    state rows = []
    state selected = -1
    state view = ["width": 0, "height": 0]
    state y = 0
    state block = 0
    state tall = 0

    on showSelected() { if selected >= 0 { scroll.to("row-\(selected)", "nearest", false) } }
    on key(name, modifiers) {
        if name == "pageUp" { scroll.by("editor.tree", 22 - view.height) }
        else if name == "pageDown" { scroll.by("editor.tree", view.height - 22) }
        else if name == "home" { scroll.toOffset("editor.tree", 0) }
        else if name == "end" { scroll.toOffset("editor.tree", count(rows) * 22) }
        else if name == "space" { emit("type", " ") }
        else if name == "up" || name == "down" || name == "left" || name == "right" { emit("key", name) }
        else { emit("pass") }
    }

    component Cell(text, width, tint) {
        Text(text).font(size: 11).monospaced().color(tint).lineLimit(1).frame(width: width, alignment: .leading)
    }

    VStack(spacing: 0, alignment: .leading) {
        HStack(spacing: 6) {
            Text("Element").font(size: 11, weight: .semibold).color(.secondary).lineLimit(1).grow(1)
            Cell(text: "Frame", width: 160, tint: .secondary)
            Cell(text: "Layers", width: 58, tint: .secondary)
            Cell(text: "Flags", width: 110, tint: .secondary)
        }.padding(h: 6).frame(height: 22).fillWidth()
        Rect().fill(.separator).frame(height: 1).fillWidth()
        ScrollView(offset: $y) {
            LazyVStack(spacing: 0) {
                for row, idx in rows key row.id {
                    HStack(spacing: 6) {
                        HStack(spacing: 0) {
                            Text(row.arrow).font(size: 10).color(idx == selected ? .accentText : .secondary).textAlign(.center)
                                .frame(width: 14, height: 22).onTap { emit("toggle", idx, modifiers) }.id("arrow-\(idx)")
                            Text(row.name).font(size: 11, weight: .medium).monospaced().color(idx == selected ? .accentText : row.dim ? .secondary : .text).lineLimit(1).grow(1)
                        }.padding(left: row.depth * 14).grow(1)
                        Cell(text: row.frame, width: 160, tint: idx == selected ? .accentText : row.dim ? .secondary : .text)
                        Cell(text: row.layers, width: 58, tint: idx == selected ? .accentText : row.dim ? .secondary : .text)
                        Cell(text: row.flags, width: 110, tint: idx == selected ? .accentText : .secondary)
                    }.padding(h: 6).frame(height: 22).fillWidth().background(idx == selected ? .listSelection : .clear)
                        .onTap { emit("select", idx) }.id("row-\(idx)")
                }
            }.fillWidth()
        }.fillWidth().grow(1).geometry($view).onChange {
            if floor(y / 440) != block || view.height != tall { emit("seen", floor(y / 440), view.height) }
        }.onTap { emit("select", -1) }.accessibility("Element tree").id("editor.tree")
    }.fillWidth().fillHeight().background(.editorBg)
    """#

    static let minimap = #"""
    state image = ""
    state contentHeight = 0
    state marks = []
    state thumb = nil
    ZStack(alignment: .topLeading) {
        Rect().fill(.separator).frame(width: 1).fillHeight()
        if image != "" { Image(image).contentMode("stretch").fillWidth().frame(height: contentHeight).id("minimap.lines") }
        for mark, i in marks key i {
            Rect().fill(mark.ink).frame(width: mark.width, height: 2).margin(left: 2, top: mark.y)
        }
        if thumb != nil {
            Rect().fill(.accentSoft).cornerRadius(3).border(thumb.edge, 1)
                .frame(width: thumb.width, height: thumb.height).margin(left: 2, top: thumb.y).id("minimap.thumb")
        }
        Rect().fill("#00000000").fillWidth().fillHeight().takesFocus(false).id("editor.minimap")
            .onPress { if pressed { emit("scroll", y) } }
            .onDrag { if !ended { emit("scroll", y + dy) } }.dragThreshold(0)
    }.fillWidth().fillHeight().background(.editorBg).clip().layoutDirection(.leftToRight)
    """#

    static let toolPane = #"""
    state help = ""
    state parts = []
    state controls = []
    state first = ""
    state second = ""

    component Chip(label) {
        Text(label).font(size: 11, weight: .medium).color(.text).lineLimit(1).frame(maxWidth: 240).padding(h: 8, v: 3)
            .background(.surface).cornerRadius(5).border(.separator, 0.5)
    }

    VStack(spacing: 0, alignment: .leading) {
        VStack(spacing: 6, alignment: .leading) {
            Text(help).font(size: 11.5).color(.secondary).id("tool.help")
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    for control in controls key control.id {
                        if control.kind == "field" {
                            if control.slot == 0 {
                                TextField(control.label, text: $first).font(size: 11).monospaced().color(.text).background("#00000000")
                                    .padding(h: 4).frame(width: 180, height: 22).border(.separator, 0.5).cornerRadius(4)
                                    .onChange { emit("input", control.id, newValue) }.accessibilityLabel(control.label).id("tool.\(control.id)")
                            } else {
                                TextField(control.label, text: $second).font(size: 11).monospaced().color(.text).background("#00000000")
                                    .padding(h: 4).frame(width: 180, height: 22).border(.separator, 0.5).cornerRadius(4)
                                    .onChange { emit("input", control.id, newValue) }.accessibilityLabel(control.label).id("tool.\(control.id)")
                            }
                        } else {
                            Button { Chip(label: control.label) }.onTap { if control.kind == "menu" { emit("menu", control.id) } else { emit("press", control.id) } }
                                .tooltip(control.tip).accessibility(control.tip, role: control.role, value: control.choice, selected: control.on).id("tool.\(control.id)")
                        }
                    }
                    if parts.count > 0 {
                        Button { Chip(label: "Copy") }.onTap { emit("copy") }
                            .tooltip("Copy the whole report").accessibility("Copy the whole report", role: "button").id("tool.copy")
                    }
                }
            }.fillWidth()
        }.padding(h: 10, v: 8).fillWidth().background(.background)
        Rect().fill(.separator).frame(height: 1).fillWidth()
        ScrollView {
            LazyVStack(spacing: 0, alignment: .leading) {
                for part, index in parts key index {
                    Text(part).font(size: 11.5).monospaced().color(.text).selectable().fillWidth()
                }
            }.padding(h: 10, v: 8).fillWidth().layoutDirection(.leftToRight)
        }.fillWidth().grow(1).background(.editorBg).id("tool.report")
    }.fillWidth().fillHeight().background(.editorBg)
    """#
}
