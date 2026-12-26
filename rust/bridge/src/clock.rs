#![forbid(unsafe_code)]

use loom_animation_clock::{
    Change, Easing, Frames, Keyframe, Kind, LayerId, LayerState, Output, Preset, Property, Segment,
    Timeline, Timing,
};
use std::{cell::RefCell, collections::HashMap, rc::Rc};

const HEADER: usize = 5;
const LAYER: u64 = 0;
const REMOVE: u64 = 1;
const COMMIT: u64 = 2;
const HAS_TIMING: u64 = 1;
const HAS_FRAMES: u64 = 2;
const HAS_SEGMENTS: u64 = 4;
const PRESETS: [Preset; 5] = [
    Preset::Linear,
    Preset::EaseIn,
    Preset::EaseOut,
    Preset::EaseInOut,
    Preset::Default,
];
const PROPERTIES: [Property; 3] = [Property::PositionX, Property::PositionY, Property::Opacity];

struct Held {
    timeline: Timeline,
    out: Output,
    changes: Vec<Change>,
}

thread_local! {
    static HELD: RefCell<(u64, HashMap<u64, Held>)> = RefCell::default();
}

struct Words<'a>(std::slice::Iter<'a, u64>);

impl Words<'_> {
    fn next(&mut self) -> Option<u64> {
        self.0.next().copied()
    }

    fn number(&mut self) -> Option<f64> {
        self.next().map(f64::from_bits)
    }

    fn count(&mut self, per: usize) -> Option<usize> {
        let count = usize::try_from(self.next()?).ok()?;
        (count.checked_mul(per)? <= self.0.len()).then_some(count)
    }

    fn layer(&mut self) -> Option<LayerId> {
        let word = self.next()?;
        Some(LayerId::new(word as u32, (word >> 32) as u32))
    }

    fn timing(&mut self) -> Option<Timing> {
        let head = self.next()?;
        let [a, b, c, d] = [
            self.number()?,
            self.number()?,
            self.number()?,
            self.number()?,
        ];
        let kind = match head & 0xff {
            0 => Kind::Timing(*PRESETS.get((head >> 16) as usize)?),
            1 => Kind::Spring {
                mass: a,
                stiffness: b,
                damping: c,
                spring_duration: d,
            },
            2 => Kind::Bezier(a, b, c, d),
            _ => return None,
        };
        Some(Timing::from_parts(
            kind,
            self.number()?,
            self.number()?,
            head >> 8 & 1 == 1,
        ))
    }

    fn frames(&mut self, flags: u64) -> Option<Rc<Frames>> {
        let mut keyframes = Vec::new();
        for _ in 0..self.count(2)? {
            keyframes.push(Keyframe {
                time: self.number()?,
                value: self.number()?,
            });
        }
        let segments = if flags & HAS_SEGMENTS == 0 {
            None
        } else {
            let mut segments = Vec::new();
            for _ in 0..self.count(5)? {
                let kind = self.next()?;
                let curve = [
                    self.number()?,
                    self.number()?,
                    self.number()?,
                    self.number()?,
                ];
                segments.push(match kind {
                    0 => Segment::Hold,
                    1 => Segment::Linear,
                    _ => Segment::Eased(Easing::new(curve[0], curve[1], curve[2], curve[3])?),
                });
            }
            Some(segments)
        };
        Some(Rc::new(Frames {
            keyframes,
            segments,
        }))
    }

    fn change(&mut self) -> Option<Change> {
        let layer = self.layer()?;
        let property = *PROPERTIES.get(usize::try_from(self.next()?).ok()?)?;
        let destination = self.number()?;
        let token = self.next()?;
        let flags = self.next()?;
        let timing = if flags & HAS_TIMING == 0 {
            None
        } else {
            Some(self.timing()?)
        };
        let frames = if flags & HAS_FRAMES == 0 {
            None
        } else {
            Some(self.frames(flags)?)
        };
        Some(Change {
            layer,
            property,
            destination,
            timing,
            frames,
            token: (token != 0).then_some(token),
        })
    }
}

pub(crate) fn create() -> u64 {
    HELD.with_borrow_mut(|(last, all)| {
        *last += 1;
        let held = Held {
            timeline: Timeline::new(),
            out: Output::default(),
            changes: Vec::new(),
        };
        all.insert(*last, held);
        *last
    })
}

pub(crate) fn destroy(handle: u64) -> bool {
    HELD.with_borrow_mut(|(_, all)| all.remove(&handle).is_some())
}

pub(crate) fn words_for(running: usize, changes: usize) -> usize {
    HEADER + 4 * running + 6 * changes
}

fn property(property: Property) -> u64 {
    PROPERTIES
        .iter()
        .position(|&known| known == property)
        .unwrap_or(0) as u64
}

fn layer_word(layer: LayerId) -> u64 {
    u64::from(layer.index()) | u64::from(layer.generation()) << 32
}

