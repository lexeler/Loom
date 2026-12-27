
pub const PLUGIN: &str = r###"import time
type Entry { name: string, created: string }
enum Row { empty, entry(Entry) }
func apply(value, transform: fn) = transform(value)
func identity<T>(value: T) -> T = value
state input = "{\"name\":\"hello\",\"created\":\"2026-11-24T12:00:00Z\"}"
state row: Row = .empty
on reload() {
    let inputRow = jsonDecode(input, Entry)
    if inputRow != nil { row = Row.entry(inputRow ?? ["name": "", "created": ""]) }
}
on run() { try { await race(time.sleep(0), time.sleep(1)) } catch {} }
VStack {
    let label = value => identity(value)
    Text(match(row, Row.entry, entry => apply(entry.name, label), "Empty"))
    Text(dateFormat(dateParse(jsonDecode(input, Entry)?.created), "UTC"))
}"###;

pub const SAMPLES: [&str; 3] = [
    r###"title "Settings"
state notifications = true
state items = [["id": 1, "title": "One"]]
state query = ""
component Row(title, value = "") {
    HStack { Text(title); Spacer(); Text(value).color(.secondary) }.padding(h: 12, v: 8)
}
VStack(spacing: 12, alignment: .leading) {
    Text("Hello \(count(items))").font(.title)
    Toggle(isOn: $notifications)
    TextField("Search", text: $query).limit(20)
    Button("Add") { withAnimation { items.append(["id": count(items) + 1, "title": "Two"]) } }
    if notifications { Text("On").transition(.fade) } else { Text("Off") }
    for item, i in items key item.id { Row(title: item.title, value: "#\(i)").onTap { items.remove(at: i) } }
}.padding(16).background(.surface)"###,
    r###"state count = 300
state selected = -1
ScrollView {
    List {
        for i in range(count) {
            HStack(spacing: 10) {
                ZStack { Circle().frame(width: 36, height: 36).fill(.accent); Text("U").color(.white) }
                VStack(spacing: 2, alignment: .leading) { Text("Row \(i)").font(.headline); Text(i % 2 == 0 ? "online" : "offline").color(.secondary) }
                Spacer()
                if selected == i { Image("checkmark") }
            }.padding(8).onTap { selected = i }
        }
    }
}"###,
    r###"state on = false
state level = 0.5
state step = 1
state angle = 0
VStack(spacing: 8) {
    Rect().frame(width: 120, height: 80).gradient(colors: ["accent", "purple"], angle: 90).cornerRadius(12).shadow(color: .black, radius: 8, x: 0, y: 2, opacity: 0.3)
    Circle().frame(width: 40, height: 40).fill(.red).blur(3).rotation3D(angle, axis: "y", perspective: 500).mask("circle")
    Path("M0 0 L10 0 L5 8 Z").frame(width: 20, height: 16).fill(.accent)
    Text("**Bold** and [link](https://example.com)").markdown().selectable().onLink { emit("link", url) }
    Slider(value: $level, min: 0, max: 1)
    StepSlider(value: step, steps: ["Off", "On", "Max"], markers: [11, 15]).onChange { step = newValue }
    Progress(level)
    Spinner().frame(width: 20, height: 20)
    Text("pulse").keyframes(opacity: [0, 1, 0], times: [0, 0.5, 1], duration: 1, repeat: true).matchedGeometry("p")
    Grid(columns: 3) { for i in range(7) { Text("\(i)").frame(height: 20).background(.card) } }
    Wrap(spacing: 4) { for w in ["a", "bb", "ccc", "dddd"] { Text(w).padding(4).border(.separator, 1) } }
    Button("Spin") { withAnimation { angle += 45; on.toggle() } }.disabled(!on && level > 0.9)
}.padding(12).onDrag { angle = dx }"###,
];
