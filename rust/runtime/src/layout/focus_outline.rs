use super::{page::PageLayout, style::flag, tree::Kind as Element};
use crate::controls::{
    field::TextEdit,
    field_display::{ActiveField, Blink, FieldUpdate},
    pickers::{TimeKey, TimePicker, TimeValue, time_key_name},
};
use crate::{
    controls::{focus::Ring, page::ControlPage, widgets::Kind},
    display::{Command, FRAME, Scene, Shell, Step, Stroke},
    identity::InstanceId,
    model::Value,
    session::Session,
    values::Result,
};

pub const SEARCH_SLIDE: f64 = 0.2;

#[derive(PartialEq)]
pub(crate) enum FocusOutline {
    Ring {
        instance: u32,
        element: u32,
        ring: Ring,
    },
    Field {
        instance: u32,
        active: Box<ActiveField>,
    },
    Time {
        instance: u32,
        identity: InstanceId,
        entry: TimePicker,
    },
    Code {
        instance: u32,
        identity: InstanceId,
        text: String,
        caret: usize,
    },
}

impl PageLayout {
    pub fn focus_outline(
        &mut self,
        session: &Session<'_>,
        focus: Option<u32>,
        controls: &mut ControlPage,
    ) -> Result<()> {
        self.focus_outline_at(session, focus, controls, 0., None, None)
    }

    pub fn focus_outline_in_window(
        &mut self,
        session: &Session<'_>,
        focus: Option<u32>,
        controls: &mut ControlPage,
        key_window: bool,
    ) -> Result<()> {
        self.focus_outline_at(session, focus, controls, 0., None, Some(key_window))
    }

    pub fn field_time(&self) -> Option<f64> {
        self.movers.time
    }

    pub fn is_still(&self) -> bool {
        self.movers.is_calm
    }

    pub fn active_field(&self, index: u32) -> Option<&ActiveField> {
        match self.outline.as_ref()? {
            FocusOutline::Field { instance, active } if *instance == index => Some(active),
            _ => None,
        }
    }

    pub fn time_field(&self, index: u32) -> Option<usize> {
        match self.outline.as_ref()? {
            FocusOutline::Time { instance, entry, .. } if *instance == index => entry.focused,
            _ => None,
        }
    }

    pub fn active_code(&self, index: u32) -> Option<(&str, usize)> {
        match self.outline.as_ref()? {
            FocusOutline::Code { instance, text, caret, .. } if *instance == index => Some((text, *caret)),
            _ => None,
        }
    }

    pub fn closes_field(&self, controls: &ControlPage, instance: u32) -> bool {
        controls.targets().get(instance as usize).is_some_and(|target| target.control.disabled)
            && self.element(instance as usize).is_some_and(|e| {
                matches!(
                    self.layout.tree.n(e).kind,
                    Element::TextField | Element::SearchField | Element::TokenField | Element::TimePicker
                )
            })
    }

    pub fn move_time_field(&mut self, key: &str, busy: bool, enabled: bool) -> bool {
        let moved = match (&mut self.outline, time_key_name(key, false, busy, enabled)) {
            (Some(FocusOutline::Time { entry, .. }), TimeKey::Move(right)) => {
                entry.select(entry.neighbor(right))
            }
            _ => false,
        };
        if moved {
            self.redraw();
        }
        moved
    }
    pub fn search_is_open(&self, instance: u32, identity: InstanceId) -> bool {
        self.active_field(instance).is_some() || self.open_searches.contains(&identity)
    }

    pub fn search_is_loading(&self, e: u32) -> bool {
        self.effects.get(&e).is_some_and(|effects| effects.loading)
            && !self.layout.tree.style(e).has(flag::BARE_SEARCH)
            && self.instance(e).is_some_and(|index| self.search_is_open(index, self.identity(e)))
    }

    fn follow_searches(&mut self, session: &Session<'_>, focus: Option<u32>) -> Result<()> {
        let focused = focus.and_then(|index| session.instances().get(index as usize)).map(|node| node.identity);
        let left = match &self.outline {
            Some(FocusOutline::Field { active, .. }) if focused != Some(active.identity) => Some(active.identity),
            _ => None,
        };
        if left.is_none() && self.open_searches.is_empty() {
            return Ok(());
        }
        let mut open = Vec::new();
        for id in self.open_searches.iter().copied().chain(left.filter(|id| !self.open_searches.contains(id))) {
            if let Some(e) = self.live(id)
                && focused != Some(id)
                && self.layout.tree.n(e).kind == Element::SearchField
                && !self.is_hidden(e)
                && let Some(instance) = self.instance(e)
                && !self.content(session, instance)?.0.is_empty()
            {
                open.push(id);
            }
        }
        if open != self.open_searches {
            self.open_searches = open;
            self.redraw();
        }
        Ok(())
    }

