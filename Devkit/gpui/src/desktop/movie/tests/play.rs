use super::{super::play::*, join::{ROUND, part}, *};
use std::sync::Arc;

type Picture = (usize, usize, Vec<u8>);

#[derive(Default)]
struct Seen {
    pictures: Vec<Picture>,
    events: Vec<(u32, i64)>,
}

static SEEN: LazyLock<Mutex<HashMap<u32, Arc<Mutex<Seen>>>>> = LazyLock::new(Mutex::default);
static LAST: AtomicU32 = AtomicU32::new(1);

extern "C" fn on_picture(id: u32, width: u32, height: u32) {
    let seen = SEEN.lock().unwrap().get(&id).cloned();
    let mut planes = vec![0; (width * height * 3 / 2) as usize];
    assert!(loom_film_read(id, planes.as_mut_slice().into()));
    seen.unwrap().lock().unwrap().pictures.push((width as usize, height as usize, planes));
}

extern "C" fn on_event(id: u32, kind: u32, value: i64) {
    let seen = SEEN.lock().unwrap().get(&id).cloned();
    seen.unwrap().lock().unwrap().events.push((kind, value));
}

struct Player(u32, Arc<Mutex<Seen>>);

impl Player {
    fn new(path: &Path) -> Self {
        let player = Self(LAST.fetch_add(1, Ordering::Relaxed), Arc::default());
        SEEN.lock().unwrap().insert(player.0, Arc::clone(&player.1));
        assert!(loom_film_open(player.0, char_p::new(path.to_str().unwrap()).as_ref(), on_picture, on_event));
        loom_film_volume(player.0, 0.);
        player
    }

    fn wait<T>(&self, what: &str, find: impl Fn(&Seen) -> Option<T>) -> T {
        for _ in 0..2_000 {
            if let Some(found) = find(&self.1.lock().unwrap()) {
                return found;
            }
            thread::sleep(Duration::from_millis(5));
        }
        panic!("no {what}: {:?}", self.1.lock().unwrap().events);
    }

    fn event(&self, kind: u32) -> i64 {
        self.wait("event", |seen| seen.events.iter().find(|event| event.0 == kind).map(|event| event.1))
    }

    fn seek(&self, time: i64) -> Picture {
        *self.1.lock().unwrap() = Seen::default();
        loom_film_seek(self.0, time);
        self.event(3);
        thread::sleep(Duration::from_millis(150));
        self.wait("picture", |seen| seen.pictures.last().cloned())
    }
}

impl Drop for Player {
    fn drop(&mut self) { loom_film_close(self.0); }
}

fn sample((width, height, planes): &Picture, across: usize) -> [u8; 3] {
    let (x, y) = (width * across / 4, height / 2);
    let chroma = y / 2 * (width / 2) + x / 2;
    [planes[y * width + x], planes[width * height + chroma], planes[width * height * 5 / 4 + chroma]]
}

fn shades(format: LoomMovieFormat) -> Take {
    let pictures: Vec<_> = (0..10)
        .map(|step| planes(format, move |x, _| if x < format.width / 2 { [20 * step + 30; 3] } else { [200, 30, 30] }))
        .collect();
    part(format, 60, |index| pictures[index as usize / 6].clone())
}

fn without_tag(format: LoomMovieFormat, color: [u8; 3]) -> [u8; 3] {
    let seen = rgba(&planes(format, move |_, _| color), LoomMovieFormat { bt601: true, ..format });
    let shown = planes(LoomMovieFormat { bt601: false, ..format }, move |_, _| [seen[0], seen[1], seen[2]]);
    sample(&(format.width as usize, format.height as usize, shown), 1)
}

#[test]
fn a_seek_shows_the_frame_of_its_time_in_the_right_colors() {
    if !has_encoder() {
        return;
    }
    for (width, height, bt601) in [(320, 192, true), (320, 192, false), (1280, 720, false)] {
        let format = LoomMovieFormat { width, height, bt601, ..ROUND };
        let red = [73, 111, 203];
        let small = if height < 720 { without_tag(format, [200, 30, 30]) } else { red };
        let film = shades(format);
        let player = Player::new(&film.path);
        assert!((player.event(0) - 2 * SECOND).abs() < SECOND / 10);
        for step in [0, 6, 3, 9] {
            let picture = player.seek(step * SECOND / 5 + SECOND / 60);
            assert_eq!([picture.0, picture.1], [width as usize, height as usize]);
            let luma = (16. + 219. * (20. * step as f64 + 30.) / 255.) as u8;
            for (found, wanted) in [(sample(&picture, 1), [[luma, 128, 128]; 2]), (sample(&picture, 3), [red, small])] {
                let near = |wanted: [u8; 3]| found.iter().zip(wanted).all(|(a, b)| a.abs_diff(b) <= 4);
                assert!(wanted.into_iter().any(near), "{width} {bt601} {step}: {found:?}, not {wanted:?}");
            }
            assert!((loom_film_time(player.0) - step * SECOND / 5).abs() < SECOND / 10);
        }
    }
}

#[test]
fn a_seek_ends_with_its_own_picture_on_the_screen() {
    if !has_encoder() {
        return;
    }
    let film = part(ROUND, 60, |index| planes(ROUND, move |_, _| [3 * index as u8 + 30; 3]));
    let player = Player::new(&film.path);
    player.event(0);
    for index in [5, 40, 13, 51, 27].into_iter().cycle().take(60) {
        *player.1.lock().unwrap() = Seen::default();
        loom_film_seek(player.0, (2 * index + 1) * SECOND / 60);
        player.event(3);
        let found = f64::from(sample(player.1.lock().unwrap().pictures.last().expect("a picture"), 1)[0]);
        let wanted = 16. + 219. * (3. * index as f64 + 30.) / 255.;
        assert!((found - wanted).abs() < 1.5, "{index}: {found}, not {wanted}");
    }
}

#[test]
fn a_film_plays_in_real_time_to_its_end_and_a_closed_one_is_silent() {
    if !has_encoder() {
        return;
    }
    let film = shades(ROUND);
    let player = Player::new(&film.path);
    player.event(0);
    let start = std::time::Instant::now();
    loom_film_play(player.0);
    player.event(1);
    let length = start.elapsed().as_secs_f64();
    assert!(length > 1.8, "{length}");
    loom_film_close(player.0);
    thread::sleep(Duration::from_millis(100));
    let count = player.1.lock().unwrap().pictures.len();
    assert!(count > 20, "{count}");
    loom_film_play(player.0);
    loom_film_seek(player.0, 0);
    assert_eq!(loom_film_time(player.0), 0);
    assert!(!loom_film_read(player.0, vec![0; 135_000].as_mut_slice().into()));
    thread::sleep(Duration::from_millis(200));
    assert_eq!(player.1.lock().unwrap().pictures.len(), count);
}

#[test]
fn a_large_film_is_shown_smaller() {
    if !has_encoder() {
        return;
    }
    let film = shades(LoomMovieFormat { width: 1920, height: 1080, ..ROUND });
    let player = Player::new(&film.path);
    player.event(0);
    let picture = player.seek(SECOND / 60);
    assert_eq!([picture.0, picture.1], [1280, 720]);
}

#[test]
fn a_file_that_is_no_film_fails() {
    let path = std::env::temp_dir().join(format!("loom-film-{}-text.mp4", std::process::id()));
    fs::write(&path, b"no film").unwrap();
    Player::new(&path).event(2);
    fs::remove_file(&path).unwrap();
    Player::new(&path).event(2);
}
