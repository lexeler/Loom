use crate::scroll::ControlRect;
use loom_runtime::controls::track;

#[repr(C)]
pub struct Viewport {
    resting: ControlRect,
    cx: f64,
    cy: f64,
    row_x: f64,
    row_y: f64,
    bubble_x: f64,
    bubble_y: f64,
    row_mirrored: bool,
    bubble_mirrored: bool,
}

impl Viewport {
    pub fn project(&self, lengths: &[i64], samples: &[f64], output: &mut [ControlRect]) -> bool {
        let mut data = samples;
        let mut tracks = [None; 8];
        if lengths.len() != tracks.len()
            || output.len() < 2
            || lengths.iter().max().copied() != Some(output.len() as i64)
        {
            return false;
        }
        for (&len, track) in lengths.iter().zip(&mut tracks) {
            if len == -1 {
                continue;
            }
            let Some((values, rest)) = data.split_at_checked(len as usize) else {
                return false;
            };
            *track = Some(values);
            data = rest;
        }
        if !data.is_empty() {
            return false;
        }
        for (i, frame) in output.iter_mut().enumerate() {
            let sample = |n: usize, fallback: f64| {
                tracks[n].map(|values| values.get(i).or(values.last()).copied().unwrap_or(fallback))
            };
            let shift = |n, base, mirrored, fallback| {
                sample(n, fallback).map_or(0., |v| if mirrored { -v - base } else { v - base })
            };
            let rx = shift(0, self.row_x, self.row_mirrored, 0.);
            let ry = shift(1, self.row_y, false, 0.);
            let bx = shift(4, self.bubble_x, self.bubble_mirrored, self.bubble_x);
            let by = shift(5, self.bubble_y, false, self.bubble_y);
            let rect = self.resting;
            let dimension =
                |index, default| sample(index, default).map_or(default, |v| v.max(0.01));
            let sx = dimension(2, 1.);
            let sy = dimension(3, 1.);
            *frame = ControlRect {
                x: self.cx + (rect.x + bx - self.cx) * sx + rx,
                y: self.cy + (rect.y + by - self.cy) * sy + ry,
                width: dimension(6, rect.width) * sx,
                height: dimension(7, rect.height) * sy,
            };
        }
        true
    }
}

pub fn contents(layer: ControlRect, attached: ControlRect, flipped: bool) -> ControlRect {
    let top = (layer.y - attached.y) / attached.height;
    let height = layer.height / attached.height;
    ControlRect {
        x: (layer.x - attached.x) / attached.width,
        y: if flipped { top } else { 1. - top - height },
        width: layer.width / attached.width,
        height,
    }
}

pub fn prune(count: isize) -> bool {
    count > track::COUNTER_KEY_PRUNE_THRESHOLD as isize
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn projection_repeats_the_last_sample_and_mirrors_at_the_anchor() {
        let viewport = Viewport {
            resting: ControlRect {
                x: 10.,
                y: 2.,
                width: 20.,
                height: 12.,
            },
            cx: 10.,
            cy: 0.,
            row_x: 2.,
            row_y: 0.,
            bubble_x: 0.,
            bubble_y: 0.,
            row_mirrored: true,
            bubble_mirrored: false,
        };
        let lengths = [1, -1, 2, -1, -1, -1, -1, -1];
        let mut frames = [ControlRect::default(); 2];
        assert!(!viewport.project(&lengths, &[1., 2.], &mut frames));
        assert!(viewport.project(&lengths, &[1., 2., 0.], &mut frames));
        assert_eq!((frames[0].x, frames[1].x), (7., 7.));
        assert_eq!((frames[0].width, frames[1].width), (40., 0.2));
    }
}

use loom_motion::{Curve, CurveKind, modal};

#[repr(C)]
#[derive(Default)]
pub struct DropLook {
    duration: f64,
    fade: f64,
    span: f64,
    opacity: f64,
    scale: f64,
    zoom: bool,
}
pub fn drop_look(scale: f64, duration: f64, fade: f64, spring: bool, elapsed: f64) -> DropLook {
    let duration = duration.max(0.01);
    let fade = fade.max(0.01);
    let progress = |duration| {
        if spring {
            Curve::new(
                CurveKind::Spring {
                    mass: 3.,
                    stiffness: 1000.,
                    damping: 500.,
                    spring_duration: 0.5,
                },
                duration,
                0.,
            )
        } else {
            Curve::named("easeInOut", duration, 0.)
        }
        .progress(elapsed)
    };
    let mut result = DropLook {
        duration,
        fade,
        span: duration.max(fade),
        zoom: scale != 1.,
        ..Default::default()
    };
    if elapsed.is_finite() {
        result.opacity = (1. - progress(fade)).clamp(0., 1.);
        result.scale = if result.zoom {
            (1. + (scale - 1.) * progress(duration)).max(0.)
        } else {
            1.
        };
    }
    result
}
pub fn visible(r: ControlRect) -> bool {
    r.width > 0. && r.height > 0.
}
pub fn content(inset: ControlRect, frame: ControlRect) -> ControlRect {
    if visible(inset) {
        ControlRect {
            x: frame.x + inset.x,
            y: frame.y + inset.y,
            ..inset
        }
    } else {
        frame
    }
}
pub fn crop(frame: ControlRect, bounds: ControlRect) -> ControlRect {
    if visible(bounds)
        && let Some(shown) = modal::intersection(frame.menu_rect(), bounds.menu_rect())
        && shown.width() > 0.
        && shown.height() > 0.
    {
        return ControlRect {
            x: (shown.min_x() - bounds.x) / bounds.width,
            y: (shown.min_y() - bounds.y) / bounds.height,
            width: shown.width() / bounds.width,
            height: shown.height() / bounds.height,
        };
    }
    ControlRect::default()
}
pub fn accepts(r: ControlRect, bounds: ControlRect) -> bool {
    visible(r)
        && r.x + 1. >= bounds.x
        && r.y + 1. >= bounds.y
        && r.x + r.width - 1. <= bounds.x + bounds.width
        && r.y + r.height - 1. <= bounds.y + bounds.height
}
pub fn target(sides: &[f64]) -> ControlRect {
    if let &[x, y, width, height] = sides
        && sides.iter().all(|v| v.is_finite())
        && width > 0.
        && height > 0.
    {
        ControlRect {
            x,
            y,
            width,
            height,
        }
    } else {
        ControlRect::default()
    }
}

#[cfg(test)]
mod landing_tests {
    use super::*;
    #[test]
    fn target_clipping_and_normalized_ghost_crop() {
        let bounds = target(&[10., 20., 100., 50.]);
        assert!(accepts(target(&[9., 19., 102., 52.]), bounds));
        assert!(!accepts(target(&[9., 19., 103., 52.]), bounds));
        let clipped = crop(target(&[0., 45., 60., 50.]), bounds);
        assert_eq!(
            (clipped.x, clipped.y, clipped.width, clipped.height),
            (0., 0.5, 0.5, 0.5)
        );
        assert!(!visible(target(&[0., 0., 1., f64::INFINITY])));
        assert_eq!(content(target(&[5., 6., 3., 4.]), bounds).x, 15.);
    }
    #[test]
    fn drop_uses_independent_opacity_and_scale_clocks() {
        let start = drop_look(0.5, 0.4, 0.2, false, 0.);
        assert_eq!((start.span, start.opacity, start.scale), (0.4, 1., 1.));
        let midway = drop_look(0.5, 0.4, 0.2, false, 0.2);
        assert_eq!(midway.opacity, 0.);
        assert!((midway.scale - 0.75).abs() < 0.00001);
    }
}
