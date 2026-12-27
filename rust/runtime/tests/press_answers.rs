#![forbid(unsafe_code)]
use loom_runtime::{
    access::AccessHost,
    controls::{Point, actions::Tap, batch::{Input as Touch, TimedInput}},
    display::{Affine, Effect, Step},
    layout::{box_model::Size, engine::TextAnswer, page::{TextHost, TextItem}},
    model::Trust,
    page::{Page, Surface},
    session::Event,
};

const RED: [f64; 3] = [1., 0., 0.];

struct Host;

impl AccessHost for Host {}
impl TextHost for Host {
    fn text(&mut self, _: TextItem<'_>, _: f64) -> TextAnswer {
        TextAnswer { size: Size::default(), reusable: true }
    }

    fn image(&mut self, _: &str) -> Size {
        Size::default()
    }
}

#[derive(Clone, Copy, Debug)]
struct Shown {
    left: f64,
    top: f64,
    width: f64,
    height: f64,
    color: [f64; 3],
    opacity: f64,
}

struct Screen {
    page: Page<'static>,
    surface: Surface,
}

fn close(a: f64, b: f64) -> bool {
    (a - b).abs() < 1e-8
}

impl Screen {
    fn open() -> Self {
        Self::of(include_str!("fixtures/press-answers.txt").trim(), 280.)
    }

    fn of(hex: &str, height: f64) -> Self {
        let digits = (0..hex.len()).step_by(2);
        let data: Vec<u8> = digits.map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap()).collect();
        let surface = Surface { viewport: Size { width: 100., height }, now: 10., ..Surface::default() };
        let page = Page::open_bytes(data.leak(), Trust::App, &[], &[], surface, &mut Host).unwrap();
        let mut screen = Self { page, surface };
        screen.at(0.);
        screen
    }

    fn touch<const N: usize>(&mut self, time: f64, events: [Touch<'_>; N]) {
        self.surface.now = 10. + time;
        let inputs = events.map(|event| TimedInput { time: self.surface.now, event });
        self.page.step_inputs(&[], &inputs, self.surface, &mut Host, |_, _, _| Tap::default()).unwrap();
    }

    fn press(&mut self, time: f64, y: f64) {
        self.touch(time, [Touch::Press { point: Point { x: 50., y } }]);
    }

    fn drag(&mut self, time: f64, y: f64) {
        self.touch(time, [Touch::MovePress { point: Point { x: 50., y }, threshold: 3. }]);
    }

    fn release(&mut self, time: f64, y: f64) {
        self.touch(time, [Touch::Release { point: Point { x: 50., y }, window_local: None, cancelled: false }]);
    }

    fn send(&mut self, time: f64, handler: &str) {
        self.surface.now = 10. + time;
        self.page.step(&[Event::Handler(handler, &[])], &[], self.surface, &mut Host).unwrap();
    }

    fn at(&mut self, time: f64) -> bool {
        self.surface.now = 10. + time;
        self.page.step(&[], &[], self.surface, &mut Host).unwrap().moves_on
    }

    fn all(&self) -> Vec<Shown> {
        let shown = self.page.snapshot().unwrap();
        let scene = shown.display.drawing().unwrap();
        let mut open: Vec<(usize, Affine, f64)> = vec![(usize::MAX, Affine::moved(0., 0.), 1.)];
        let mut fills = Vec::new();
        for (at, command) in scene.commands.iter().enumerate() {
            while open.last().unwrap().0 <= at {
                open.pop();
            }
            let (_, turn, opacity) = *open.last().unwrap();
            match command.step {
                Step::Group { effect, end } => {
                    let inner = scene.flat_turn(effect).map_or(turn, |t| t.then(turn));
                    let opacity = if let Effect::Opacity(share) = effect { opacity * share } else { opacity };
                    open.push((end as usize, inner, opacity));
                }
                Step::Fill { shell, color: [r, g, b, a] } => {
                    let f = shell.frame;
                    let (left, top) = (turn.a * f.x + turn.tx, turn.d * f.y + turn.ty);
                    let (width, height) = (turn.a * f.width, turn.d * f.height);
                    fills.push(Shown { left, top, width, height, color: [r, g, b], opacity: a * opacity });
                }
                _ => {}
            }
        }
        fills
    }

    fn row(&self, row: usize) -> Shown {
        let middle = row as f64 * 40. + 20.;
        let is_row = |s: &&Shown| (s.top + s.height / 2. - middle).abs() < 0.01;
        *self.all().iter().find(is_row).unwrap_or_else(|| panic!("no row {row} in {:?}", self.all()))
    }

    fn opacity(&mut self, time: f64, row: usize) -> f64 {
        self.at(time);
        self.row(row).opacity
    }

    fn scale(&mut self, time: f64, row: usize) -> f64 {
        self.at(time);
        let shown = self.row(row);
        assert!(close(shown.height / 40., shown.width / 100.) && close(shown.left + shown.width / 2., 50.), "{shown:?}");
        shown.width / 100.
    }
}

