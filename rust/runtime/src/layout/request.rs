use super::box_model::Size;
use super::page::PageLayout;
use super::tree::{Kind, Point, bit};
use super::window::{furthest, position, starts_right};
use crate::model::{Frame, Value};
use crate::values::{Result, Values};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Anchor {
    Nearest,
    Start,
    Center,
    End,
}

impl Anchor {
    pub fn named(name: &str) -> Self {
        match name {
            "top" | "leading" | "start" => Self::Start,
            "center" => Self::Center,
            "bottom" | "trailing" | "end" => Self::End,
            _ => Self::Nearest,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Aim {
    Anchor(Anchor, f64),
    Reveal(f64),
    Centered(f64),
    Minimal { top: bool, previous: f64 },
    Offset(f64),
    By(f64),
}

#[derive(Clone, Debug, PartialEq)]
pub struct ScrollRequest {
    pub id: String,
    pub aim: Aim,
    pub animated: bool,
}

impl ScrollRequest {
    pub fn read(values: Values<'_>, function: &str, args: &[Value]) -> Result<Option<Self>> {
        let Some(&Value::String(id)) = args.first() else {
            return Ok(None);
        };
        let finite = |at: usize| {
            let number = args.get(at).and_then(|&v| values.double(v));
            number.filter(|n| n.is_finite())
        };
        let (aim, flag) = match function {
            "scroll.to" => {
                let anchor = match args.get(1) {
                    Some(&Value::String(name)) => Anchor::named(values.string(name)?),
                    _ => Anchor::Nearest,
                };
                (Aim::Anchor(anchor, finite(3).unwrap_or(0.0)), 2)
            }
            "scroll.reveal" => (Aim::Reveal(finite(1).unwrap_or(0.0)), 2),
            "scroll.by" | "scroll.toOffset" => {
                let Some(number) = finite(1) else { return Ok(None) };
                let by = function == "scroll.by";
                (if by { Aim::By(number) } else { Aim::Offset(number) }, 2)
            }
            _ => return Ok(None),
        };
        Ok(Some(Self {
            id: values.string(id)?.to_owned(),
            aim,
            animated: args.get(flag).map_or(Ok(true), |&v| values.truth(v))?,
        }))
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Seen {
    pub viewport: Frame,
    pub offset: Point,
    pub size: Size,
    pub insets: [f64; 2],
}

pub fn row_offset(row: Frame, seen: Seen, gap: f64) -> Option<f64> {
    let [top, bottom] = seen.insets;
    let end = seen.viewport.y + seen.viewport.height - bottom;
    if row.y >= seen.viewport.y + top && row.y + row.height <= end {
        return None;
    }
    Some(row.y - seen.viewport.y + seen.offset.y - top - gap)
}

pub fn element_offset(
    e: Frame,
    seen: Seen,
    across: bool,
    mirrored: bool,
    anchor: Anchor,
    offset: f64,
) -> Option<f64> {
    let [top, bottom] = seen.insets;
    let (start, length, visible, current) = if across {
        (e.x - seen.viewport.x + seen.offset.x, e.width, seen.size.width, seen.offset.x)
    } else {
        let start = e.y - seen.viewport.y + seen.offset.y - top;
        (start, e.height, seen.size.height - top - bottom, seen.offset.y)
    };
    let end = start + length - visible;
    let target = match anchor {
        Anchor::Start => if mirrored { end } else { start },
        Anchor::Center => start - (visible - length) / 2.0,
        Anchor::End => if mirrored { start } else { end },
        Anchor::Nearest if mirrored && length > visible => end,
        Anchor::Nearest if start < current => start,
        Anchor::Nearest if start + length > current + visible => start.min(end),
        Anchor::Nearest => return None,
    };
    Some(target + if mirrored { -offset } else { offset })
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Destination {
    pub scroll: u32,
    pub offset: f64,
    pub sticks_to_bottom: bool,
}

impl PageLayout {
    pub(super) fn frame_in_page(&self, e: u32) -> Frame {
        let tree = &self.layout.tree;
        let mut rect = tree.n(e).frame;
        let mut host = tree.host(e);
        while let Some(h) = host {
            let (frame, offset) = (tree.n(h).frame, tree.offset(h));
            rect.x += frame.x - offset.x;
            rect.y += frame.y - offset.y;
            host = tree.host(h);
        }
        rect
    }

    pub fn reveal_location(&self, instance: u32, scroll: u32) -> Option<(Frame, f64)> {
        let e = self.element(instance as usize)?;
        let frame = self.frame_in_page(e);
        let mut host = self.layout.tree.host(e);
        while let Some(h) = host {
            if self.instance(h) == Some(scroll) {
                let seen = self.seen(h);
                return Some((frame, frame.y - seen.viewport.y + seen.offset.y));
            }
            host = self.layout.tree.host(h);
        }
        Some((frame, f64::NAN))
    }

    fn seen(&self, scroll: u32) -> Seen {
        let tree = &self.layout.tree;
        let frame = tree.n(scroll).frame;
        Seen {
            viewport: self.frame_in_page(scroll),
            offset: tree.offset(scroll),
            size: Size { width: frame.width, height: frame.height },
            insets: tree.scroll(scroll).map_or([0.0; 2], |s| [s.inset_top, s.inset_bottom]),
        }
    }

    fn from_leading(&self, scroll: u32, offset: f64) -> f64 {
        let tree = &self.layout.tree;
        if starts_right(tree, scroll) && !tree.is_pager(scroll) {
            furthest(tree, scroll) - offset
        } else {
            offset
        }
    }

    fn nearest(&self, e: u32, across: bool) -> Option<u32> {
        let tree = &self.layout.tree;
        let mut host = tree.host(e);
        while let Some(h) = host {
            let kind = tree.n(h).kind;
            if kind == Kind::Scroll || across && kind == Kind::HScroll {
                return Some(h);
            }
            host = tree.host(h);
        }
        None
    }

    pub fn destination(&self, aim: Aim, e: u32, goal: Option<f64>) -> Option<Destination> {
        let tree = &self.layout.tree;
        let kind = tree.n(e).kind;
        let scrolls = matches!(kind, Kind::Scroll | Kind::HScroll);
        let to = |scroll, offset| Destination { scroll, offset, sticks_to_bottom: false };
        match aim {
            Aim::Offset(offset) => scrolls.then(|| to(e, self.from_leading(e, offset))),
            Aim::By(distance) => scrolls.then(|| {
                let current = self.from_leading(e, goal.unwrap_or_else(|| position(tree, e)));
                to(e, self.from_leading(e, current + distance))
            }),
            Aim::Anchor(anchor, _) if scrolls => {
                let ends = anchor == Anchor::End;
                let offset = if ends { furthest(tree, e) } else { 0.0 };
                Some(Destination {
                    scroll: e,
                    offset: self.from_leading(e, offset),
                    sticks_to_bottom: ends && kind == Kind::Scroll,
                })
            }
            Aim::Anchor(anchor, offset) => {
                let scroll = self.nearest(e, true)?;
                let across = tree.n(scroll).kind == Kind::HScroll;
                let mirrored = across && tree.n(scroll).has(bit::RTL) && !tree.is_pager(scroll);
                let (frame, seen) = (self.frame_in_page(e), self.seen(scroll));
                let offset = element_offset(frame, seen, across, mirrored, anchor, offset)?;
                Some(to(scroll, offset))
            }
            Aim::Centered(_) | Aim::Minimal { .. } => {
                let scroll = self.nearest(e, false)?;
                let frame = self.frame_in_page(e);
                let seen = self.seen(scroll);
                let [top, bottom] = seen.insets;
                let (viewport, content) = (seen.size.height, tree.content(scroll).height);
                let row = frame.y - seen.viewport.y;
                let offset = match aim {
                    Aim::Centered(scale) => center(viewport, top, bottom, content, scale, row + seen.offset.y, frame.height),
                    Aim::Minimal { top: start, previous } => {
                        if shows(row, frame.height, seen.offset.y, top, bottom, viewport) { return None; }
                        minimal(row, frame.height, viewport, seen.offset.y, content, top, bottom, furthest(tree, scroll), start, previous).0
                    }
                    _ => return None,
                };
                offset.is_finite().then(|| to(scroll, offset))
            }
            Aim::Reveal(gap) => {
                let scroll = self.nearest(e, false)?;
                let offset = row_offset(self.frame_in_page(e), self.seen(scroll), gap)?;
                Some(to(scroll, offset))
            }
        }
    }
}

pub fn center(
    viewport: f64,
    top: f64,
    bottom: f64,
    content: f64,
    scale: f64,
    row: f64,
    row_height: f64,
) -> f64 {
    let height = (viewport - bottom).max(0.);
    let document = content - top - bottom;
    if document < height {
        return f64::NAN;
    }
    let start = row - top;
    let y = if row_height > height {
        start
    } else if start + row_height > height / 2. {
        start - ((height - row_height) / 2. * scale).floor() / scale
    } else {
        0.
    };
    let y = y
        .max(-top)
        .min(document - height)
        .round()
        .min(document - viewport + bottom);
    loom_motion::clamped(y + top, (content - viewport).max(0.))
}

pub fn shows(row: f64, height: f64, offset: f64, top: f64, bottom: f64, viewport: f64) -> bool {
    let end = (row + offset - top).round() + height + top - offset;
    row >= 0. && row + height <= viewport && (bottom == 0. || end <= viewport - bottom)
}

pub fn minimal(
    row: f64, height: f64, viewport: f64, offset: f64, content: f64, top: f64, bottom: f64,
    limit: f64, start: bool, previous: f64,
) -> (f64, bool) {
    let space = (viewport - bottom).max(0.);
    let document = viewport.max(content - top - bottom);
    let y = (row + offset - top).round();
    let edge = if start { y - previous } else { y - (space - height) + previous };
    let clipped = edge.max(-top).min(document - space).round().min(document - viewport + bottom);
    let goal = if start { clipped } else { clipped + top };
    (loom_motion::clamped(goal, limit), goal >= 0.)
}

#[test]
fn reveal_edges_keep_the_previous_row_and_respect_bottom_insets() {
    assert_eq!(minimal(-40., 20., 100., 90., 500., 10., 5., 400., true, 15.), (25., true));
    assert_eq!(minimal(100., 20., 100., 90., 500., 10., 5., 400., false, 15.), (130., true));
    assert!(!shows(76., 20., 90., 10., 5., 100.));
    assert!(shows(75., 20., 90., 10., 5., 100.));
    assert_eq!(minimal(-100., 20., 100., 20., 500., 10., 5., 400., true, 0.), (0., false));
    assert_eq!(center(100., 0., 0., 500., 2., 100., 20.), 60.);
}
