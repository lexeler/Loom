
use super::rng::Rng;

pub struct Grammar {
    pub rng: Rng,
    in_loop: usize,
}

const SLOTS: [&str; 6] = ["a", "b", "s", "l", "r", "on"];
const LOCALS: [&str; 2] = ["item", "i"];

impl Grammar {
    pub fn new(rng: Rng) -> Grammar {
        Grammar { rng, in_loop: 0 }
    }

    pub fn program(&mut self) -> String {
        let mut out = String::new();
        if self.rng.chance(30) {
            out += "import format\n";
        }
        if self.rng.chance(40) {
            out += "title \"Fuzz\"\n";
        }
        out += &format!("state a = {}\n", self.number());
        let b = if self.rng.chance(50) { "true".to_string() } else { self.number() };
        out += &format!("state b = {b}\n");
        out += &format!("state s = {}\n", self.string_literal());
        let rows = self.rng.below(5);
        let mut list = Vec::new();
        for _ in 0..rows {
            let id = self.rng.below(9);
            let title = self.string_literal();
            list.push(format!("[\"id\": {id}, \"title\": {title}]"));
        }
        out += &format!("state l = [{}]\n", list.join(", "));
        let x = self.number();
        let title = self.string_literal();
        out += &format!("state r = [\"x\": {x}, \"title\": {title}]\n");
        out += "state on = false\n";
        if self.rng.chance(50) {
            let inner = self.modifiers(1);
            let outer = self.modifiers(2);
            out += &format!("component Cell(t, v = 0) {{ HStack {{ Text(t); Spacer(); Text(\"\\(v)\"){inner} }}{outer} }}\n");
        }
        for _ in 0..self.rng.below(3) {
            let name = self.rng.pick(&["tap", "done", "picked"]);
            let body = self.actions(2);
            out += &format!("on {name}(p) {{ {body} }}\n");
        }
        out += &self.view(4);
        out
    }

    fn number(&mut self) -> String {
        let random = self.rng.below(500).to_string();
        let items = ["0", "1", "-1", "2.5", "1000000", "0.0001", "999999999999", "-999999999999", &random, "12", "0.5"];
        self.rng.pick(&items).to_string()
    }

    fn string_literal(&mut self) -> String {
        let long = format!("\"{}\"", "w".repeat(self.rng.below(80)));
        let items = [
            "\"\"",
            "\"x\"",
            "\"Hello\"",
            "\"#ff0000\"",
            "\"**b** [l](x)\"",
            "\"%@ {0}\"",
            "\"\u{1F600}\"",
            "\"\\(a)\"",
            "\"a\\nb\"",
            &long,
        ];
        self.rng.pick(&items).to_string()
    }

    fn atom(&mut self) -> String {
        let mut options: Vec<String> = SLOTS.iter().map(|s| s.to_string()).collect();
        options.push(self.number());
        options.push(self.string_literal());
        for fixed in ["true", "false", "nil", "[1, 2, 3]", "[\"k\": 1]"] {
            options.push(fixed.to_string());
        }
        options.push(format!("range({})", self.rng.below(40)));
        for fixed in ["l[0].title", "r.x", "s.count"] {
            options.push(fixed.to_string());
        }
        if self.in_loop > 0 {
            for local in LOCALS {
                options.push(local.to_string());
            }
            options.push("item.title".to_string());
            options.push("item.id".to_string());
        }
        let at = self.rng.below(options.len());
        options.swap_remove(at)
    }

    fn expr(&mut self, depth: usize) -> String {
        if depth == 0 || !self.rng.chance(70) {
            return self.atom();
        }
        match self.rng.below(9) {
            0 | 1 => {
                let left = self.expr(depth - 1);
                let op = self.rng.pick(&["+", "-", "*", "/", "%", "==", "!=", "<", ">=", "&&", "||", "??"]);
                let right = self.expr(depth - 1);
                format!("({left} {op} {right})")
            }
            2 => {
                let op = self.rng.pick(&["!", "-"]);
                format!("{op}{}", self.expr(depth - 1))
            }
            3 => {
                let a = self.expr(depth - 1);
                let b = self.expr(depth - 1);
                let c = self.expr(depth - 1);
                format!("({a} ? {b} : {c})")
            }
            4 => {
                let name = self.rng.pick(&[
                    "count", "str", "upper", "lower", "abs", "round", "floor", "ceil", "first", "last", "sum", "sort",
                    "reverse", "keys", "trim", "isEmpty", "hex", "compact", "utf16", "range",
                ]);
                format!("{name}({})", self.expr(depth - 1))
            }
            5 => {
                let name = self.rng.pick(&["min", "max", "fixed", "contains", "join", "plural", "l10n", "slice"]);
                let a = self.expr(depth - 1);
                let b = self.expr(depth - 1);
                format!("{name}({a}, {b})")
            }
            6 => {
                let a = self.expr(depth - 1);
                let b = self.expr(depth - 1);
                format!("[{a}, {b}]")
            }
            7 => {
                let a = self.expr(depth - 1);
                let b = self.expr(depth - 1);
                format!("{a}[{b}]")
            }
            _ => {
                let a = self.expr(depth - 1);
                let b = self.expr(depth - 1);
                format!("\"\\({a}) and \\({b})\"")
            }
        }
    }

