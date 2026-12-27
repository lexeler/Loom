use super::{Error, Frame, Label, Snapshot, StepFills, Value, packed};
use loom_runtime::controls::{
    Point,
    pickers::{TimeLayout, TimeValue},
};

fn digits(n: i64) -> String {
    if n < 10 {
        format!("0{n}")
    } else {
        n.to_string()
    }
}

impl StepFills {
    pub(super) fn time(
        page: &Snapshot<'_, '_>,
        markers: Value,
        disabled: bool,
        active: Option<usize>,
        frame: Frame,
        line: &mut impl FnMut(&str, f32, f32) -> Result<Label, Error>,
    ) -> Result<Self, Error> {
        let time = TimeValue::read(page.session.values(), markers).map_err(|_| Error::Index)?;
        let mut labels = Vec::with_capacity(3);
        let mut fields = Vec::with_capacity(3);
        for n in [Some(time.hours), Some(time.minutes), time.seconds]
            .into_iter()
            .flatten()
        {
            let label = line(&digits(n), 13., 400.)?;
            fields.push(Point {
                x: label.width.ceil() + 6.,
                y: label.height + 4.,
            });
            labels.push(label);
        }
        let colon = line(":", 13., 400.)?;
        let mut layout = TimeLayout::default();
        layout.update(
            Point {
                x: frame.width,
                y: frame.height,
            },
            &fields,
            Point {
                x: colon.width.ceil(),
                y: colon.height,
            },
        );
        let mut drawing = Self::default();
        let alpha = if disabled { 0.5 } else { 1. };
        let mut place = |label: Label, rect: Frame, token: &str| {
            let x = frame.x + rect.x + (rect.width - label.width) / 2.;
            let y = frame.y + rect.y + (rect.height - label.height) / 2.;
            if token == "accentText" {
                let field = Frame {
                    x: frame.x + rect.x,
                    y: frame.y + rect.y,
                    ..rect
                };
                drawing.rect(field, packed(page.layout.theme.token("accent"), alpha), 4.);
            }
            drawing.label(label, x, y, packed(page.layout.theme.token(token), 1.));
        };
        for (field, (label, rect)) in labels.into_iter().zip(layout.fields).enumerate() {
            place(
                label,
                rect,
                if active == Some(field) {
                    "accentText"
                } else {
                    "text"
                },
            );
        }
        place(colon, layout.separators[0], "secondary");
        if time.seconds.is_some() {
            place(line(":", 13., 400.)?, layout.separators[1], "secondary");
        }
        if disabled {
            for line in &mut drawing.text {
                line.opacity = alpha as f32;
            }
        }
        Ok(drawing)
    }
}

#[test]
fn clock_fields_keep_the_time_value_digit_format() {
    assert_eq!(digits(0), "00");
    assert_eq!(digits(9), "09");
    assert_eq!(digits(10), "10");
    assert_eq!(digits(-1), "0-1");
}
