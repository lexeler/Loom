#![forbid(unsafe_code)]
use loom_compiler::{Options, libraries::Libraries};
use loom_runtime::{
    access::{AccessHost, Role},
    controls::{Point, actions::Tap},
    layout::{
        box_model::Size,
        engine::TextAnswer,
        page::{TextHost, TextItem},
    },
    model::{SlotId, Trust},
    page::{AccessAction, Page, Surface},
    session::{Event, Input},
};

struct Lines;
impl TextHost for Lines {
    fn text(&mut self, item: TextItem<'_>, _: f64) -> TextAnswer {
        let width = item.text.len() as f64 * 8.;
        TextAnswer {
            size: Size { width, height: 16. },
            reusable: true,
        }
    }
    fn image(&mut self, _: &str) -> Size {
        Size::default()
    }
}
impl AccessHost for Lines {}

#[test]
fn a_tap_that_is_refused_leaves_the_page_alive() {
    let source = r#"
state rows = 1
VStack {
    Button("More") { rows = 1000000 }
    for row in range(rows) key row { Text("\(row)") }
}
"#;
    let options = Options {
        trust: loom_compiler::Trust::App,
        prelude: None,
        libraries: &Libraries::standard(),
        resolver: None,
        source_id: None,
        lints: false,
        pixels: false,
    };
    let bytes = loom_compiler::compile(source, &options)
        .unwrap()
        .document
        .encoded()
        .unwrap();
    let surface = Surface {
        viewport: Size {
            width: 100.,
            height: 100.,
        },
        accessibility: true,
        ..Surface::default()
    };
    let mut page = Page::open_bytes(&bytes, Trust::App, &[], &[], surface, &mut Lines).unwrap();
    let snapshot = page.snapshot().unwrap();
    let revision = snapshot.revision;
    let button = snapshot
        .access
        .iter()
        .position(|node| node.role == Role::Button)
        .unwrap() as u32;
    let tap = Tap {
        local: Point { x: 1., y: 1. },
        window: Point { x: 1., y: 1. },
        modifiers: 0,
    };

    assert!(
        page.accessibility_action(revision, button, AccessAction::Press, tap, &mut Lines)
            .is_err()
    );
    page.step(
        &[Event::Set(SlotId(0), Input::Int(2))],
        &[],
        surface,
        &mut Lines,
    )
    .unwrap();
    assert!(
        page.snapshot()
            .unwrap()
            .access
            .iter()
            .any(|node| node.label == "1")
    );
}