    fn action(&mut self, depth: usize) -> String {
        let cases = if depth > 0 { 11 } else { 8 };
        match self.rng.below(cases) {
            0 => format!("a = {}", self.expr(2)),
            1 => format!("a += {}", self.expr(1)),
            2 => "on.toggle()".to_string(),
            3 => {
                let id = self.expr(1);
                let title = self.expr(1);
                format!("l.append([\"id\": {id}, \"title\": {title}])")
            }
            4 => format!("l.remove(at: {})", self.expr(1)),
            5 => {
                let index = self.expr(1);
                let value = self.expr(1);
                format!("l[{index}].title = {value}")
            }
            6 => format!("s = {}", self.expr(2)),
            7 => format!("emit(\"e\", {})", self.expr(1)),
            8 => format!("withAnimation {{ {} }}", self.actions(depth - 1)),
            9 => {
                let condition = self.expr(1);
                let then = self.actions(depth - 1);
                let otherwise = self.actions(depth - 1);
                format!("if {condition} {{ {then} }} else {{ {otherwise} }}")
            }
            _ => {
                let x = self.expr(1);
                let title = self.expr(1);
                format!("r = [\"x\": {x}, \"title\": {title}]")
            }
        }
    }

    fn actions(&mut self, depth: usize) -> String {
        let count = 1 + self.rng.below(3);
        let mut parts = Vec::new();
        for _ in 0..count {
            parts.push(self.action(depth));
        }
        parts.join("; ")
    }

    fn modifier(&mut self) -> String {
        let e = self.expr(1);
        match self.rng.below(34) {
            0 => format!(".padding({e})"),
            1 => format!(".padding(h: {e}, v: {})", self.expr(1)),
            2 => format!(".frame(width: {e}, height: {})", self.expr(1)),
            3 => format!(".frame(maxWidth: \"infinity\", minHeight: {e})"),
            4 => format!(".opacity({e})"),
            5 => format!(".background({})", self.rng.pick(&[".accent", ".card", "\"#ff0000\"", "\"#zz\"", ".nope"])),
            6 => format!(".color({})", self.rng.pick(&[".secondary", ".red", "\"#00ff0080\""])),
            7 => format!(".cornerRadius({e})"),
            8 => format!(".offset(x: {e}, y: {})", self.expr(1)),
            9 => format!(".scale({e})"),
            10 => format!(".rotation({e})"),
            11 => {
                let items = [e.clone(), ".spring".to_string(), ".bouncy".to_string(), format!("spring: {e}, bounce: 0.3")];
                let at = self.rng.below(items.len());
                format!(".animation({})", items[at])
            }
            12 => {
                let duration = self.expr(1);
                let items = ["true".to_string(), "3".to_string(), e.clone()];
                let at = self.rng.below(items.len());
                format!(".keyframes(opacity: [0, 1], scale: [1, {e}], duration: {duration}, repeat: {}, autoreverse: true)", items[at])
            }
            13 => format!(".blur({e})"),
            14 => format!(".shadow({e})"),
            15 => {
                let axis = self.rng.pick(&["\"x\"", "\"y\"", "\"q\""]);
                format!(".rotation3D({e}, axis: {axis}, perspective: {})", self.expr(1))
            }
            16 => format!(".mask({})", self.rng.pick(&["\"circle\"", "\"capsule\"", "image: \"checkmark\"", "\"\""])),
            17 => format!(".hidden({e})"),
            18 => format!(".disabled({e})"),
            19 => format!(".lineLimit({e})"),
            20 => format!(".font(size: {e}, weight: .medium)"),
            21 => ".markdown()".to_string(),
            22 => ".selectable()".to_string(),
            23 => format!(".transition({})", self.rng.pick(&[".fade", ".pop", ".slide"])),
            24 => format!(".grow({e})"),
            25 => format!(".aspect({e})"),
            26 => format!(".gradient(colors: [\"accent\", \"purple\"], angle: {e}, stops: [0, {}])", self.expr(1)),
            27 => format!(".border(.separator, {e})"),
            28 => format!(".onTap {{ {} }}", self.actions(1)),
            29 => ".onDrag { a = dx }".to_string(),
            30 => ".matchedGeometry(\"m\")".to_string(),
            31 => ".justify(.spaceBetween)".to_string(),
            32 => {
                let label = self.string_literal();
                format!(".accessibility({label}, role: \"button\")")
            }
            _ => ".id(\"v\")".to_string(),
        }
    }