    pub(crate) fn outlined_at(&mut self, now: f64, revision: u64) {
        let (at, before_step, latest) = self.outlined;
        let known = if at == now { before_step } else { latest };
        self.outlined = (now, if latest == 0 { revision } else { known }, revision);
    }

    fn search_opens(&self) -> (Option<InstanceId>, Vec<InstanceId>) {
        let active = match &self.outline {
            Some(FocusOutline::Field { active, .. }) => Some(active.identity),
            _ => None,
        };
        (active, self.open_searches.clone())
    }

    pub(crate) fn focus_outline_at(
        &mut self,
        session: &Session<'_>,
        focus: Option<u32>,
        controls: &mut ControlPage,
        time: f64,
        update: Option<FieldUpdate<'_>>,
        window: Option<bool>,
    ) -> Result<()> {
        if focus.is_none() && self.outline.is_none() && self.open_searches.is_empty() && self.search_turns.is_empty() {
            return self.move_focus_outline(session, focus, controls, time, update, window);
        }
        self.search_turns.retain(|&(_, start)| time < start + SEARCH_SLIDE);
        let before = self.search_opens();
        self.move_focus_outline(session, focus, controls, time, update, window)?;
        let after = self.search_opens();
        let (at, before_step, latest) = self.outlined;
        let same_data = session.revision() == if at == time { before_step } else { latest };
        if before == after || self.native_loops {
            return Ok(());
        }
        let holds = |all: &(Option<InstanceId>, Vec<InstanceId>), id| all.0 == Some(id) || all.1.contains(&id);
        for id in [&before, &after].into_iter().flat_map(|all| all.0.iter().chain(&all.1).copied()) {
            let Some(e) = self.live(id).filter(|&e| {
                self.layout.tree.n(e).kind == Element::SearchField && !self.layout.tree.style(e).has(flag::BARE_SEARCH)
            }) else {
                continue;
            };
            let moves = !same_data || match self.instance(e) {
                Some(instance) => self.content(session, instance)?.0.is_empty(),
                None => false,
            };
            if moves && holds(&before, id) != holds(&after, id) {
                self.search_turns.retain(|turn| turn.0 != id);
                self.search_turns.push((id, time));
            }
        }
        Ok(())
    }

    fn move_focus_outline(
        &mut self,
        session: &Session<'_>,
        focus: Option<u32>,
        controls: &mut ControlPage,
        time: f64,
        update: Option<FieldUpdate<'_>>,
        window: Option<bool>,
    ) -> Result<()> {
        self.follow_searches(session, focus)?;
        let mut next = None;
        if let Some(instance) = focus
            && let Some(element) = self.element(instance as usize)
        {
            controls.sync(session, self)?;
            if let Some(scene) = controls.scene()
                && let Some(target) = scene.targets.get(instance as usize)
                && !target.control.disabled
            {
                if target.control.kind == Kind::Field {
                    return self.focus_field(session, instance, time, update, window);
                }
                if let Some(ring) = scene.ring(instance, self.paint(element).radius, |id| {
                    scene.placed_focus_frame(id, true)
                }) {
                    next = Some(FocusOutline::Ring {
                        instance,
                        element,
                        ring,
                    });
                }
            }
        }
        self.set_outline(next);
        Ok(())
    }

