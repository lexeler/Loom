use super::{Point, swift_max, swift_min};
use crate::{identity::InstanceId, layout::box_model::Size, model::Frame};

pub const DELAY: f64 = 1.0;
pub const DURATION: f64 = 10.0;
pub const DEBOUNCE_INTERVAL: f64 = 0.15;
pub const WAIT_EPSILON: f64 = 0.005;

pub fn tooltip_frame(text: Size, at: Point, bounds: Size) -> Frame {
    let width = text.width.ceil() + 16.;
    let height = text.height.ceil() + 8.;
    let below = at.y + 20.;
    let y = if below + height <= bounds.height - 4. {
        below
    } else {
        swift_max(4., at.y - height - 6.)
    };
    let x = swift_max(4., swift_min(at.x, bounds.width - width - 4.));
    Frame {
        x,
        y,
        width,
        height,
    }
}

pub fn should_reschedule(wait: f64) -> bool {
    wait > WAIT_EPSILON
}

pub fn is_visible_on_screen(rect: Frame) -> bool {
    rect.width.is_finite() && rect.height.is_finite() && rect.width > 0. && rect.height > 0.
}

#[derive(Clone, Debug, PartialEq)]
pub struct TooltipRegion {
    pub rect: Frame,
    pub text: String,
}

impl TooltipRegion {
    pub fn unchanged(found: &[Self], registered: &[Frame]) -> usize {
        let mut count = 0;
        while count < found.len() && count < registered.len() && found[count].rect == registered[count]
        {
            count += 1;
        }
        count
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct ShownTooltip<'a> {
    pub text: &'a str,
    pub at: Point,
}

#[derive(Default, Clone, Debug)]
pub struct TooltipState {
    target: Option<InstanceId>,
    point: Option<Point>,
    place: Option<Frame>,
    due: Option<f64>,
    shown: bool,
}

impl TooltipState {
    pub fn is_shown(&self) -> bool {
        self.shown
    }

    pub fn is_aimed(&self) -> bool {
        self.target.is_some()
    }

    pub fn next_due(&self) -> Option<f64> {
        self.due
    }

    pub fn aim(&mut self, target: Option<(InstanceId, Frame)>, point: Option<Point>, now: f64) {
        let id = target.map(|t| t.0);
        if id == self.target && point == self.point {
            return;
        }
        let same = id.is_some() && id == self.target;
        let frame = target.map(|t| t.1);
        if same && self.shown && frame == self.place {
            return;
        }
        self.point = point;
        if same && self.due.is_none() {
            return;
        }
        let ready = self.shown;
        self.dismiss();
        self.target = id;
        let Some(frame) = frame else {
            return;
        };
        if ready {
            self.show(frame, now);
        } else {
            self.due = Some(now + DELAY);
        }
    }

    pub fn exit(&mut self) {
        self.aim(None, None, 0.);
    }

    pub fn dismiss(&mut self) {
        self.due = None;
        self.shown = false;
    }

    pub fn advance(&mut self, now: f64, current_frame: impl FnOnce(InstanceId) -> Option<Frame>) {
        let Some(deadline) = self.due else {
            return;
        };
        if now < deadline {
            return;
        }
        if self.shown {
            self.dismiss();
            return;
        }
        let Some(id) = self.target else {
            self.dismiss();
            return;
        };
        if let Some(frame) = current_frame(id) {
            self.show(frame, now);
        } else {
            self.dismiss();
        }
    }

    pub fn current<'a>(
        &self,
        resolve: impl FnOnce(InstanceId) -> Option<(&'a str, Frame)>,
    ) -> Option<ShownTooltip<'a>> {
        if !self.shown {
            return None;
        }
        let id = self.target?;
        let at = self.point?;
        let (text, frame) = resolve(id)?;
        if Some(frame) != self.place || text.is_empty() {
            return None;
        }
        Some(ShownTooltip { text, at })
    }

