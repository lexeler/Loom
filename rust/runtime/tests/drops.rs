#![forbid(unsafe_code)]
use loom_runtime::{
    access::AccessHost,
    controls::{
        Point,
        drops::{DropContents, DropKinds},
    },
    layout::{
        box_model::Size,
        engine::TextAnswer,
        page::{TextHost, TextItem},
    },
    model::{SlotId, Trust, Value},
    page::{Page, Surface},
    session::{Event, Input},
};

const RECORDING: &str = include_str!("fixtures/drops.txt");
const SLOTS: [&str; 4] = ["seen", "shown", "locked", "waits"];

struct Host;

impl AccessHost for Host {}
impl TextHost for Host {
    fn text(&mut self, _: TextItem<'_>, _: f64) -> TextAnswer {
        TextAnswer {
            size: Size::default(),
            reusable: true,
        }
    }

    fn image(&mut self, _: &str) -> Size {
        Size::default()
    }
}

fn bytes(hex: &str) -> Vec<u8> {
    (0..hex.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap())
        .collect()
}

fn nothing() -> DropContents {
    DropContents {
        kinds: DropKinds::NONE,
        files: Vec::new(),
        text: String::new(),
        board: String::new(),
    }
}

struct Drag<'a> {
    page: Page<'a>,
    surface: Surface,
    contents: DropContents,
    heard: usize,
}

impl<'a> Drag<'a> {
    fn open(data: &'a [u8], trust: &str) -> Self {
        let trust = match trust {
            "untrusted" => Trust::Untrusted,
            "user" => Trust::User,
            "app" => Trust::App,
            _ => panic!("{trust}"),
        };
        let surface = Surface {
            viewport: Size {
                width: 400.,
                height: 300.,
            },
            ..Surface::default()
        };
        Self {
            page: Page::open_bytes(data, trust, &[], &[], surface, &mut Host).unwrap(),
            surface,
            contents: nothing(),
            heard: 0,
        }
    }

    fn leave(&mut self) {
        self.page
            .drag_left(&self.contents, self.surface, &mut Host)
            .unwrap();
    }

    fn play(&mut self, event: &[&str]) -> Option<bool> {
        let point = |x: &str, y: &str| Point {
            x: x.parse().unwrap(),
            y: y.parse().unwrap(),
        };
        match *event {
            ["carry", files, image, text, board] => {
                self.leave();
                self.contents = DropContents::new(
                    files
                        .split('|')
                        .filter(|file| !file.is_empty())
                        .map(str::to_owned)
                        .collect(),
                    image == "1",
                    text.strip_prefix('+').map(str::to_owned),
                    board.to_owned(),
                );
                None
            }
            ["set", name, value] => {
                let slot = SLOTS.iter().position(|slot| *slot == name).unwrap();
                let event = Event::Set(SlotId(slot as u32), Input::Bool(value == "true"));
                self.page
                    .step(&[event], &[], self.surface, &mut Host)
                    .unwrap();
                None
            }
            ["over", x, y] => Some(
                self.page
                    .drag_over(point(x, y), &self.contents, self.surface, &mut Host)
                    .unwrap(),
            ),
            ["drop", x, y] => Some(
                self.page
                    .drop_at(point(x, y), &self.contents, self.surface, &mut Host)
                    .unwrap(),
            ),
            ["leave"] => {
                self.leave();
                None
            }
            _ => panic!("{event:?}"),
        }
    }

    fn newly_seen(&mut self) -> Vec<String> {
        let shown = self.page.snapshot().unwrap();
        let values = shown.session.values();
        let Value::List(seen) = shown.session.state()[0] else {
            panic!("no list");
        };
        let seen = values.list(seen).unwrap();
        let new = seen[self.heard..]
            .iter()
            .map(|&value| values.text(value).unwrap())
            .collect();
        self.heard = seen.len();
        new
    }
}

#[test]
fn a_drag_is_answered_as_in_the_recording_of_swift() {
    let (document, events) = RECORDING.split_once('\n').unwrap();
    let data = bytes(document.trim_end());
    let mut drag = None;
    let mut case = "";
    let mut played = 0;
    for line in events.lines() {
        if let Some(name) = line.strip_prefix("case\t") {
            case = name;
            continue;
        }
        let (event, expected) = line.split_once("\t=\t").unwrap();
        let fields: Vec<_> = event.split('\t').collect();
        let answer = if let ["open", trust] = *fields {
            drag = Some(Drag::open(&data, trust));
            None
        } else {
            drag.as_mut().unwrap().play(&fields)
        };
        let mut shown = answer.map_or("-".to_owned(), |answer| answer.to_string());
        for call in drag.as_mut().unwrap().newly_seen() {
            shown.push('\t');
            shown.push_str(&call);
        }
        assert_eq!(shown, expected, "{case}: {event}");
        played += 1;
    }
    assert_eq!(played, 120);
}