    fn focus_field(
        &mut self,
        session: &Session<'_>,
        instance: u32,
        time: f64,
        update: Option<FieldUpdate<'_>>,
        window: Option<bool>,
    ) -> Result<()> {
        let node = &session.instances()[instance as usize];
        let props = node
            .properties
            .slice(session.properties())
            .ok_or(crate::values::Error::InvalidReference)?;
        if Element::from_code(node.kind) == Some(Element::TimePicker) {
            let identity = node.identity;
            let mut entry = match &self.outline {
                Some(FocusOutline::Time { identity: held, entry, .. }) if *held == identity => *entry,
                _ => TimePicker::default(),
            };
            let markers = props.iter().rev().find(|p| p.key == 66 && p.action.is_none());
            entry.show(TimeValue::read(session.values(), markers.map_or(Value::Null, |p| p.value))?);
            if entry.focused.is_none() {
                entry.begin(None);
            }
            self.set_outline(Some(FocusOutline::Time { instance, identity, entry }));
            return Ok(());
        }
        let values = session.values();
        if Element::from_code(node.kind) == Some(Element::CodeField) {
            let identity = node.identity;
            let secret = props.iter().any(|p| p.action.is_none() && p.key == 241 && values.truth(p.value).unwrap_or(true));
            let update = update.filter(|u| u.identity == identity);
            let old = match self.outline.as_ref() {
                Some(FocusOutline::Code { identity: old_id, text, caret, .. }) if *old_id == identity => Some((text.as_str(), *caret)),
                _ => None,
            };
            let text = if let Some(u) = update {
                u.edit.committed_text().to_owned()
            } else if secret && let Some((old_text, _)) = old {
                old_text.to_owned()
            } else {
                self.content(session, instance)?.0
            };
            let caret = if let Some(u) = update {
                u.edit.selection().start
            } else if let Some((old_text, old_caret)) = old && old_text == text {
                old_caret
            } else {
                text.encode_utf16().count()
            };
            if self.active_code(instance).is_some_and(|(t, c)| t == text && c == caret) {
                return Ok(());
            }
            self.set_outline(Some(FocusOutline::Code { instance, identity, text, caret }));
            return Ok(());
        }
        if !matches!(
            Element::from_code(node.kind),
            Some(Element::TextField | Element::SearchField | Element::TokenField)
        ) || props.iter().any(|p| {
            p.action.is_none()
                && matches!(p.key, 63 | 241 | 244)
                && values.truth(p.value).unwrap_or(true)
        }) {
            self.set_outline(None);
            return Ok(());
        }
        let text = self.content(session, instance)?.0;
        let identity = node.identity;
        let old = match self.outline.as_ref() {
            Some(FocusOutline::Field { active, .. }) if active.identity == identity => Some(active),
            _ => None,
        };
        let update = update.filter(|u| u.identity == identity);
        let key_window = window.unwrap_or_else(|| update.map_or_else(|| old.is_none_or(|f| f.key_window), |u| u.key_window));
        let source = update.filter(|u| u.edit.committed_text() == text);
        let edit = if let Some(source) = source {
            source.edit.for_display()
        } else if let Some(previous) = old.filter(|f| f.edit.committed_text() == text) {
            previous.edit.for_display()
        } else {
            let multiline = props
                .iter()
                .any(|p| p.key == 27 && values.integer(p.value).unwrap_or(1) > 1);
            TextEdit::new(&text, 0, multiline)
        };
        let mut blink = Blink::new(time);
        if let Some(old) = old.filter(|old| old.edit == edit && old.key_window == key_window) {
            blink = old.blink;
        }
        let string = |key| {
            props.iter().rev().find_map(|p| match p.value {
                Value::String(id) if p.key == key && p.action.is_none() => {
                    values.string(id).ok()
                }
                _ => None,
            })
        };
        let prefix = if Element::from_code(node.kind) == Some(Element::TextField) {
            crate::controls::field_label::affix(string(166).unwrap_or(""), edit.multiline).len()
        } else {
            0
        };
        let caret = string(285).and_then(|name| self.theme.resolve_color(name));
        if self.active_field(instance).is_some_and(|f| {
            f.identity == identity
                && f.edit == edit
                && f.key_window == key_window
                && f.prefix == prefix
                && f.caret == caret
        }) {
            return Ok(());
        }
        self.set_outline(Some(FocusOutline::Field {
            instance,
            active: Box::new(ActiveField {
                identity,
                edit,
                key_window,
                blink,
                prefix,
                caret,
            }),
        }));
        Ok(())
    }

    pub(crate) fn draw_outline(&self, scene: &mut Scene) {
        if !self.search_turns.is_empty() && !self.movers.is_calm {
            scene.wake = Some(scene.wake.map_or(FRAME, |wake| wake.min(FRAME)));
        }
        if scene.focused_field_seen
            && let Some(FocusOutline::Field { active, .. }) = &self.outline
            && let Some(now) = self.movers.time
            && let Some(delay) = active.wake(now)
        {
            scene.wake = Some(scene.wake.map_or(delay, |wake| wake.min(delay)));
        }
        let Some(&FocusOutline::Ring {
            instance,
            element,
            ring,
        }) = self.outline.as_ref()
        else {
            return;
        };
        let frame = ring.frame;
        let radius = ring.radius.min(frame.width.min(frame.height) * 0.5);
        let mut color = self.theme.token("accent");
        color[3] *= 0.6;
        let shell = Shell {
            frame,
            radii: [radius; 4],
            smooth: false,
        };
        let stroke = Stroke {
            width: 2.,
            color,
            dash: Default::default(),
            phase: 0.,
            trim: None,
            cap: Default::default(),
            join: Default::default(),
        };
        scene.commands.push(Command {
            element,
            instance,
            step: Step::Border { shell, stroke },
        });
        scene.front += 1;
    }
}
