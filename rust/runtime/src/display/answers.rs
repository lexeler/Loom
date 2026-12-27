use super::effects::{Fields, key as effect_key};
use super::motion::{FRAME, Stage};
use crate::builtins::color::Color;
use crate::layout::page::{PageLayout, input};
use crate::layout::tree::{Kind, NIL};
use crate::model::Value;
use crate::session::{EvaluatedProperty, Session};
use crate::values::Result;
use loom_motion::{PressFade, PressScale};

const PLAIN_PRESS_OPACITY: f64 = 0.6;

mod key {
    pub const DISABLED: u16 = 58;
    pub const PRESS_COLOR: u16 = 59;
    pub const PRESS_SCALE: u16 = 81;
    pub const HOVER_COLOR: u16 = 115;
    pub const PRESS_OPACITY: u16 = 116;
    pub const BUSY: u16 = 259;
    pub const RIPPLE: u16 = 288;
}

#[derive(Clone, Copy, Debug, PartialEq)]
struct Style {
    kind: Kind,
    is_blocked: bool,
    on_glass: bool,
    has_color: bool,
    scale: f64,
    opacity: f64,
}

impl Style {
    fn answers(&self) -> bool {
        !matches!(
            self.kind,
            Kind::Toggle | Kind::Slider | Kind::StepSlider | Kind::Segments | Kind::Chart | Kind::ChartPreview | Kind::ChartLegend
                | Kind::TextField | Kind::SearchField | Kind::TokenField | Kind::CodeField | Kind::KeyEntry
        )
    }

    fn scales(&self) -> bool {
        self.scale != 1.0 && !self.on_glass
    }

    fn pressed_scale(&self) -> Option<f64> {
        (self.answers() && !self.is_blocked && self.scales()).then_some(self.scale)
    }

    fn pressed_opacity(&self, still: bool) -> f64 {
        let dims = self.answers() && !self.scales() && !self.has_color && (still || !self.on_glass);
        if dims { self.opacity.min(1.0) } else { 1.0 }
    }
}

struct Scale {
    element: u32,
    change: PressScale,
    start: f64,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub(super) struct Look {
    pub dim: f64,
    pub scale: f64,
    pub wake: Option<f64>,
}

#[derive(Default)]
pub(crate) struct Answers {
    now: f64,
    press: Option<(u32, Style)>,
    down: Option<(u32, bool)>,
    fades: Vec<(u32, PressFade)>,
    scales: Vec<Scale>,
    pub is_due: bool,
    pub is_paused: bool,
}

impl Answers {
    pub fn moves(&self) -> bool {
        self.is_due || self.shows()
    }

    pub fn is_empty(&self) -> bool {
        self.press.is_none() && !self.moves()
    }

    pub fn shows(&self) -> bool {
        !self.fades.is_empty() || !self.scales.is_empty()
    }

    pub fn forget(&mut self, e: u32) {
        if self.is_empty() {
            return;
        }
        self.press = self.press.filter(|held| held.0 != e);
        self.down = self.down.filter(|held| held.0 != e);
        self.fades.retain(|fade| fade.0 != e);
        self.scales.retain(|scale| scale.element != e);
    }

    fn release(&mut self, time: f64) {
        if let Some((e, still)) = self.down.take() {
            self.resize(e, None, time, still);
        }
    }

    fn press(&mut self, next: Option<(u32, Style)>, time: f64, still: bool, scales: bool) {
        self.release(time);
        if let Some((e, scale)) = next.filter(|_| scales).and_then(|(e, style)| Some((e, style.pressed_scale()?))) {
            self.resize(e, Some(scale), time, still);
            self.down = Some((e, still));
        }
        (self.press, self.is_due) = (next, true);
    }

    fn resize(&mut self, element: u32, pressed: Option<f64>, time: f64, still: bool) {
        let old = self.scales.iter().position(|scale| scale.element == element).map(|at| self.scales.swap_remove(at));
        let current = old.as_ref().map(|old| old.change.value(time - old.start));
        let scale = pressed.unwrap_or_else(|| old.map_or(1.0, |old| old.change.to));
        if let Some(change) = PressScale::new(scale, pressed.is_some(), pressed.is_none(), current, still) {
            self.scales.push(Scale { element, change, start: time });
        }
    }

    fn follow(&mut self, stage: &Stage) {
        let time = stage.time;
        let held = self.press.map(|(e, style)| (e, style.pressed_opacity(stage.reduces_motion)));
        let turned = |fade: &PressFade, to| PressFade { from: fade.opacity(time, false), to, start: time };
        for (e, fade) in &mut self.fades {
            if fade.to < 1.0 && held.is_none_or(|held| held.0 != *e) {
                *fade = turned(fade, 1.0);
            }
        }
        self.fades.retain(|(_, fade)| fade.to != 1.0 || fade.is_running(time, false));
        if let Some((e, to)) = held {
            match self.fades.iter_mut().find(|fade| fade.0 == e) {
                Some((_, fade)) if fade.to != to => *fade = turned(fade, to),
                None if to != 1.0 => self.fades.push((e, PressFade { from: 1.0, to, start: time })),
                _ => {}
            }
        }
        self.scales.retain(|scale| scale.change.to != 1.0 || scale.change.is_moving(time - scale.start));
    }