fn check(shown: f64, wanted: f64) {
    assert!((shown - wanted).abs() < 1e-8, "{shown} instead of {wanted}");
}

#[test]
fn a_held_view_dims_and_comes_back() {
    let mut screen = Screen::open();
    assert!(!screen.at(0.));
    screen.press(1., 20.);
    assert!(screen.page.snapshot().unwrap().moves_on);
    for (time, wanted) in [(1., 1.), (1.0125, 0.83659576), (1.025, 0.67903864), (1.0375, 0.61581641), (1.05, 0.6)] {
        check(screen.opacity(time, 0), wanted);
    }
    assert!(!screen.at(1.1));
    check(screen.opacity(4., 0), 0.6);
    screen.release(5., 20.);
    for (time, wanted) in [(5., 0.6), (5.05, 0.76340424), (5.1, 0.92096136), (5.15, 0.98418359), (5.2, 1.)] {
        check(screen.opacity(time, 0), wanted);
    }
    assert!(!screen.at(5.3));
    check(screen.row(1).opacity, 1.);
}

#[test]
fn a_dim_starts_with_the_frame_that_shows_it_and_turns_back_from_where_it_is() {
    let mut screen = Screen::open();
    screen.press(1., 20.);
    check(screen.opacity(1.01, 0), 1.);
    check(screen.opacity(1.035, 0), 0.67903864);
    screen.release(1.035, 20.);
    check(screen.opacity(1.035, 0), 0.67903864);
    check(screen.opacity(1.135, 0), 0.93657912);
    screen.at(2.);
    screen.press(2., 20.);
    screen.at(2.);
    screen.at(2.1);
    screen.release(2.1, 20.);
    screen.at(2.1);
    check(screen.opacity(2.15, 0), 0.76340424);
    screen.press(2.15, 20.);
    check(screen.opacity(2.15, 0), 0.76340424);
    check(screen.opacity(2.175, 0), 0.63228812);
    check(screen.opacity(2.2, 0), 0.6);
}

#[test]
fn a_press_and_a_release_between_two_frames_leave_no_dim() {
    let mut screen = Screen::open();
    let point = Point { x: 50., y: 20. };
    screen.touch(1., [Touch::Press { point }, Touch::Release { point, window_local: None, cancelled: false }]);
    for time in [1.01, 1.03, 1.06] {
        check(screen.opacity(time, 0), 1.);
    }
    assert!(!screen.at(1.1));
}

#[test]
fn leaving_a_view_lets_it_go_and_returning_holds_it_again() {
    let mut screen = Screen::open();
    screen.press(1., 20.);
    screen.at(1.);
    check(screen.opacity(1.1, 0), 0.6);
    screen.drag(1.1, 60.);
    screen.at(1.1);
    check(screen.opacity(1.2, 0), 0.92096136);
    check(screen.opacity(1.3, 0), 1.);
    check(screen.row(1).opacity, 1.);
    screen.drag(1.4, 20.);
    screen.at(1.4);
    check(screen.opacity(1.45, 0), 0.6);
    screen.release(1.5, 60.);
    screen.at(1.5);
    check(screen.opacity(1.6, 0), 0.92096136);
}

#[test]
fn a_held_view_shrinks_with_its_background_and_springs_back() {
    let mut screen = Screen::open();
    screen.press(1., 100.);
    for (time, wanted) in [(1., 1.), (1.05, 0.92814099), (1.1, 0.89389561), (1.2, 0.90030081), (1.3, 0.9)] {
        check(screen.scale(time, 2), wanted);
        check(screen.row(2).opacity, 1.);
        assert_eq!(screen.all().len(), 7);
    }
    assert!(!screen.at(1.4));
    screen.release(2., 100.);
    for (time, wanted) in [(2., 0.9), (2.05, 0.97185901), (2.1, 1.00610439), (2.3, 1.)] {
        check(screen.scale(time, 2), wanted);
    }
    assert!(!screen.at(2.4));
}