fn write(held: &Held, id: u64, output: &mut [u64]) {
    let Held { timeline, out, .. } = held;
    let [updates, models, completions] =
        [out.updates.len(), out.models.len(), out.completions.len()];
    output[..HEADER].copy_from_slice(&[
        updates as u64,
        models as u64,
        completions as u64,
        timeline.running() as u64,
        id,
    ]);
    let mut at = HEADER;
    for update in out.updates.iter().chain(&out.models) {
        output[at] = u64::from(update.layer.index()) << 8 | property(update.property);
        output[at + 1] = update.value.to_bits();
        at += 2;
    }
    for completion in &out.completions {
        output[at] = completion.token;
        output[at + 1] = u64::from(completion.finished);
        at += 2;
    }
}

pub(crate) fn step(handle: u64, input: &[u64], output: &mut [u64]) -> bool {
    HELD.with_borrow_mut(|(_, all)| {
        let Some(held) = all.get_mut(&handle) else {
            return false;
        };
        let mut words = Words(input.iter());
        let Some(operation) = words.next() else {
            return false;
        };
        held.out.clear();
        let mut id = 0;
        match operation {
            LAYER => {
                let (Some(x), Some(y), Some(opacity)) =
                    (words.number(), words.number(), words.number())
                else {
                    return false;
                };
                if output.len() < HEADER {
                    return false;
                }
                id = layer_word(held.timeline.make_layer(LayerState {
                    position_x: x,
                    position_y: y,
                    opacity,
                }));
            }
            REMOVE => {
                let Some(layer) = words.layer() else {
                    return false;
                };
                if output.len() < words_for(held.timeline.running(), 0) {
                    return false;
                }
                held.timeline.remove(layer, &mut held.out);
            }
            COMMIT => {
                let (Some(time), Some(count)) = (words.number(), words.count(5)) else {
                    return false;
                };
                if output.len() < words_for(held.timeline.running(), count) {
                    return false;
                }
                held.changes.clear();
                for _ in 0..count {
                    let Some(change) = words.change() else {
                        held.changes.clear();
                        return false;
                    };
                    held.changes.push(change);
                }
                held.timeline.commit(time, &held.changes, &mut held.out);
                held.changes.clear();
            }
            _ => return false,
        }
        write(held, id, output);
        true
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn bits(numbers: &[f64]) -> Vec<u64> {
        numbers.iter().map(|number| number.to_bits()).collect()
    }

    fn step_of(handle: u64, input: &[u64], running: usize, changes: usize) -> Option<Vec<u64>> {
        let mut output = vec![u64::MAX; words_for(running, changes)];
        step(handle, input, &mut output).then_some(output)
    }

    fn layer_of(handle: u64) -> u64 {
        let input = [&[LAYER][..], &bits(&[0.0, 0.0, 1.0])].concat();
        step_of(handle, &input, 0, 0).unwrap()[4]
    }

    fn linear() -> Vec<u64> {
        [&[1 << 8][..], &bits(&[0.0, 0.0, 0.0, 0.0, 1.0, 0.0])].concat()
    }

    #[test]
    fn a_commit_and_an_advance_give_what_the_timeline_gives() {
        let handle = create();
        let id = layer_of(handle);
        let mut input = vec![
            COMMIT,
            0f64.to_bits(),
            1,
            id,
            0,
            10f64.to_bits(),
            7,
            HAS_TIMING,
        ];
        input.extend(linear());
        let done = step_of(handle, &input, 1, 1).unwrap();
        assert_eq!(&done[..4], &[0, 1, 0, 1]);
        assert_eq!(&done[5..7], &[0, 10f64.to_bits()]);
        let half = step_of(handle, &[COMMIT, 0.5f64.to_bits(), 0], 1, 0).unwrap();
        assert_eq!(&half[..4], &[1, 0, 0, 1]);
        assert_eq!(f64::from_bits(half[6]), 5.0);
        let end = step_of(handle, &[COMMIT, 2f64.to_bits(), 0], 1, 0).unwrap();
        assert_eq!(
            (end[..4].to_vec(), end[5..9].to_vec()),
            (vec![1, 0, 1, 0], vec![0, 10f64.to_bits(), 7, 1])
        );
        assert!(destroy(handle));
        assert!(!destroy(handle));
    }

    #[test]
    fn a_short_buffer_a_broken_call_and_an_unknown_timeline_change_nothing() {
        let handle = create();
        let id = layer_of(handle);
        assert!(step_of(handle, &[], 1, 0).is_none());
        assert!(step_of(handle, &[9], 1, 0).is_none());
        assert!(step_of(handle, &[COMMIT, 0f64.to_bits(), 1, id, 0], 1, 1).is_none());
        assert!(step_of(handle, &[COMMIT, 0f64.to_bits(), u64::MAX], 1, 0).is_none());
        let mut short = vec![0; 3];
        assert!(!step(handle, &[COMMIT, 0f64.to_bits(), 0], &mut short));
        assert_eq!(short, [0; 3]);
        assert!(step_of(handle + 1, &[COMMIT, 0f64.to_bits(), 0], 1, 0).is_none());
        let again = step_of(handle, &[COMMIT, 0f64.to_bits(), 0], 1, 0).unwrap();
        assert_eq!(&again[..4], &[0, 0, 0, 0]);
        let gone = step_of(handle, &[REMOVE, id], 1, 0).unwrap();
        assert_eq!(&gone[..4], &[0, 0, 0, 0]);
        assert_eq!(layer_of(handle) & 0xffff_ffff, 0);
        destroy(handle);
    }
}
