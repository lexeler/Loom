#![forbid(unsafe_code)]
use loom_compiler::{Options, libraries::Libraries};
use loom_runtime::{
    controls::{
        Point,
        actions::Tap,
        batch::{Change, Input, TimedInput},
        wheel::Phase,
    },
    layout::{
        box_model::Size,
        engine::TextAnswer,
        page::{TextHost, TextItem},
    },
    model::Trust,
    page::{Page, Surface},
};

const PAGES: &str = include_str!("pinned_pointer.txt");

struct Room;

impl TextHost for Room {
    fn text(&mut self, _: TextItem<'_>, _: f64) -> TextAnswer {
        TextAnswer { size: Size { width: 10., height: 16. }, reusable: true }
    }
    fn image(&mut self, _: &str) -> Size {
        Size::default()
    }
}

impl loom_runtime::access::AccessHost for Room {}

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

fn log(page: &Page<'_>) -> String {
    let session = page.snapshot().unwrap().session;
    session.values().text(session.state()[0]).unwrap()
}

struct Pointer<'a> {
    page: Page<'a>,
    surface: Surface,
    at: Point,
    over: Option<u32>,
}

impl Pointer<'_> {
    fn send(&mut self, event: Input<'_>) {
        let input = TimedInput { time: self.surface.now, event };
        let tap = |_, local: Option<Point>, _| Tap { local: local.unwrap_or_default(), ..Tap::default() };
        let (_, changes) = self.page.step_inputs(&[], &[input], self.surface, &mut Room, tap).unwrap();
        let mut again = false;
        for change in changes {
            match *change {
                Change::Hover { instance, inside, .. } => self.over = inside.then_some(instance),
                Change::SearchHoverAgain => again = true,
                _ => (),
            }
        }
        if again {
            self.hover(true);
        }
    }

    fn hover(&mut self, content_changed: bool) {
        let point = self.at;
        let leave_local = self.over.map(|view| {
            let frame = self.page.control_frame(view).unwrap();
            Point { x: point.x - frame.x, y: point.y - frame.y }
        });
        self.send(Input::Hover { point, leave_local, content_changed });
    }
}

#[test]
fn a_header_at_the_top_of_a_list_takes_the_pointer_as_in_swift() {
    let surface = Surface { viewport: Size { width: 200., height: 200. }, ..Surface::default() };
    let mut steps = 0;
    for part in PAGES.split("# ").skip(1) {
        let (title, part) = part.split_once('\n').unwrap();
        let (source, events) = part.split_once("---\n").unwrap();
        let bytes = compiled(source);
        let page = Page::open_bytes(&bytes, Trust::App, &[], &[], surface, &mut Room).unwrap();
        let mut pointer = Pointer { page, surface, at: Point::default(), over: None };
        for line in events.lines().filter(|line| !line.is_empty()) {
            let (event, swift) = line.split_once(" |").unwrap();
            let mut words = event.split(' ');
            let name = words.next().unwrap();
            let numbers: Vec<f64> = words.map(|word| word.parse().unwrap()).collect();
            let point = Point { x: numbers[0], y: numbers[1] };
            pointer.at = point;
            let known = log(&pointer.page).len();
            match name {
                "move" => pointer.hover(false),
                "down" => pointer.send(Input::ClickPress { point, clicks: 1 }),
                "up" => pointer.send(Input::Release { point, window_local: None, cancelled: false }),
                "wheel" => {
                    let (phase, momentum) = (Phase::None, Phase::None);
                    pointer.send(Input::Wheel { point, dx: numbers[2], dy: numbers[3], phase, momentum, precise: true, modifiers: 0, inverted: false });
                    pointer.hover(true);
                }
                _ => panic!("{event}"),
            }
            assert_eq!(&log(&pointer.page)[known..], swift, "{title}: {event}");
            steps += 1;
        }
    }
    assert_eq!(steps, 50);
}