    fn show(&mut self, frame: Frame, now: f64) {
        self.place = Some(frame);
        self.shown = true;
        self.due = Some(now + DURATION);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn rect(x: f64, y: f64, w: f64, h: f64) -> Frame {
        Frame {
            x,
            y,
            width: w,
            height: h,
        }
    }

    #[test]
    fn tooltip_frame_stays_inside_bounds() {
        let text = Size {
            width: 80.,
            height: 12.,
        };
        let bounds = Size {
            width: 200.,
            height: 200.,
        };
        assert_eq!(
            tooltip_frame(
                text,
                Point { x: 10., y: 10. },
                bounds
            ),
            rect(10., 30., 96., 20.)
        );
        assert_eq!(
            tooltip_frame(
                text,
                Point { x: 190., y: 190. },
                bounds
            ),
            rect(100., 164., 96., 20.)
        );
    }

    #[test]
    fn unchanged_prefix_stops_at_first_moved_region() {
        let a = rect(0., 0., 10., 10.);
        let b = rect(0., 10., 10., 10.);
        let c = rect(0., 20., 10., 10.);
        let wrap = |list: &[Frame]| {
            list.iter()
                .map(|&r| TooltipRegion {
                    rect: r,
                    text: String::from("new"),
                })
                .collect::<Vec<_>>()
        };
        assert_eq!(TooltipRegion::unchanged(&wrap(&[a, b, c]), &[a, b, c]), 3);
        assert_eq!(TooltipRegion::unchanged(&wrap(&[a, c, b]), &[a, b, c]), 1);
        assert_eq!(TooltipRegion::unchanged(&wrap(&[a]), &[a, b]), 1);
        assert_eq!(TooltipRegion::unchanged(&wrap(&[a, b]), &[]), 0);
        assert_eq!(TooltipRegion::unchanged(&[], &[a]), 0);
    }

    #[test]
    fn tooltip_state_timing_switch_move_and_suppress() {
        let first = InstanceId(1);
        let second = InstanceId(2);
        let f1 = rect(0., 0., 200., 50.);
        let f1_moved = rect(0., 100., 200., 50.);
        let f2 = rect(0., 50., 200., 50.);

        let mut s = TooltipState::default();
        s.aim(Some((first, f1)), Some(Point { x: 20., y: 20. }), 0.);
        assert_eq!(s.next_due(), Some(1.0));
        s.advance(0.8, |_| Some(f1));
        assert!(!s.is_shown());

        s.aim(Some((first, f1)), Some(Point { x: 22., y: 20. }), 0.9);
        assert_eq!(s.next_due(), Some(1.9));
        s.advance(1.5, |_| Some(f1));
        assert!(!s.is_shown());

        s.advance(1.9, |_| Some(f1));
        assert_eq!(
            s.current(|_| Some(("First", f1))),
            Some(ShownTooltip {
                text: "First",
                at: Point { x: 22., y: 20. }
            })
        );

        s.aim(Some((first, f1)), Some(Point { x: 150., y: 40. }), 2.0);
        assert_eq!(
            s.current(|_| Some(("First", f1))),
            Some(ShownTooltip {
                text: "First",
                at: Point { x: 22., y: 20. }
            })
        );

        s.aim(Some((second, f2)), Some(Point { x: 20., y: 70. }), 2.1);
        assert_eq!(
            s.current(|_| Some(("Second", f2))),
            Some(ShownTooltip {
                text: "Second",
                at: Point { x: 20., y: 70. }
            })
        );

        s.dismiss();
        assert!(!s.is_shown());
        s.aim(Some((second, f2)), Some(Point { x: 25., y: 70. }), 3.0);
        s.advance(5.0, |_| Some(f2));
        assert!(!s.is_shown());

        s.exit();
        s.aim(Some((first, f1)), Some(Point { x: 20., y: 20. }), 5.0);
        s.advance(6.1, |_| Some(f1));
        assert!(s.is_shown());
        assert_eq!(s.current(|_| Some(("First", f1_moved))), None);

        s.advance(16.2, |_| Some(f1));
        assert!(!s.is_shown());
    }
}
