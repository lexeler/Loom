use super::{Axis, Key, Pad, Pads};
use evdev::{AbsInfo, AbsoluteAxisCode, Device, EventSummary, InputEvent, KeyCode};
use rustix::{
    event::{PollFd, PollFlags, poll},
    fs::inotify,
    io::Errno,
};
use std::{collections::HashMap, ffi::OsString, fs, io, os::fd::AsFd};

const FOLDER: &str = "/dev/input";

struct Opened {
    device: Device,
    ranges: Ranges,
}

type Ranges = HashMap<AbsoluteAxisCode, (i32, i32)>;

pub fn run(pads: Pads<OsString>) {
    if let Err(error) = listen(pads) {
        eprintln!("LoomDesktop: no gamepads: {error}");
    }
}

fn listen(mut pads: Pads<OsString>) -> io::Result<()> {
    let watch = inotify::init(inotify::CreateFlags::CLOEXEC | inotify::CreateFlags::NONBLOCK)?;
    inotify::add_watch(&watch, FOLDER, inotify::WatchFlags::CREATE | inotify::WatchFlags::ATTRIB)?;
    let mut opened = HashMap::new();
    find(&mut opened)?;
    loop {
        let (is_new, ready) = wait(&watch, &opened)?;
        for name in ready {
            let Some(pad) = opened.get_mut(&name) else { continue };
            let events: io::Result<Vec<_>> = pad.device.fetch_events().map(Iterator::collect);
            match events {
                Ok(events) => {
                    for event in events {
                        pads.change(name.clone(), |state| read(event, &pad.ranges, state));
                    }
                }
                Err(error) if matches!(error.kind(), io::ErrorKind::WouldBlock | io::ErrorKind::Interrupted) => {}
                Err(_) => {
                    opened.remove(&name);
                    pads.remove(&name);
                }
            }
        }
        if is_new {
            let mut buffer = [0; 4096];
            while rustix::io::read(&watch, &mut buffer).is_ok_and(|size| size > 0) {}
            find(&mut opened)?;
        }
    }
}

fn wait(watch: &impl AsFd, opened: &HashMap<OsString, Opened>) -> io::Result<(bool, Vec<OsString>)> {
    let names: Vec<_> = opened.keys().collect();
    let mut waiting = vec![PollFd::new(watch, PollFlags::IN)];
    waiting.extend(names.iter().map(|name| PollFd::new(&opened[*name].device, PollFlags::IN)));
    match poll(&mut waiting, None) {
        Ok(_) | Err(Errno::INTR) => {}
        Err(error) => return Err(error.into()),
    }
    let is_ready = |fd: &PollFd| !fd.revents().is_empty();
    let ready = names.into_iter().zip(&waiting[1..]).filter(|(_, fd)| is_ready(fd)).map(|(name, _)| name.clone()).collect();
    Ok((is_ready(&waiting[0]), ready))
}

fn find(opened: &mut HashMap<OsString, Opened>) -> io::Result<()> {
    for entry in fs::read_dir(FOLDER)?.flatten() {
        let name = entry.file_name();
        if name.as_encoded_bytes().starts_with(b"event")
            && !opened.contains_key(&name)
            && let Some(pad) = open(&entry.path())
        {
            opened.insert(name, pad);
        }
    }
    Ok(())
}

fn open(path: &std::path::Path) -> Option<Opened> {
    let device = Device::open(path).ok()?;
    if !device.supported_keys()?.contains(KeyCode::BTN_SOUTH) {
        return None;
    }
    device.set_nonblocking(true).ok()?;
    let range = |(axis, info): (_, AbsInfo)| (axis, (info.minimum(), info.maximum()));
    let ranges = device.get_absinfo().map(|axes| axes.map(range).collect()).unwrap_or_default();
    Some(Opened { device, ranges })
}