    fn modifiers(&mut self, max: usize) -> String {
        let count = self.rng.below(max + 1);
        let mut out = String::new();
        for _ in 0..count {
            out += &self.modifier();
        }
        out
    }

    fn children(&mut self, depth: usize) -> String {
        let count = 1 + self.rng.below(4);
        let mut parts = Vec::new();
        for _ in 0..count {
            parts.push(self.view(depth - 1));
        }
        parts.join("\n")
    }

    fn view(&mut self, depth: usize) -> String {
        if depth == 0 {
            let leaf = self.leaf();
            return leaf + &self.modifiers(2);
        }
        match self.rng.below(12) {
            0 | 1 => {
                let name = self.rng.pick(&["VStack", "HStack", "ZStack"]);
                let spacing = self.expr(1);
                let children = self.children(depth);
                format!("{name}(spacing: {spacing}) {{\n{children}\n}}") + &self.modifiers(3)
            }
            2 => {
                let name = if self.rng.chance(50) { "List" } else { "VStack" };
                let inner = self.loop_view(depth);
                format!("ScrollView {{\n{name} {{\n{inner}\n}}\n}}") + &self.modifiers(1)
            }
            3 => {
                let columns = self.expr(1);
                let children = self.children(depth);
                format!("Grid(columns: {columns}) {{\n{children}\n}}")
            }
            4 => {
                let spacing = self.expr(1);
                let children = self.children(depth);
                format!("Wrap(spacing: {spacing}) {{\n{children}\n}}")
            }
            5 => format!("Group {{\n{}\n}}", self.children(depth)),
            6 => {
                let condition = self.expr(2);
                let then = self.view(depth - 1);
                let otherwise = self.view(depth - 1);
                format!("if {condition} {{\n{then}\n}} else {{\n{otherwise}\n}}")
            }
            7 => self.loop_view(depth),
            8 => {
                let label = self.string_literal();
                let body = self.actions(2);
                format!("Button({label}) {{ {body} }}") + &self.modifiers(2)
            }
            _ => {
                let leaf = self.leaf();
                leaf + &self.modifiers(3)
            }
        }
    }

    fn loop_view(&mut self, depth: usize) -> String {
        self.in_loop += 1;
        let range = format!("range({})", self.expr(1));
        let below = format!("range({})", self.rng.below(60));
        let items = ["l".to_string(), range, below, "[1, 2, 3]".to_string(), "s".to_string(), "r".to_string()];
        let at = self.rng.below(items.len());
        let source = items[at].clone();
        let key = if self.rng.chance(50) { " key item" } else { "" };
        let body = self.view(depth - 1);
        self.in_loop -= 1;
        format!("for item, i in {source}{key} {{\n{body}\n}}")
    }

    fn leaf(&mut self) -> String {
        match self.rng.below(16) {
            0..=2 => {
                if self.rng.chance(50) {
                    format!("Text({})", self.string_literal())
                } else {
                    format!("Text(\"\\({})\")", self.expr(2))
                }
            }
            3 => format!("Image({})", self.rng.pick(&["\"checkmark\"", "\"chevron.right\"", "\"../x\"", "\"\"", "\"nope\""])),
            4 => "Spacer()".to_string(),
            5 => "Divider()".to_string(),
            6 => "Rect()".to_string(),
            7 => "Circle()".to_string(),
            8 => format!("Path({})", self.rng.pick(&["\"M0 0 L10 0 L5 8 Z\"", "\"M0 0 C 1e9 1e9 3 3 4 4\"", "\"Q\"", "\"\""])),
            9 => "Toggle(isOn: $on)".to_string(),
            10 => {
                let min = self.expr(1);
                let max = self.expr(1);
                format!("Slider(value: $a, min: {min}, max: {max})")
            }
            11 => {
                let value = self.expr(1);
                let a = self.expr(1);
                let b = self.expr(1);
                format!("StepSlider(value: {value}, steps: [\"a\", \"b\"], markers: [{a}, {b}])")
            }
            12 => format!("Progress({})", self.expr(1)),
            13 => "Spinner()".to_string(),
            14 => format!("TextField({}, text: $s)", self.string_literal()),
            _ => {
                if self.rng.chance(50) {
                    let t = self.expr(1);
                    let v = self.expr(1);
                    format!("Cell(t: {t}, v: {v})")
                } else {
                    "Media(\"lottie:x\")".to_string()
                }
            }
        }
    }
}
