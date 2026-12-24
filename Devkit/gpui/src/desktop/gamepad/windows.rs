use super::{Axis, Key, Pads};
use std::{collections::HashSet, sync::mpsc, time::Duration};
use windows::{
    Foundation::EventHandler,
    Gaming::Input::{Gamepad, GamepadButtons},
    core::Result,
};

const PAUSE: Duration = Duration::from_millis(8);
const BUTTONS: [(GamepadButtons, Key); 9] = [
    (GamepadButtons::DPadLeft, Key::Left),
    (GamepadButtons::DPadRight, Key::Right),
    (GamepadButtons::DPadUp, Key::Up),
    (GamepadButtons::DPadDown, Key::Down),
    (GamepadButtons::A, Key::Space),
    (GamepadButtons::B, Key::Escape),
    (GamepadButtons::X, Key::X),
    (GamepadButtons::Y, Key::Y),
    (GamepadButtons::Menu, Key::Enter),
];

pub fn run(pads: Pads<u32>) {
    if let Err(error) = listen(pads) {
        eprintln!("LoomDesktop: no gamepads: {error}");
    }
}

fn listen(mut pads: Pads<u32>) -> Result<()> {
    let (added, waits) = mpsc::channel();
    Gamepad::GamepadAdded(&EventHandler::new(move |_, _| {
        let _ = added.send(());
        Ok(())
    }))?;
    let mut known = HashSet::new();
    loop {
        let found: Vec<_> = Gamepad::Gamepads()?.into_iter().zip(0..).collect();
        let present: HashSet<u32> = found.iter().map(|(_, id)| *id).collect();
        for gone in known.difference(&present) {
            pads.remove(gone);
        }
        known = present;
        for (gamepad, id) in found {
            let Ok(now) = gamepad.GetCurrentReading() else {
                pads.remove(&id);
                continue;
            };
            pads.change(id, |pad| {
                for (button, key) in BUTTONS {
                    pad.button(key, now.Buttons.contains(button));
                }
                pad.stick(Axis::Across, now.LeftThumbstickX as f32);
                pad.stick(Axis::Down, -now.LeftThumbstickY as f32);
            });
        }
        if known.is_empty() {
            let _ = waits.recv();
        } else {
            std::thread::sleep(PAUSE);
        }
    }
}
