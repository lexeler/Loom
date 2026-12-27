use super::frame::Writer;
use loom_runtime::{controls::held_keys::HeldKeys, page::Snapshot, session::Input};

#[derive(Default)]
pub(super) struct Keys(HeldKeys);

impl Keys {
    pub(super) fn command(
        &mut self,
        page: Snapshot<'_, '_>,
        method: &str,
        args: &[Input<'_>],
    ) -> Option<Vec<u8>> {
        let mut writer = Writer(Vec::new());
        let two = method.starts_with("p2d.");
        let drive = |keys: &Self| {
            two && page
                .display
                .drawing()
                .is_some_and(|s| s.physics_keys(&keys.0.names()))
        };
        match args {
            [] => {
                let names = self.0.names();
                writer.byte(6)?;
                writer.count(names.len())?;
                for name in names {
                    writer.byte(5)?;
                    writer.string(&name)?;
                }
            }
            [
                Input::Int(code),
                Input::Text(name),
                Input::Bool(again),
                Input::Bool(hears),
            ] => {
                let code = u16::try_from(*code).ok()?;
                let taken = if *again {
                    self.0.taken(code)
                } else {
                    self.0.press(code, name, *hears)?;
                    let drives = drive(self) && *name != "escape";
                    if drives {
                        self.0.set_taken(code, true);
                    }
                    drives
                };
                writer.byte(if taken { 2 } else { 1 })?;
            }
            [Input::Int(code), Input::Bool(false)] => {
                self.0.set_taken(u16::try_from(*code).ok()?, false);
                writer.byte(0)?;
            }
            [Input::Int(code)] => {
                let released = self.0.release(u16::try_from(*code).ok()?);
                drive(self);
                if let Some(name) = released {
                    writer.byte(5)?;
                    writer.string(&name)?;
                } else {
                    writer.byte(0)?;
                }
            }
            _ => return None,
        }
        Some(writer.0)
    }
}