fn read(event: InputEvent, ranges: &Ranges, pad: &mut Pad) {
    match event.destructure() {
        EventSummary::Key(_, code, value) => {
            if let Some(key) = key(code) {
                pad.button(key, value != 0);
            }
        }
        EventSummary::AbsoluteAxis(_, axis, value) => {
            let value = ranges.get(&axis).map_or(0., |range| share(value, *range));
            match axis {
                AbsoluteAxisCode::ABS_X => pad.stick(Axis::Across, value),
                AbsoluteAxisCode::ABS_Y => pad.stick(Axis::Down, value),
                AbsoluteAxisCode::ABS_HAT0X => pad.cross(Axis::Across, value),
                AbsoluteAxisCode::ABS_HAT0Y => pad.cross(Axis::Down, value),
                _ => {}
            }
        }
        _ => {}
    }
}

fn key(code: KeyCode) -> Option<Key> {
    Some(match code {
        KeyCode::BTN_DPAD_LEFT => Key::Left,
        KeyCode::BTN_DPAD_RIGHT => Key::Right,
        KeyCode::BTN_DPAD_UP => Key::Up,
        KeyCode::BTN_DPAD_DOWN => Key::Down,
        KeyCode::BTN_SOUTH => Key::Space,
        KeyCode::BTN_EAST => Key::Escape,
        KeyCode::BTN_NORTH => Key::X,
        KeyCode::BTN_WEST => Key::Y,
        KeyCode::BTN_START => Key::Enter,
        _ => return None,
    })
}

fn share(value: i32, (low, high): (i32, i32)) -> f32 {
    if high <= low {
        return 0.;
    }
    let (value, low, high) = (f64::from(value), f64::from(low), f64::from(high));
    (((value - low) / (high - low)).clamp(0., 1.) * 2. - 1.) as f32
}

#[cfg(test)]
mod tests {
    use super::*;
    use evdev::EventType;

    #[test]
    fn events_of_the_kernel_move_a_pad() {
        let ranges = Ranges::from([
            (AbsoluteAxisCode::ABS_X, (-32768, 32767)),
            (AbsoluteAxisCode::ABS_Y, (0, 255)),
            (AbsoluteAxisCode::ABS_HAT0X, (-1, 1)),
        ]);
        let mut pad = Pad::default();
        let mut held = |kind: EventType, code: u16, value| {
            read(InputEvent::new(kind.0, code, value), &ranges, &mut pad);
            (pad.buttons, pad.cross, pad.stick)
        };
        let bit = |key: Key| 1 << key as u16;
        let (key, axis) = (EventType::KEY, EventType::ABSOLUTE);
        assert_eq!(held(key, KeyCode::BTN_SOUTH.0, 1), (bit(Key::Space), 0, 0));
        assert_eq!(held(key, KeyCode::BTN_SOUTH.0, 0), (0, 0, 0));
        assert_eq!(held(axis, AbsoluteAxisCode::ABS_HAT0X.0, -1), (0, bit(Key::Left), 0));
        assert_eq!(held(axis, AbsoluteAxisCode::ABS_HAT0X.0, 0), (0, 0, 0));
        assert_eq!(held(axis, AbsoluteAxisCode::ABS_X.0, 32767), (0, 0, bit(Key::Right)));
        assert_eq!(held(axis, AbsoluteAxisCode::ABS_X.0, 0), (0, 0, 0));
        assert_eq!(held(axis, AbsoluteAxisCode::ABS_Y.0, 0), (0, 0, bit(Key::Up)));
        assert_eq!(held(axis, AbsoluteAxisCode::ABS_Y.0, 128), (0, 0, 0));
        assert_eq!(held(axis, AbsoluteAxisCode::ABS_RX.0, 9), (0, 0, 0));
    }

    #[test]
    fn a_range_that_makes_no_sense_is_the_middle() {
        assert_eq!(share(5, (0, 0)), 0.);
        assert_eq!(share(5, (9, -9)), 0.);
        assert_eq!((share(i32::MAX, (0, 255)), share(i32::MIN, (i32::MIN, i32::MAX))), (1., -1.));
    }
}