    pub(super) fn look(&self, e: u32) -> Option<Look> {
        if !self.moves() {
            return None;
        }
        let time = self.now;
        let fade = self.fades.iter().find(|fade| fade.0 == e).map(|fade| fade.1);
        let scale = self.scales.iter().find(|scale| scale.element == e);
        if fade.is_none() && scale.is_none() {
            return None;
        }
        let runs = fade.is_some_and(|fade| fade.is_running(time, false))
            || scale.is_some_and(|scale| scale.change.is_moving(time - scale.start));
        Some(Look {
            dim: fade.map_or(1.0, |fade| fade.opacity(time, false)),
            scale: scale.map_or(1.0, |scale| scale.change.value(time - scale.start)),
            wake: runs.then_some(FRAME),
        })
    }
}

fn properties<'s>(session: &'s Session<'_>, instance: u32) -> &'s [EvaluatedProperty] {
    let item = session.instances().get(instance as usize);
    item.and_then(|item| item.properties.slice(session.properties())).unwrap_or_default()
}

fn glass_answers(session: &Session<'_>, instance: u32) -> Result<(bool, bool)> {
    let Some(backdrop) = properties(session, instance).iter().rfind(|prop| prop.key == effect_key::BACKDROP) else {
        return Ok((false, false));
    };
    let fields = Fields { values: session.values(), record: backdrop.value };
    let is_glass = fields.input("material")?.text() == Some("glass") && fields.input("interactive")?.truthy();
    Ok((is_glass, is_glass && fields.input("ancestorPress")?.truthy()))
}

fn is_busy(session: &Session<'_>, instance: u32) -> Result<bool> {
    let busy = properties(session, instance).iter().rfind(|prop| prop.key == key::BUSY);
    busy.map_or(Ok(false), |prop| session.values().truth(prop.value))
}

impl PageLayout {
    fn holds_pressed_glass(&self, session: &Session<'_>, e: u32) -> Result<bool> {
        for &child in self.layout.tree.children(e) {
            if glass_answers(session, self.instance_of(child))?.1
                || self.layout.tree.n(child).kind.transparent() && self.holds_pressed_glass(session, child)?
            {
                return Ok(true);
            }
        }
        Ok(false)
    }

    fn answer_style(&self, session: &Session<'_>, e: u32) -> Result<Style> {
        let mut style = Style {
            kind: self.layout.tree.n(e).kind,
            is_blocked: false,
            on_glass: self.holds_pressed_glass(session, e)?,
            has_color: false,
            scale: 1.0,
            opacity: PLAIN_PRESS_OPACITY,
        };
        let mut at = e;
        while at != NIL {
            let instance = self.instance_of(at);
            style.is_blocked |= is_busy(session, instance)?;
            style.on_glass |= glass_answers(session, instance)?.0;
            at = self.layout.tree.n(at).parent;
        }
        let values = session.values();
        for prop in properties(session, self.instance_of(e)) {
            let value = prop.value;
            let number = |plain: f64| -> Result<f64> { Ok(Some(input(values, value)?.finite()).filter(|n| !n.is_nan()).unwrap_or(plain)) };
            match prop.key {
                key::DISABLED => style.is_blocked |= values.truth(value)?,
                key::PRESS_COLOR | key::HOVER_COLOR | key::RIPPLE => {
                    style.has_color |= matches!(value, Value::String(id) if Color::parse(values.string(id)?).is_some());
                }
                key::PRESS_SCALE => style.scale = number(1.0)?,
                key::PRESS_OPACITY => style.opacity = number(PLAIN_PRESS_OPACITY)?,
                _ => {}
            }
        }
        Ok(style)
    }

    pub(crate) fn show_press(&mut self, session: &Session<'_>, e: Option<u32>, time: f64, still: bool, scales: bool) -> Result<()> {
        if self.answers.press.map(|held| held.0) != e {
            let next = e.map(|e| Ok((e, self.answer_style(session, e)?))).transpose()?;
            self.answers.press(next, time, still, scales);
        }
        Ok(())
    }

    pub(crate) fn follow_press(&mut self, session: &Session<'_>, time: f64) -> Result<()> {
        let Some((e, old)) = self.answers.press else { return Ok(()) };
        let style = self.answer_style(session, e)?;
        if style.is_blocked {
            self.answers.release(time);
        }
        if style != old {
            let is_held = style.kind != Kind::Button || !style.is_blocked;
            self.answers.press = is_held.then_some((e, style));
            self.answers.is_due = true;
        }
        Ok(())
    }

    pub(super) fn tick_answers(&mut self, stage: &Stage) -> bool {
        self.answers.now = stage.time;
        if !self.answers.is_paused && !self.answers.is_empty() {
            if std::mem::take(&mut self.answers.is_due) {
                let held = self.answers.press.iter().map(|held| held.0);
                for e in held.chain(self.answers.scales.iter().map(|scale| scale.element)) {
                    self.layout.tree.forget_reach(e);
                }
                self.passes += 1;
            }
            self.answers.follow(stage);
        }
        self.answers.moves()
    }
}