#[test]
fn an_early_release_springs_from_the_pressed_size() {
    let mut screen = Screen::open();
    screen.press(1., 100.);
    check(screen.scale(1.05, 2), 0.92814099);
    screen.release(1.05, 100.);
    check(screen.scale(1.05, 2), 0.9);
    check(screen.scale(1.1, 2), 0.97185901);
    screen.press(1.1, 100.);
    check(screen.scale(1.1, 2), 0.97185901);
    check(screen.scale(1.15, 2), 0.92022184);
    check(screen.scale(1.4, 2), 0.9);
    screen.release(2., 100.);
    screen.at(2.3);
    screen.press(3., 220.);
    check(screen.scale(3.3, 5), 1.2);
}

#[test]
fn reduced_motion_scales_at_once_and_still_dims() {
    let mut screen = Screen::open();
    screen.surface.reduces_motion = true;
    screen.at(0.);
    screen.press(1., 100.);
    check(screen.scale(1., 2), 0.9);
    screen.release(1.1, 100.);
    check(screen.scale(1.1, 2), 1.);
    screen.press(2., 20.);
    screen.at(2.);
    check(screen.opacity(2.025, 0), 0.67903864);
}

#[test]
fn a_view_with_a_color_for_the_pointer_does_not_dim() {
    let mut screen = Screen::open();
    for (row, start) in [(1, 1.), (3, 2.)] {
        screen.press(start, row as f64 * 40. + 20.);
        screen.at(start);
        check(screen.opacity(start + 0.1, row), 1.);
        screen.release(start + 0.2, row as f64 * 40. + 20.);
        assert!(!screen.at(start + 0.5));
    }
}

#[test]
fn a_disabled_view_dims_and_a_button_that_is_disabled_lets_go() {
    let mut screen = Screen::open();
    screen.press(1., 180.);
    screen.at(1.);
    check(screen.opacity(1.1, 4), 0.2);
    screen.release(1.2, 180.);
    screen.press(2., 260.);
    screen.at(2.);
    check(screen.opacity(2.1, 6), 0.6);
    screen.send(3., "lock");
    check(screen.opacity(3.1, 6), 0.92096136);
    check(screen.opacity(3.2, 6), 1.);
    screen.release(3.3, 260.);
    screen.press(4., 260.);
    screen.at(4.);
    check(screen.opacity(4.1, 6), 1.);
}

#[test]
fn a_press_on_a_field_leaves_its_row_alone_unless_the_field_is_disabled() {
    let mut screen = Screen::of(include_str!("fixtures/press-field-rows.txt").trim(), 120.);
    for (start, row, x, wanted) in [(1., 0, 20., 1.), (2., 0, 80., 0.6), (3., 1, 20., 0.6), (4., 1, 80., 0.6)] {
        let point = Point { x, y: row as f64 * 40. + 20. };
        screen.touch(start, [Touch::Press { point }]);
        screen.at(start);
        check(screen.opacity(start + 0.1, row), wanted);
        screen.touch(start + 0.2, [Touch::Release { point, window_local: None, cancelled: false }]);
        screen.at(start + 0.2);
        check(screen.opacity(start + 0.9, row), 1.);
    }
}

#[test]
fn a_view_that_goes_away_takes_its_answers_along() {
    let mut screen = Screen::open();
    screen.press(1., 260.);
    screen.at(1.);
    screen.at(1.02);
    screen.send(1.03, "hide");
    screen.release(1.04, 260.);
    screen.at(1.05);
    assert!(!screen.at(1.4));
    assert!(screen.all().iter().all(|shown| shown.opacity == 1. && shown.color == RED));
}

#[test]
fn several_views_answer_at_once() {
    let mut screen = Screen::open();
    screen.press(1., 20.);
    screen.at(1.);
    screen.at(1.05);
    screen.release(1.1, 20.);
    screen.press(1.1, 100.);
    screen.at(1.1);
    screen.at(1.2);
    check(screen.row(0).opacity, 0.92096136);
    check(screen.row(2).width / 100., 0.89389561);
}
