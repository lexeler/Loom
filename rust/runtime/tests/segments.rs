#![forbid(unsafe_code)]
use loom_runtime::{
    access::{AccessHost, Allowed, Role, Segments, allowed, segments},
    controls::{
        Point,
        actions::Tap,
        batch::{Input as Touch, TimedInput},
    },
    layout::{
        box_model::Size,
        engine::TextAnswer,
        page::{TextHost, TextItem},
    },
    model::{SlotId, Trust, Value},
    page::{AccessAction, Page, Surface},
    session::{Event, Input},
};

const TAB: usize = 0;
const TAPS: usize = 1;
const FAR: usize = 2;
const OFF: usize = 3;
const PRESSED: usize = 4;
const MANY: usize = 5;
const BUSY: usize = 6;

struct Host;

impl AccessHost for Host {}
impl TextHost for Host {
    fn text(&mut self, item: TextItem<'_>, _: f64) -> TextAnswer {
        TextAnswer {
            size: Size { width: item.text.len() as f64 * 7., height: 16. },
            reusable: true,
        }
    }

    fn segment_width(&mut self, label: &str, _: f32) -> Option<f64> {
        Some(label.len() as f64 * 7.)
    }

    fn image(&mut self, _: &str) -> Size {
        Size::default()
    }
}

struct Told<'a> {
    page: Page<'a>,
    surface: Surface,
}

impl Told<'_> {
    fn open(data: &[u8], right_to_left: bool) -> Told<'_> {
        let viewport = Size { width: 320., height: 480. };
        let surface = Surface { viewport, accessibility: true, right_to_left, ..Surface::default() };
        let page = Page::open_bytes(data, Trust::App, &[], &[], surface, &mut Host).unwrap();
        Told { page, surface }
    }

    fn parts(&self, row: usize) -> Segments {
        let view = self.page.snapshot().unwrap();
        segments(view.session, view.layout, view.display.drawing(), &view.access[row]).unwrap()
    }

    fn act(&mut self, row: u32, index: u32) -> bool {
        let revision = self.page.snapshot().unwrap().revision;
        let action = AccessAction::Segment(index);
        self.page.accessibility_action(revision, row, action, Tap::default(), &mut Host).unwrap()
    }

    fn set(&mut self, slot: usize, on: bool) {
        self.page.step(&[Event::Set(SlotId(slot as u32), Input::Bool(on))], &[], self.surface, &mut Host).unwrap();
    }

    fn state(&self, slot: usize) -> Value {
        self.page.snapshot().unwrap().session.state()[slot]
    }

    fn click(&mut self, point: Point) {
        for event in [Touch::Press { point }, Touch::Release { point, window_local: None, cancelled: false }] {
            self.surface.now += 0.05;
            let input = TimedInput { time: self.surface.now, event };
            self.page.step_inputs(&[], &[input], self.surface, &mut Host, |_, _, _| Tap::default()).unwrap();
        }
        self.surface.now += 2.;
        self.page.step(&[], &[], self.surface, &mut Host).unwrap();
    }
}

fn document() -> Vec<u8> {
    let hex = include_str!("fixtures/segments.txt").trim();
    (0..hex.len()).step_by(2).map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap()).collect()
}

fn titles(told: &Told<'_>, row: usize) -> Vec<(String, bool)> {
    told.parts(row).items.into_iter().map(|part| (part.title, part.is_selected)).collect()
}

#[test]
fn each_segment_is_told_with_its_title_and_whether_it_is_selected() {
    let data = document();
    let mut told = Told::open(&data, false);
    let view = told.page.snapshot().unwrap();
    let named: Vec<_> = view.access.iter().map(|node| (node.role, node.label.as_str(), node.value.as_deref())).collect();
    assert_eq!(named[0], (Role::RadioGroup, "Range", Some("Week")));
    assert_eq!(named[1], (Role::RadioGroup, "", Some("One")));
    let around = allowed(view.session, &view.access[0]).unwrap();
    assert_eq!(around, Allowed::REVEAL);
    let list = |parts: &[(&str, bool)]| parts.iter().map(|&(title, on)| (title.to_owned(), on)).collect::<Vec<_>>();
    assert_eq!(titles(&told, 0), list(&[("Day", false), ("Week", true), ("Month", false)]));
    assert_eq!(titles(&told, 1), list(&[("One", true), ("Two", false)]));
    assert_eq!(told.parts(4), Segments::default());
    let press = Allowed(Allowed::PRESS.0 | Allowed::REVEAL.0);
    assert_eq!(told.parts(0).allowed, Allowed(press.0 | Allowed::MENU.0));
    assert_eq!(told.parts(1).allowed, press);
    told.set(OFF, true);
    told.set(BUSY, true);
    assert_eq!(told.parts(1).allowed, Allowed::REVEAL);
    assert_eq!(told.parts(2).allowed, Allowed::default());
}

#[test]
fn a_segment_is_selected_from_the_tree() {
    let data = document();
    let mut told = Told::open(&data, false);
    assert!(told.act(0, 2));
    assert_eq!((told.state(TAB), told.state(TAPS)), (Value::Int(2), Value::Int(1)));
    assert!(told.parts(0).items[2].is_selected && !told.parts(0).items[1].is_selected);
    assert!(told.act(0, 2));
    assert_eq!((told.state(TAB), told.state(TAPS)), (Value::Int(2), Value::Int(2)));
    assert!(told.act(1, 1));
    assert_eq!(told.state(FAR), Value::Int(1));
    assert!(told.act(2, 1));
    assert_eq!(told.state(PRESSED), Value::Int(1));
    for (row, index) in [(0, 3), (1, u32::MAX), (4, 0)] {
        assert!(!told.act(row, index));
    }
    told.set(OFF, true);
    told.set(BUSY, true);
    assert!(!told.act(1, 0) && !told.act(2, 0));
    assert_eq!((told.state(FAR), told.state(PRESSED)), (Value::Int(1), Value::Int(1)));
}

#[test]
fn a_click_in_the_place_of_a_segment_selects_it() {
    let data = document();
    for right_to_left in [false, true] {
        let mut told = Told::open(&data, right_to_left);
        let mut clicks = 0;
        for (row, slot) in [(0, TAB), (1, FAR), (3, MANY)] {
            for index in 0..told.parts(row).items.len() {
                let part = told.parts(row).items.swap_remove(index).frame.unwrap();
                let view = told.page.snapshot().unwrap();
                let instance = view.access[row].instance;
                let place = view.display.layers.iter().find(|layer| layer.instance == instance).unwrap().frame;
                let x = part.x + part.width / 2.;
                if !(0. ..place.width).contains(&x) {
                    assert_eq!(row, 3);
                    continue;
                }
                told.click(Point { x: place.x + x, y: place.y + part.y + part.height / 2. });
                assert_eq!(told.state(slot), Value::Int(index as i64), "{row} {right_to_left}");
                clicks += 1;
            }
        }
        assert_eq!(clicks, 7);
    }
}
