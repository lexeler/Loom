use super::{
    Point,
    swipe_wheel::EventPhase,
    wheel::{Axis, WheelAxis},
};
use crate::identity::InstanceId;

#[derive(Clone, Copy, Debug, Default)]
pub struct WheelEvent {
    pub token: u64,
    pub phase: EventPhase,
    pub momentum: EventPhase,
    pub delta: Point,
    pub shift: bool,
}

#[derive(Default)]
pub struct SegmentsWheel {
    pub target: Option<InstanceId>,
    axis: WheelAxis,
    held: Vec<u64>,
}

#[derive(Debug, PartialEq)]
pub enum Route<'a> {
    Consumed,
    Pass(&'a [u64]),
}

impl SegmentsWheel {
    pub fn needs_target(&self, phase: EventPhase, momentum: EventPhase) -> bool {
        (phase.0 == 0 && momentum.0 == 0) || self.starts(phase)
    }
    fn starts(&self, phase: EventPhase) -> bool {
        let began = phase.0 & EventPhase::BEGAN.0 != 0;
        (began || phase.0 & EventPhase::MAY_BEGIN.0 != 0)
            && !(began && self.axis.axis.is_none() && self.target.is_some())
    }
    pub fn held(&self) -> &[u64] {
        &self.held
    }
    pub fn forget(&mut self, id: InstanceId) {
        if self.target == Some(id) {
            self.target = None;
            self.held.clear();
        }
    }
    pub fn route(
        &mut self,
        event: WheelEvent,
        find: impl FnOnce() -> Option<(InstanceId, f64)>,
        scroll: impl FnOnce(InstanceId, Point, bool) -> bool,
    ) -> Route<'_> {
        let phase = event.phase.0;
        let momentum = event.momentum.0;
        if phase == 0 && momentum == 0 {
            self.target = None;
            self.held.clear();
            return if find().is_some_and(|(id, _)| scroll(id, event.delta, event.shift)) {
                Route::Consumed
            } else {
                Route::Pass(&[])
            };
        }
        if self.starts(event.phase) {
            self.target = find()
                .filter(|(_, maximum)| *maximum > 0.)
                .map(|(id, _)| id);
            self.held.clear();
            self.axis = WheelAxis::default();
        }
        let Some(id) = self.target else {
            return Route::Pass(&[]);
        };
        let cancelled = phase & EventPhase::CANCELLED.0 != 0;
        let ended = cancelled || phase & EventPhase::ENDED.0 != 0 || momentum != 0;
        if cancelled || momentum & EventPhase::ENDED.0 != 0 {
            self.target = None;
        }
        if self.axis.axis.is_some() {
            self.held.clear();
        }
        let Some(movement) = self.axis.advance(event.delta.x, event.delta.y, ended) else {
            self.held.push(event.token);
            return Route::Consumed;
        };
        if movement.axis == Axis::Vertical {
            return Route::Pass(&self.held);
        }
        self.held.clear();
        scroll(
            id,
            Point {
                x: movement.distance,
                y: 0.,
            },
            false,
        );
        Route::Consumed
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    const BEGAN: EventPhase = EventPhase::BEGAN;
    const CHANGED: EventPhase = EventPhase::CHANGED;
    const ENDED: EventPhase = EventPhase::ENDED;
    const NONE: EventPhase = EventPhase(0);
    #[derive(Default)]
    struct Strip {
        wheel: SegmentsWheel,
        lookups: usize,
        moves: Vec<f64>,
        shifts: Vec<bool>,
        rejects: bool,
        maximum: Option<f64>,
        number: u64,
    }
    impl Strip {
        fn send(
            &mut self,
            dx: f64,
            dy: f64,
            phase: EventPhase,
            momentum: EventPhase,
        ) -> Option<Vec<u64>> {
            self.number += 1;
            let event = WheelEvent {
                token: self.number,
                phase,
                momentum,
                delta: Point { x: dx, y: dy },
                shift: phase == NONE && momentum == NONE && dx == 6.,
            };
            match self.wheel.route(
                event,
                || {
                    self.lookups += 1;
                    Some((InstanceId(1), self.maximum.unwrap_or(100.)))
                },
                |_, delta, shift| {
                    self.moves.push(delta.x);
                    self.shifts.push(shift);
                    !self.rejects
                },
            ) {
                Route::Pass(earlier) => Some(earlier.to_vec()),
                Route::Consumed => None,
            }
        }
    }
    #[test]
    fn horizontal_waits_then_scrolls_by_everything_held() {
        let mut s = Strip::default();
        assert_eq!(s.send(-2., 0., BEGAN, NONE), None);
        assert!(s.moves.is_empty());
        assert_eq!(s.send(-3., -1., CHANGED, NONE), None);
        assert_eq!(s.moves, [-5.]);
        assert_eq!(s.send(-1., -30., CHANGED, NONE), None);
        assert_eq!(s.send(-20., 0., NONE, CHANGED), None);
        assert_eq!(s.moves, [-5., -1., -20.]);
        assert_eq!(s.send(0., 0., NONE, ENDED), None);
        assert!(s.wheel.target.is_none());
        assert_eq!(s.lookups, 1);
    }
    #[test]
    fn vertical_replays_once_in_order() {
        let mut s = Strip::default();
        assert_eq!(s.send(0., -1., BEGAN, NONE), None);
        assert_eq!(s.send(0., -2., CHANGED, NONE), None);
        assert_eq!(s.send(-1., -3., CHANGED, NONE), Some(vec![1, 2]));
        assert_eq!(s.send(-40., 0., CHANGED, NONE), Some(vec![]));
        assert!(s.moves.is_empty());
    }
    #[test]
    fn short_gesture_decides_at_end() {
        let mut s = Strip::default();
        assert_eq!(s.send(1., 0., BEGAN, NONE), None);
        assert_eq!(s.send(1., 0., ENDED, NONE), None);
        assert_eq!(s.moves, [2.]);
        assert_eq!(s.send(0., 1., BEGAN, NONE), None);
        assert_eq!(s.send(0., 0., EventPhase::CANCELLED, NONE), Some(vec![3]));
        assert!(s.wheel.target.is_none());
    }
    #[test]
    fn may_begin_keeps_touched_strip() {
        let mut s = Strip::default();
        assert_eq!(s.send(0., 0., EventPhase::MAY_BEGIN, NONE), None);
        assert_eq!(s.send(1., 0., BEGAN, NONE), None);
        assert_eq!(s.lookups, 1);
        assert_eq!(s.send(9., 0., CHANGED, NONE), None);
        assert_eq!(s.send(1., 0., BEGAN, NONE), None);
        assert_eq!(s.lookups, 2);
    }
    #[test]
    fn missing_or_non_scrollable_target() {
        let mut s = Strip {
            maximum: Some(0.),
            ..Default::default()
        };
        assert_eq!(s.send(9., 0., BEGAN, NONE), Some(vec![]));
        assert!(s.wheel.target.is_none());
        s.maximum = Some(10.);
        assert_eq!(s.send(9., 0., BEGAN, NONE), None);
        s.wheel.forget(InstanceId(1));
        assert!(s.wheel.target.is_none());
        assert_eq!(s.send(9., 0., CHANGED, NONE), Some(vec![]));
    }
    #[test]
    fn mouse_wheel_asks_for_each_event() {
        let mut s = Strip::default();
        assert_eq!(s.send(6., 0., NONE, NONE), None);
        assert_eq!(s.shifts, [true]);
        s.rejects = true;
        assert_eq!(s.send(0., 6., NONE, NONE), Some(vec![]));
        assert_eq!(s.lookups, 2);
        assert!(s.wheel.target.is_none());
    }
}
