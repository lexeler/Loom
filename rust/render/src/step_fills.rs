#[path = "chart_steps.rs"]
mod chart_steps;
#[path = "code_fills.rs"]
mod code_fills;
#[path = "pie_labels.rs"]
mod pie_labels;
#[path = "time_fills.rs"]
mod time_fills;
use loom_runtime::{
    controls::step_slider::{self, Geometry, StepSlider},
    layout::{box_model::Size, style::flag, tree::bit},
};

use crate::{
    Frame, Kind,
    list::{BoxShape, Command, DisplayList, Error, MAX_COMMANDS, Quad, TextLine},
    runtime::{Snapshot, packed},
};
use loom_runtime::{display::Step, model::Value};

#[derive(Default)]
pub struct StepFills {
    commands: Vec<Command>,
    quads: Vec<Quad>,
    text: Vec<TextLine>,
    layers: Vec<crate::list::Layer>,
    paths: Vec<crate::list::Path>,
    shadows: Vec<crate::list::Shadow>,
    stops: Vec<crate::list::ColorStop>,
    verbs: Vec<u8>,
    coordinates: Vec<f32>,
}

pub struct Label {
    pub block: u32,
    pub width: f64,
    pub height: f64,
    pub ascent: f64,
}

impl StepFills {
    pub fn list(&self) -> DisplayList<'_> {
        DisplayList {
            commands: &self.commands,
            quads: &self.quads,
            text: &self.text,
            layers: &self.layers,
            paths: &self.paths,
            shadows: &self.shadows,
            stops: &self.stops,
            verbs: &self.verbs,
            coordinates: &self.coordinates,
            ..Default::default()
        }
    }

    fn pill(&mut self, frame: Frame, color: u32) {
        self.rect(frame, color, (frame.height / 2.) as f32);
    }

    fn rect(&mut self, frame: Frame, color: u32, radius: f32) {
        self.commands.push(Command::Quad(self.quads.len() as u32));
        self.quads.push(Quad {
            shape: BoxShape {
                frame,
                radii: [radius; 4],
                smooth: false,
            },
            color,
            ..Default::default()
        });
    }

    fn label(&mut self, label: Label, x: f64, y: f64, tint: u32) {
        self.commands.push(Command::Text(self.text.len() as u32));
        self.text.push(TextLine {
            block: label.block,
            line: 0,
            x: x as f32,
            baseline: (y + label.ascent) as f32,
            scale: 1.,
            opacity: 1.,
            tint: Some(tint),
        });
    }
    pub fn chart_error(frame: Frame, label: Label, tint: u32) -> Self {
        let mut drawing = Self::default();
        let width = (label.width + 2.).ceil().min(frame.width - 32.);
        let height = (label.height + 2.).ceil();
        let x = frame.x + ((frame.width - width) / 2.).floor() + 0.5;
        let y = frame.y + ((frame.height - height) / 2.).floor() + 0.5;
        drawing.label(label, x, y, tint);
        drawing
    }

    pub fn prepare(
        items: &mut Vec<(u32, Self)>,
        page: &Snapshot<'_, '_>,
        mut line: impl FnMut(&str, f32, f32) -> Result<Label, Error>,
    ) -> Result<(), Error> {
        items.clear();
        let Some(scene) = page.display.drawing() else {
            return Ok(());
        };
        let mut budget = MAX_COMMANDS;
        let values = page.session.values();
        for cmd in &scene.commands {
            let Step::Control {
                kind: kind @ (Kind::StepSlider | Kind::TimePicker),
                frame,
            } = cmd.step
            else {
                continue;
            };
            page.layout
                .layout
                .tree
                .nodes
                .get(cmd.element as usize)
                .ok_or(Error::Index)?;
            let item = page
                .session
                .instances()
                .get(cmd.instance as usize)
                .ok_or(Error::Index)?;
            let props = item
                .properties
                .slice(page.session.properties())
                .ok_or(Error::Index)?;
            let prop = |key| {
                props
                    .iter()
                    .rev()
                    .find(|p| p.key == key && p.action.is_none())
                    .map_or(Value::Null, |p| p.value)
            };
            if kind == Kind::TimePicker {
                let disabled = values.truth(prop(58)).map_err(|_| Error::Index)?;
                let clock = Self::time(page, prop(66), disabled, page.layout.time_field(cmd.instance), frame, &mut line)?;
                budget = budget.checked_sub(clock.commands.len()).ok_or(Error::Limit)?;
                items.push((cmd.instance, clock));
                continue;
            }
            let Value::List(range) = prop(65) else {
                continue;
            };
            let titles = values.list(range).map_err(|_| Error::Index)?;
            budget = budget.checked_sub(titles.len() + 2).ok_or(Error::Limit)?;
            let value = props
                .iter()
                .rev()
                .find(|p| matches!(p.key, 30 | 37) && p.action.is_none())
                .and_then(|p| values.double(p.value))
                .unwrap_or(0.);

            budget = budget
                .checked_sub(titles.len().saturating_mul(2) + 3)
                .ok_or(Error::Limit)?;
            items.push((
                cmd.instance,
                Self::steps(
                    page,
                    cmd.element,
                    frame,
                    prop(65),
                    prop(66),
                    prop(154),
                    value,
                    page.display.thumb(item.identity),
                    &mut line,
                )?,
            ));
        }
        Ok(())
    }
}
impl StepFills {
    pub(super) fn steps(
        page: &Snapshot<'_, '_>,
        element: u32,
        frame: Frame,
        choices: Value,
        markers: Value,
        off_tint: Value,
        value: f64,
        thumb: Option<f64>,
        line: &mut impl FnMut(&str, f32, f32) -> Result<Label, Error>,
    ) -> Result<Self, Error> {
        let mut drawing = Self::default();
        let values = page.session.values();
        let options = step_slider::options(values, choices).map_err(|_| Error::Index)?;
        let count = options.len();
        if count == 0 {
            return Ok(drawing);
        }
        let theme = &page.layout.theme;
        let paint = page.layout.paint(element);
        let accent = packed(theme.color(paint.tint, "accent"), 1.);
        let off = match off_tint {
            Value::String(id) => values
                .string(id)
                .ok()
                .and_then(|name| theme.resolve_color(name)),
            _ => None,
        };
        let gray = packed(off.unwrap_or_else(|| theme.token("secondary")), 1.);
        let text_ink = packed(theme.token("text"), 1.);
        let secondary = packed(theme.token("secondary"), 1.);
        let card = packed(theme.token("card"), 1.);
        let border = packed(theme.token("separator"), 1.);
        let layout = &page.layout.layout;
        let style = layout.tree.style(element);
        let titled = style.has(flag::TITLED);
        let mut marker_labels = Vec::new();
        let mut marker_widths = Vec::new();
        if let Some(sizes) = step_slider::markers(values, markers).map_err(|_| Error::Index)? {
            for size in sizes {
                let label = line("A", size as f32, 400.)?;
                marker_widths.push(label.width.ceil());
                marker_labels.push(label);
            }
        }
        let track = Geometry::new(
            Size {
                width: frame.width,
                height: frame.height,
            },
            count,
            style.padding,
            titled,
            &marker_widths,
            layout.scale,
        );
        let rtl = layout.tree.n(element).has(bit::RTL);
        let place = |r: Frame| Frame {
            x: frame.x
                + if rtl {
                    frame.width - r.x - r.width
                } else {
                    r.x
                },
            y: frame.y + r.y,
            ..r
        };
        let position = thumb.unwrap_or_else(|| StepSlider::index(value, count) as f64);
        let knob = track.thumb(position);
        let bar = track.line();
        let split = knob.x + knob.width * 0.5;
        drawing.rect(
            place(Frame {
                width: split - bar.x,
                ..bar
            }),
            accent,
            0.,
        );
        drawing.rect(
            place(Frame {
                x: split,
                width: bar.x + bar.width - split,
                ..bar
            }),
            gray,
            0.,
        );
        for i in track.marks() {
            drawing.rect(place(track.square(i)), card, 0.);
        }
        for i in track.marks() {
            drawing.pill(
                place(track.dot(i)),
                if i as f64 <= position + 0.001 {
                    accent
                } else {
                    gray
                },
            );
        }
        for (index, label) in marker_labels.into_iter().enumerate() {
            let size = Size {
                width: label.width.ceil(),
                height: label.height,
            };
            let target = place(track.marker(index, size));
            drawing.label(label, target.x, target.y, text_ink);
        }
        if titled && track.per > 0. {
            let mut next = 0;
            for (i, option) in options.enumerate() {
                if i < next && i + 1 != count {
                    continue;
                }
                let title = option.map_err(|_| Error::Index)?.title;
                if title == Value::Null {
                    continue;
                }
                let text = values.text(title).map_err(|_| Error::Index)?;
                if text.is_empty() {
                    continue;
                }
                next = i.saturating_add(track.stride());
                let label = line(&text, 12., 400.)?;
                let size = Size {
                    width: label.width.ceil(),
                    height: label.height,
                };
                let target = place(if count == 1 {
                    track.caption(size)
                } else {
                    track.title(i, size, None).0
                });
                drawing.label(label, target.x, target.y, secondary);
            }
        }
        drawing.pill(place(knob), 0xffffffff);
        if let Some(q) = drawing.quads.last_mut() {
            q.border = 0.5;
            q.border_color = border
        }
        Ok(drawing)
    }
}

#[test]
fn chart_error_centers_the_padded_line_on_half_points() {
    let frame = Frame { x: 34., y: 406., width: 412., height: 338. };
    let label = Label { block: 1, width: 245.25, height: 16., ascent: 12. };
    let drawn = StepFills::chart_error(frame, label, 0x8e8e93ff);
    assert_eq!(drawn.text.len(), 1);
    assert_eq!((drawn.text[0].x, drawn.text[0].baseline), (116.5, 578.5));
    assert_eq!(drawn.text[0].tint, Some(0x8e8e93ff));
}
