use super::paint::Paint;
use super::theme::{Ink, Rgba};
use crate::layout::box_model::{Insets, Size};
use crate::layout::page::PageLayout;
use crate::layout::style::{Align, flag};
use crate::layout::tree::{Kind, bit};
use crate::model::Frame;

const MAX_LAYERS: usize = 200_000;
const MAX_DEPTH: usize = 512;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Grid {
    pub factor: f64,
    pub backing: f64,
}

impl Default for Grid {
    fn default() -> Self {
        Self { factor: 1.0, backing: 1.0 }
    }
}

impl Grid {
    fn density(self) -> f64 {
        self.backing * self.factor
    }

    fn stroke(self, width: f64) -> f64 {
        if width <= 0.0 {
            0.0
        } else if width <= 1.0 / self.backing {
            1.0 / self.density()
        } else if self.factor == 1.0 {
            width
        } else {
            (width * self.density()).round() / self.density()
        }
    }

    fn divider(self, mut ink: Frame, vertical: bool) -> Frame {
        let side = if vertical { &mut ink.width } else { &mut ink.height };
        if *side > 0.0 && *side <= 1.0 / self.backing {
            *side = 1.0 / self.density();
        }
        ink
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Op {
    Fill {
        frame: Frame,
        color: Rgba,
        radius: f64,
        ellipse: bool,
    },
    Corners {
        frame: Frame,
        color: Rgba,
    },
    Stroke {
        frame: Frame,
        color: Rgba,
        width: f64,
        radius: f64,
    },
    Text {
        frame: Frame,
        color: Rgba,
        align: Align,
    },
    Picture {
        frame: Frame,
        radius: f64,
    },
    Vector {
        frame: Frame,
        picture: u32,
        color: Rgba,
        tint: Option<Rgba>,
    },
}

#[derive(Clone, Copy, Debug)]
pub struct DisplayLayer {
    pub element: u32,
    pub instance: u32,
    pub frame: Frame,
    pub clip: Frame,
    pub opacity: f64,
    pub ops: u32,
}

const NONE: u32 = u32::MAX;

#[derive(Clone, Copy)]
struct Rec {
    element: u32,
    instance: u32,
    parent: u32,
    term_parent: u32,
    near: u32,
    end: u32,
    depth: u32,
    scrolls: bool,
    kind: Kind,
    own: Frame,
    inner: Frame,
    term: [f64; 2],
}

#[derive(Default)]
struct Plan {
    recs: Vec<Rec>,
    scrolls: Vec<u32>,
    terms: Vec<[f64; 2]>,
    next: Vec<Frame>,
    ink: Vec<Ink>,
    stack: Vec<(u32, [f64; 2])>,
    order: Vec<(f64, u32)>,
    valid: Option<([u64; 4], Size, Grid)>,
    seen: Option<([u64; 4], Size, Grid)>,
}

#[derive(Default)]
pub struct Display {
    pub layers: Vec<DisplayLayer>,
    pub ops: Vec<Op>,
    above: Vec<[f64; 2]>,
    order: Vec<(f64, u32)>,
    overflow: bool,
    plan: Plan,
    shown: Option<([u64; 5], Size, Grid)>,
}

impl Display {
    pub fn ops(&self, layer: usize) -> &[Op] {
        let first = self.layers[layer].ops as usize;
        let end = self.layers.get(layer + 1).map_or(self.ops.len(), |next| next.ops as usize);
        &self.ops[first..end]
    }

    pub fn is_complete(&self) -> bool {
        !self.overflow
    }
}

fn crossing(a: Frame, b: Frame) -> Frame {
    let (x, y) = (a.x.max(b.x), a.y.max(b.y));
    let right = (a.x + a.width).min(b.x + b.width);
    let bottom = (a.y + a.height).min(b.y + b.height);
    Frame {
        x,
        y,
        width: (right - x).max(0.0),
        height: (bottom - y).max(0.0),
    }
}

fn empty(frame: Frame) -> bool {
    !(frame.width > 0.0 && frame.height > 0.0)
}

fn inset(frame: Frame, by: Insets) -> Frame {
    Frame {
        x: frame.x + by.leading,
        y: frame.y + by.top,
        width: (frame.width - (by.leading + by.trailing)).max(0.0),
        height: (frame.height - (by.top + by.bottom)).max(0.0),
    }
}

impl PageLayout {
    pub fn insets(&self, e: u32) -> Insets {
        let tree = &self.layout.tree;
        let mut padding = tree.style(e).padding;
        if tree.n(e).has(bit::RTL) {
            std::mem::swap(&mut padding.leading, &mut padding.trailing);
        }
        padding
    }

    pub fn paint(&self, e: u32) -> &Paint {
        &self.paints[e as usize]
    }

    pub fn display(&mut self, viewport: Size, grid: Grid, into: &mut Display) -> bool {
        let stamp = self.stamp();
        let shown = Some((stamp, viewport, grid));
        if into.shown == shown {
            return false;
        }
        into.shown = shown;
        into.layers.clear();
        into.ops.clear();
        into.overflow = false;
        into.above.clear();
        into.order.clear();
        if self.root() != crate::layout::tree::NIL {
            let layout = Some(([stamp[0], stamp[1], stamp[2], stamp[4]], viewport, grid));
            let clip = Frame { x: 0.0, y: 0.0, width: viewport.width, height: viewport.height };
            let mut plan = std::mem::take(&mut into.plan);
            if plan.valid != layout && plan.seen == layout {
                self.plan(&mut plan);
                plan.valid = layout;
            }
            if plan.valid == layout {
                self.replay(&mut plan, clip, grid, into);
            } else {
                plan.seen = layout;
                self.show_element(self.root(), clip, Ink::NONE, None, grid, into);
            }
            into.plan = plan;
        }
        true
    }

    fn plan(&self, plan: &mut Plan) {
        plan.recs.clear();
        plan.scrolls.clear();
        plan.stack.clear();
        plan.order.clear();
        self.plan_element(self.root(), None, plan, NONE, NONE, NONE);
        let count = plan.recs.len();
        plan.terms.clear();
        plan.terms.extend(plan.recs.iter().map(|rec| rec.term));
        plan.next.resize(count, Frame::default());
        plan.ink.resize(count, Ink::NONE);
    }

    fn plan_element(&self, e: u32, chosen: Option<u32>, plan: &mut Plan, parent: u32, term_parent: u32, near: u32) {
        let tree = &self.layout.tree;
        let node = tree.n(e);
        let (kind, own) = (node.kind, node.frame);
        if tree.style(e).has(flag::HIDDEN) {
            return;
        }
        let index = plan.recs.len() as u32;
        let transparent = kind.transparent();
        let scrolls = matches!(kind, Kind::Scroll | Kind::HScroll);
        let mut inner = own;
        for &(rec, by) in plan.stack.iter().rev() {
            if rec == near {
                break;
            }
            inner.x += by[0];
            inner.y += by[1];
        }
        let offset = if scrolls { tree.offset(e) } else { Default::default() };
        let term = [own.x - offset.x, own.y - offset.y];
        plan.recs.push(Rec {
            element: e,
            instance: self.instance_of(e),
            parent,
            term_parent,
            near,
            end: index + 1,
            depth: plan.stack.len() as u32,
            scrolls,
            kind,
            own,
            inner,
            term,
        });
        if scrolls {
            plan.scrolls.push(index);
        }
        let children = tree.children(e);
        if plan.stack.len() >= MAX_DEPTH || children.is_empty() {
            return;
        }
        let chosen = match kind {
            Kind::Fits => Some(tree.chosen(e)),
            _ if transparent => chosen,
            _ => None,
        };
        let (term_parent, near) = if transparent {
            (term_parent, near)
        } else {
            plan.stack.push((index, term));
            (index, if scrolls { index } else { near })
        };
        if children.iter().any(|&child| self.paints[child as usize].depth != 0.0) {
            let first = plan.order.len();
            plan.order.extend(children.iter().map(|&child| (self.paints[child as usize].depth, child)));
            plan.order[first..].sort_by(|a, b| a.0.total_cmp(&b.0));
            for at in first..plan.order.len() {
                let child = plan.order[at].1;
                if chosen.is_none_or(|chosen| self.holds(child, chosen)) {
                    self.plan_element(child, chosen, plan, index, term_parent, near);
                }
            }
            plan.order.truncate(first);
        } else {
            for &child in children {
                if chosen.is_none_or(|chosen| self.holds(child, chosen)) {
                    self.plan_element(child, chosen, plan, index, term_parent, near);
                }
            }
        }
        if !transparent {
            plan.stack.pop();
        }
        plan.recs[index as usize].end = plan.recs.len() as u32;
    }

    fn replay(&self, plan: &mut Plan, viewport: Frame, grid: Grid, into: &mut Display) {
        let tree = &self.layout.tree;
        for &scroll in &plan.scrolls {
            let rec = &plan.recs[scroll as usize];
            let offset = tree.offset(rec.element);
            plan.terms[scroll as usize] = [rec.own.x - offset.x, rec.own.y - offset.y];
        }
        let Plan { recs, terms, next, ink, .. } = plan;
        let mut at = 0;
        while at < recs.len() {
            let rec = recs[at];
            let (clip, above) = match rec.parent {
                NONE => (viewport, Ink::NONE),
                parent => (next[parent as usize], ink[parent as usize]),
            };
            if into.layers.len() >= MAX_LAYERS || rec.depth as usize >= MAX_DEPTH {
                into.overflow = true;
                at = rec.end as usize;
                continue;
            }
            let mut frame = rec.inner;
            if rec.near != NONE {
                frame.x += terms[rec.near as usize][0];
                frame.y += terms[rec.near as usize][1];
                let mut up = recs[rec.near as usize].term_parent;
                while up != NONE {
                    frame.x += terms[up as usize][0];
                    frame.y += terms[up as usize][1];
                    up = recs[up as usize].term_parent;
                }
            }
            let e = rec.element;
            let kind = rec.kind;
            let paint = &self.paints[e as usize];
            let foreground = paint.foreground.or(above);
            ink[at] = foreground;
            let cross = crossing(frame, clip);
            if !kind.transparent() && !empty(frame) && !empty(cross) {
                into.layers.push(DisplayLayer {
                    element: e,
                    instance: rec.instance,
                    frame,
                    clip,
                    opacity: paint.opacity,
                    ops: into.ops.len() as u32,
                });
                self.draw(e, kind, paint, frame, foreground, grid, &mut into.ops);
            }
            let after = if paint.clips || rec.scrolls { cross } else { clip };
            next[at] = after;
            at = if rec.end as usize == at + 1 || empty(after) { rec.end as usize } else { at + 1 };
        }
    }

    fn show_element(
        &self,
        e: u32,
        clip: Frame,
        above: Ink,
        chosen: Option<u32>,
        grid: Grid,
        into: &mut Display,
    ) {
        let node = self.layout.tree.n(e);
        let (kind, own, mut frame) = (node.kind, node.frame, node.frame);
        if self.layout.tree.style(e).has(flag::HIDDEN) {
            return;
        }
        if into.layers.len() >= MAX_LAYERS || into.above.len() >= MAX_DEPTH {
            into.overflow = true;
            return;
        }
        for by in into.above.iter().rev() {
            frame.x += by[0];
            frame.y += by[1];
        }
        let paint = &self.paints[e as usize];
        let foreground = paint.foreground.or(above);
        let transparent = kind.transparent();
        let cross = crossing(frame, clip);
        if !transparent && !empty(frame) && !empty(cross) {
            into.layers.push(DisplayLayer {
                element: e,
                instance: self.instance_of(e),
                frame,
                clip,
                opacity: paint.opacity,
                ops: into.ops.len() as u32,
            });
            self.draw(e, kind, paint, frame, foreground, grid, &mut into.ops);
        }
        let scrolls = matches!(kind, Kind::Scroll | Kind::HScroll);
        let children = self.layout.tree.children(e);
        if children.is_empty() {
            return;
        }
        let next = if paint.clips || scrolls { cross } else { clip };
        if empty(next) {
            return;
        }
        let chosen = match kind {
            Kind::Fits => Some(self.layout.tree.chosen(e)),
            _ if transparent => chosen,
            _ => None,
        };
        if !transparent {
            let offset = if scrolls { self.layout.tree.offset(e) } else { Default::default() };
            into.above.push([own.x - offset.x, own.y - offset.y]);
        }
        if children.iter().any(|&child| self.paints[child as usize].depth != 0.0) {
            let first = into.order.len();
            into.order.extend(children.iter().map(|&child| (self.paints[child as usize].depth, child)));
            into.order[first..].sort_by(|a, b| a.0.total_cmp(&b.0));
            for at in first..into.order.len() {
                let child = into.order[at].1;
                if chosen.is_none_or(|chosen| self.holds(child, chosen)) {
                    self.show_element(child, next, foreground, chosen, grid, into);
                }
            }
            into.order.truncate(first);
        } else {
            for &child in children {
                if chosen.is_none_or(|chosen| self.holds(child, chosen)) {
                    self.show_element(child, next, foreground, chosen, grid, into);
                }
            }
        }
        if !transparent {
            into.above.pop();
        }
    }

    pub(crate) fn holds(&self, e: u32, chosen: u32) -> bool {
        let tree = &self.layout.tree;
        e == chosen
            || tree.n(e).kind.transparent()
                && !tree.style(e).has(flag::HIDDEN)
                && tree.children(e).iter().any(|&child| self.holds(child, chosen))
    }

    #[allow(clippy::too_many_arguments)]
    fn draw(
        &self,
        e: u32,
        kind: Kind,
        paint: &Paint,
        frame: Frame,
        foreground: Ink,
        grid: Grid,
        ops: &mut Vec<Op>,
    ) {
        let theme = &self.theme;
        let r = frame;
        let half = r.width.min(r.height) / 2.0;
        let shown = |ink: Ink| ink.shown().map(|ink| theme.rgba(ink));
        match kind {
            Kind::Circle | Kind::Rect => {
                if let Some(color) = shown(paint.background.or(paint.foreground)) {
                    let circle = kind == Kind::Circle;
                    ops.push(Op::Fill {
                        frame: r,
                        color,
                        radius: if circle { half } else { paint.radius },
                        ellipse: circle && r.width == r.height,
                    });
                }
            }
            Kind::Divider => {
                let row = matches!(
                    self.layout.tree.host_kind(e),
                    Some(Kind::HStack | Kind::Button | Kind::HList | Kind::HScroll)
                );
                ops.push(Op::Fill {
                    frame: grid.divider(inset(r, self.insets(e)), row),
                    color: theme.color(paint.foreground.or(paint.background), "separator"),
                    radius: 0.0,
                    ellipse: false,
                });
            }
            _ => {
                if let Some(color) = shown(paint.background) {
                    ops.push(if paint.corners {
                        Op::Corners { frame: r, color }
                    } else {
                        Op::Fill {
                            frame: r,
                            color,
                            radius: paint.radius,
                            ellipse: false,
                        }
                    });
                }
            }
        }
        if paint.border > 0.0 {
            ops.push(Op::Stroke {
                frame: r,
                color: theme.color(paint.border_ink, "separator"),
                width: grid.stroke(paint.border),
                radius: if kind == Kind::Circle { half } else { paint.radius },
            });
        }
        match kind {
            Kind::Text => ops.push(Op::Text {
                frame: r,
                color: theme.color(foreground, "text"),
                align: match paint.align {
                    align if paint.natural || !self.layout.tree.n(e).has(bit::RTL) => align,
                    Align::Start => Align::End,
                    Align::End => Align::Start,
                    align => align,
                },
            }),
            Kind::Image => ops.push(Op::Picture {
                frame: r,
                radius: if paint.clips { paint.radius.min(half) } else { 0.0 },
            }),
            Kind::Svg if (paint.vector as usize) < self.pictures => ops.push(Op::Vector {
                frame: inset(r, self.insets(e)),
                picture: paint.vector,
                color: theme.color(foreground, "text"),
                tint: shown(paint.tint),
            }),
            _ => {}
        }
    }
}
