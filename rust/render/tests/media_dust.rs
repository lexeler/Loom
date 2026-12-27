use loom_compiler::{Options, libraries::Libraries};
use loom_runtime::{
    access::AccessHost,
    display::{Effect, Scene, Step},
    layout::{
        box_model::Size,
        engine::TextAnswer,
        page::{TextHost, TextItem},
    },
    model::Trust,
    page::{Page, Surface},
};

struct Blank;

impl AccessHost for Blank {}
impl TextHost for Blank {
    fn text(&mut self, _: TextItem<'_>, _: f64) -> TextAnswer {
        TextAnswer { size: Size::default(), reusable: true }
    }
    fn image(&mut self, _: &str) -> Size {
        Size::default()
    }
}

fn compiled(source: &str) -> Vec<u8> {
    let options = Options {
        trust: loom_compiler::Trust::App,
        prelude: None,
        libraries: &Libraries::standard(),
        resolver: None,
        source_id: None,
        lints: false,
        pixels: false,
    };
    loom_compiler::compile(source, &options).unwrap().document.encoded().unwrap()
}

fn drawn<T>(view: &str, look: impl FnOnce(&Scene) -> T) -> T {
    let bytes = compiled(&format!("ZStack {{ {view} }}.frame(width: 200, height: 200)"));
    let surface = Surface { viewport: Size { width: 200., height: 200. }, ..Surface::default() };
    let page = Page::open_bytes(&bytes, Trust::App, &[], &[], surface, &mut Blank).unwrap();
    look(page.snapshot().unwrap().display.drawing().unwrap())
}

fn dust(scene: &Scene) -> (usize, Vec<[f64; 4]>) {
    let place = scene.commands.iter().position(|command| matches!(command.step, Step::Dust { .. })).unwrap();
    let clips = scene.commands[..place].iter().filter_map(|command| match command.step {
        Step::Group { effect: Effect::Clip(shell), end } if end as usize > place => Some(shell.radii),
        _ => None,
    });
    (place, clips.collect())
}

const DUST: &str = r#".particles(style: "spoiler", revealed: false)"#;

#[test]
fn dust_stays_in_the_round_corners_of_the_view_that_clips() {
    let view = |clip: &str, content: &str| {
        format!("ZStack {{ {content} }}.frame(width: 100, height: 60).cornerRadius(16){clip}{DUST}")
    };
    for content in ["", "Rect().frame(width: 20, height: 20)"] {
        assert_eq!(drawn(&view(".clip()", content), dust).1, [[16.; 4]], "{content}");
        assert!(drawn(&view("", content), dust).1.is_empty(), "{content}");
    }
    let child = "Rect().frame(width: 20, height: 20)";
    for look in [r##".fill("#446688").shadow(6)"##, r#".glass(radius: 8, look: "baked")"#] {
        assert_eq!(drawn(&view(&format!("{look}.clip()"), child), dust).1, [[16.; 4]], "{look}");
    }
    let path = format!(r#"Path("M0 0H100V60H0Z").frame(width: 100, height: 60).cornerRadius(16).clip(){DUST}"#);
    assert_eq!(drawn(&path, dust).1, [[16.; 4]]);
}

#[test]
fn dust_lies_over_the_picture_and_under_the_children() {
    let picture = format!(r#"Image("photo").frame(width: 100, height: 60){DUST}"#);
    drawn(&picture, |scene| {
        let content = scene.commands.iter().position(|command| matches!(command.step, Step::Content(_))).unwrap();
        assert!(content < dust(scene).0);
    });
    let parent = format!(r##"ZStack {{ Rect().fill("#ff0000").frame(width: 20, height: 20) }}.frame(width: 100, height: 60){DUST}"##);
    drawn(&parent, |scene| {
        let child = scene.commands.iter().rposition(|command| matches!(command.step, Step::Fill { .. })).unwrap();
        assert!(dust(scene).0 < child);
    });
}
