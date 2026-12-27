use crate::steps::Rng;
use std::fs;
use std::path::Path;

const API: &str = r#"{"name":"api","summary":"API","functions":[
    {"name":"api.note","parameters":["source","value"],"optional":0,
     "kind":"action","access":"public","summary":"Report a change"}
]}"#;

pub fn write(dir: &Path, seed: u64, steps: usize) -> std::io::Result<()> {
    let mut rng = Rng::new(seed);
    let direction = if rng.bool() { "rtl" } else { "ltr" };
    let width = 270 + rng.usize(240);
    let height = 440 + rng.usize(280);
    let spacing = rng.usize(8);
    let columns = 2 + rng.usize(3);
    let (scroll, layout) = match rng.usize(6) {
        0 => (
            "ScrollView(.horizontal)",
            format!("HStack(spacing: {spacing})"),
        ),
        1 => (
            "ScrollView(.horizontal)",
            format!("List(.horizontal, spacing: {spacing})"),
        ),
        2 => (
            "ScrollView",
            format!("LazyGrid(columns: {columns}, spacing: {spacing})"),
        ),
        3 => ("ScrollView", format!("List(spacing: {spacing})")),
        4 => (
            "ScrollView(anchor: .bottom)",
            format!("VStack(spacing: {spacing})"),
        ),
        _ => ("ScrollView", format!("VStack(spacing: {spacing})")),
    };
    let viewport_width = 140 + rng.usize(120);
    let viewport_height = 60 + rng.usize(130);
    let row_width = 28 + rng.usize(64);
    let row_height = 18 + rng.usize(42);
    let rows: Vec<_> = (0..5 + rng.usize(28)).collect();
    let page = format!(
        r#"import api
state rows = {rows:?}
state count = 0
state expanded = true
state tab = 0
state text = ""
state receipts = 0
on received() {{ receipts += 1 }}
VStack(spacing: {spacing}) {{
    HStack {{
        Button("Next") {{
            count += 1; api.note("next", count)
            after(0.05) {{ api.note("timer", count) }}
        }}.id("next").disabled(!expanded)
        Toggle(isOn: $expanded).id("toggle")
    }}
    Segments(titles: ["A", "B", "C"], binding: $tab).onTap {{ api.note("tab", tab) }}.id("tabs")
    TextField("Type", text: $text).id("edit")
    {scroll} {{
        {layout} {{
            for i in rows key i {{
                HStack {{
                    Text("\(i)")
                    if expanded {{ Text("\(text) \(count)") }}
                }}.frame(width: {row_width} + tab, height: {row_height} + count)
            }}
        }}
    }}.frame(width: {viewport_width}, height: {viewport_height})
}}
"#
    );
    let mut actions = Vec::new();
    for step in 0..steps {
        let event = match step {
            0 => 0,
            1 => 7,
            _ => rng.usize(10),
        };
        let action = match event {
            0 => r#"{"tap":"next"}"#.into(),
            1 => r#"{"tap":"toggle"}"#.into(),
            2 => format!(r#"{{"select":["tabs",{}]}}"#, rng.usize(3)),
            3 => {
                let text = ["", "a", "אב", "👩‍💻", "é", "long word"][rng.usize(6)];
                format!(r#"{{"type":["edit","{text}"]}}"#)
            }
            4 => format!(r#"{{"advance":{}}}"#, rng.usize(100)),
            5 | 6 => {
                let mut changed = rows.clone();
                match rng.usize(5) {
                    0 => changed.clear(),
                    1 => changed.reverse(),
                    2 => changed.insert(rng.usize(rows.len()), rows.len()),
                    3 => {
                        changed.remove(rng.usize(rows.len()));
                    }
                    _ => changed.rotate_left(rng.usize(rows.len())),
                }
                format!(r#"{{"set":{{"rows":{changed:?}}}}}"#)
            }
            _ => {
                let dy = [0., 0.5, 1., 100_000., rng.usize(250) as f64][rng.usize(5)];
                let delta = if rng.bool() { dy } else { -dy };
                format!(r#"{{"scroll":{delta}}}"#)
            }
        };
        actions.push(action);
    }
    let scenario = format!(
        r#"{{"width":{width},"height":{height},"direction":"{direction}",
"libraries":{{"api.note":{{"reply":{{"handler":"received"}}}}}},
"actions":[{}]}}"#,
        actions.join(",\n")
    );
    fs::create_dir(dir)?;
    fs::write(dir.join("page.loom"), page)?;
    fs::write(dir.join("page.mock.json"), scenario)?;
    fs::write(dir.join("page.libraries.json"), API)
}
