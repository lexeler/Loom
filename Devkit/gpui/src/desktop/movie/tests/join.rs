use super::{super::join::*, *};

static LISTENERS: LazyLock<Mutex<HashMap<u32, Sender<i64>>>> = LazyLock::new(Mutex::default);
static LAST: AtomicU32 = AtomicU32::new(1);

extern "C" fn on_joined(id: u32, length: i64) {
    let listener = LISTENERS.lock().unwrap().remove(&id);
    listener.unwrap().send(length).unwrap();
}

struct Joined(PathBuf, i64);

impl Drop for Joined {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.0);
    }
}

fn run(paths: &[&PathBuf], start: i64, end: i64, stops: bool) -> Joined {
    let id = LAST.fetch_add(1, Ordering::Relaxed);
    let output = std::env::temp_dir().join(format!("loom-join-{}-{id}.mp4", std::process::id()));
    let _ = fs::remove_file(&output);
    let paths = paths.iter().map(|path| path.to_str().unwrap()).collect::<Vec<_>>().join("\n");
    let (sender, joined) = channel();
    LISTENERS.lock().unwrap().insert(id, sender);
    assert!(loom_movie_join(id, char_p::new(paths).as_ref(), char_p::new(output.to_str().unwrap()).as_ref(), start, end, on_joined));
    if stops {
        loom_movie_join_stop(id);
    }
    Joined(output, joined.recv_timeout(Duration::from_secs(60)).unwrap())
}

pub(super) fn part(format: LoomMovieFormat, frames: i64, color: impl Fn(i64) -> Vec<u8>) -> Take {
    let take = Take::new(format);
    for index in 0..frames {
        assert_eq!(take.frame(&color(index), index * SECOND / 30), WRITTEN);
        if format.sound_rate > 0 {
            let count = format.sound_rate as usize / 30;
            assert_eq!(loom_movie_sound(take.id, tone(format.sound_rate, index as usize * count, count).as_slice().into()), WRITTEN);
        }
    }
    assert!(take.finish(frames * SECOND / 30));
    take
}

pub(super) const ROUND: LoomMovieFormat = LoomMovieFormat { width: 300, height: 300, sound_rate: 48_000, bit_rate: 1_000_000, ..PLAIN };

fn assert_length(joined: &Joined, wanted: i64) {
    let real = clip(&joined.0).OriginalDuration().unwrap().Duration;
    for length in [joined.1, real] {
        assert!(length.abs_diff(wanted) < 500_000, "{length}, not {wanted}");
    }
}

#[test]
fn parts_follow_each_other_with_their_colors_and_sound() {
    if !has_encoder() {
        return;
    }
    for (bt601, full_range, width, height) in [(false, false, 300, 300), (true, false, 300, 300), (false, true, 300, 300), (true, true, 300, 300), (false, false, 1280, 720)] {
        let format = LoomMovieFormat { width, height, bt601, full_range, ..ROUND };
        let picture = planes(format, quarters(format));
        let (first, second) = (part(format, 15, |_| picture.clone()), part(format, 30, |_| picture.clone()));
        let film = run(&[&first.path, &second.path], 0, i64::MAX, false);
        assert_length(&film, 3 * SECOND / 2);
        assert!(frame_count(&film.0).abs_diff(45) <= 1, "{}", frame_count(&film.0));
        for time in [SECOND / 5, SECOND] {
            let (found, wanted) = (corners(&film.0, time, width, height), corners(&first.path, SECOND / 5, width, height));
            assert!(found.as_flattened().iter().zip(wanted.as_flattened()).all(|(a, b)| a.abs_diff(*b) <= 4), "{format:?}: {found:?}, not {wanted:?}");
        }
        let sound = heard(&film.0);
        assert!(sound.len().abs_diff(72_000) < 2_400, "{}", sound.len());
        assert!((loudness(&sound[30_000..66_000]) - 8_485.).abs() < 200., "{}", loudness(&sound[30_000..66_000]));
    }
}

#[test]
fn a_range_may_begin_and_end_in_any_part() {
    if !has_encoder() {
        return;
    }
    let shade = |value: u8| planes(ROUND, move |_, _| [value; 3]);
    let (dark, bright) = (shade(40), shade(210));
    let first = part(ROUND, 30, |index| if index < 15 { dark.clone() } else { bright.clone() });
    let second = part(ROUND, 30, |_| dark.clone());
    for (start, end, turns) in [(3, 10, [Some(2), None]), (3, 15, [Some(2), Some(7)]), (12, 19, [None; 2]), (0, 40, [Some(5), Some(10)])] {
        let film = run(&[&first.path, &second.path], start * SECOND / 10, end * SECOND / 10, false);
        let length = (end.min(20) - start) * SECOND / 10;
        assert_length(&film, length);
        let is_bright = |time: i64| corners(&film.0, time, 300, 300)[0][0] > 125;
        for (index, turn) in turns.into_iter().enumerate() {
            let Some(turn) = turn else { continue };
            let near = [turn * SECOND / 10 - 700_000, turn * SECOND / 10 + 700_000].map(is_bright);
            assert_eq!(near, [index == 1, index == 0], "{start}..{end} at {turn}");
        }
        if turns == [None; 2] {
            assert!(!is_bright(length / 2));
        }
    }
}

#[test]
fn a_silent_film_stays_silent() {
    if !has_encoder() {
        return;
    }
    let format = LoomMovieFormat { sound_rate: 0, ..ROUND };
    let picture = planes(format, quarters(format));
    let only = part(format, 30, |_| picture.clone());
    let film = run(&[&only.path], SECOND / 5, 4 * SECOND / 5, false);
    assert_length(&film, 3 * SECOND / 5);
    assert_eq!(clip(&film.0).EmbeddedAudioTracks().unwrap().Size().unwrap(), 0);
}

#[test]
fn what_cannot_be_joined_leaves_no_file() {
    if !has_encoder() {
        return;
    }
    let picture = planes(ROUND, quarters(ROUND));
    let only = part(ROUND, 60, |_| picture.clone());
    let missing = only.path.with_extension("missing.mp4");
    for (paths, start, end, stops) in [
        (vec![&missing], 0, i64::MAX, false),
        (vec![&only.path, &missing], 0, i64::MAX, false),
        (vec![&only.path], 5 * SECOND, 6 * SECOND, false),
        (vec![&only.path], SECOND, SECOND, false),
        (vec![&only.path], 0, i64::MAX, true),
    ] {
        let film = run(&paths, start, end, stops);
        assert_eq!(film.1, 0, "{paths:?} {start}..{end}");
        assert!(!film.0.exists());
    }
    assert!(only.path.exists());
    loom_movie_join_stop(u32::MAX);
}
