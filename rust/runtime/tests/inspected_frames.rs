#![forbid(unsafe_code)]
use loom_runtime::{
    binary::DecodeProfile,
    controls::page::ControlPage,
    document::decode,
    layout::{
        box_model::Size,
        engine::TextAnswer,
        page::{PageLayout, TextHost, TextItem},
        tree::Kind,
    },
    model::Trust,
    session::Session,
};

struct Host;

impl TextHost for Host {
    fn text(&mut self, item: TextItem<'_>, _: f64) -> TextAnswer {
        let size = Size { width: item.text.chars().count() as f64 * 7., height: 16. };
        TextAnswer { size, reusable: true }
    }

    fn image(&mut self, _: &str) -> Size {
        Size::default()
    }
}

const SIZE: Size = Size { width: 400., height: 700. };

fn frames(hex: &str, kind: Kind, distance: f64) -> Vec<[f64; 4]> {
    let hex = hex.trim();
    let bytes: Vec<u8> = (0..hex.len()).step_by(2).map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap()).collect();
    let mut session = Session::open(decode(&bytes, DecodeProfile::Bundled).unwrap(), Trust::App).unwrap();
    let mut page = PageLayout::default();
    session.show(&mut page, &mut Host, SIZE).unwrap();
    if let Some(scroll) = session.instances().iter().position(|i| i.kind == Kind::Scroll as u8) {
        let scroll = page.element(scroll).unwrap();
        page.scroll_by(scroll, distance);
        session.show(&mut page, &mut Host, SIZE).unwrap();
    }
    let mut view = ControlPage::default();
    view.sync(&session, &mut page).unwrap();
    let instances = (0..).zip(session.instances());
    instances
        .filter(|(_, instance)| instance.kind == kind as u8)
        .map(|(at, _)| view.inspected_frame(at).unwrap())
        .map(|frame| [frame.x, frame.y, frame.width, frame.height])
        .collect()
}

#[test]
fn a_scroll_path_does_not_move_the_inspected_frame() {
    let path = include_str!("fixtures/scroll-path.txt");
    for distance in [0., 100., 250.] {
        let expected = [
            [0., -distance, 400., 2000.],
            [10., 100., 40., 20.],
            [0., 0., 40., 20.],
            [0., 900., 30., 30.],
            [0., 0., 60., 60.],
            [0., 0., 10., 10.],
        ];
        assert_eq!(frames(path, Kind::Rect, distance), expected, "scrolled by {distance}");
    }
}

#[test]
fn the_turn_of_a_cube_does_not_move_the_inspected_frame() {
    let cube = include_str!("fixtures/cube-sides.txt");
    let expected = [[100., 310., 200., 80.], [100., 310., 200., 80.], [190., 310., 20., 80.]];
    assert_eq!(frames(cube, Kind::Media, 0.), expected);
}

#[test]
fn a_header_that_sticks_is_inspected_at_the_top_of_its_list() {
    let pins = include_str!("fixtures/display-pins.txt");
    let below = [[0., 430., 400., 24.], [0., 526., 400., 24.]];
    for (distance, expected) in [
        (0., vec![[0., 60., 400., 28.]]),
        (100., vec![[0., 60., 400., 28.], [0., 268., 400., 28.]]),
        (290., vec![[0., 50., 400., 28.], [0., 78., 400., 28.]]),
        (400., vec![[0., 60., 400., 28.], [0., 276., 400., 28.]]),
    ] {
        let mut headers = frames(pins, Kind::HStack, distance);
        headers.retain(|frame| (0. ..300.).contains(&frame[1]) && frame[3] == 28.);
        assert_eq!(headers, expected, "scrolled by {distance}");
        let mut others = frames(pins, Kind::HStack, distance);
        others.retain(|frame| below.contains(frame));
        assert_eq!(others, below, "scrolled by {distance}");
    }
}
