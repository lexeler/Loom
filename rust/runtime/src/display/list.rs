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

#[derive(Default)]
pub struct Display {
    pub layers: Vec<DisplayLayer>,
    pub ops: Vec<Op>,
    above: Vec<[f64; 2]>,
    order: Vec<(f64, u32)>,
    overflow: bool,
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
        let shown = Some((self.stamp(), viewport, grid));
        if into.shown == shown {
            return false;
        }
        into.shown = shown;
        into.layers.clear();
        into.ops.clear();
        into.above.clear();
        into.order.clear();
        into.overflow = false;
        let clip = Frame {
            x: 0.0,
            y: 0.0,
            width: viewport.width,
            height: viewport.height,
        };
        if self.root() != crate::layout::tree::NIL {
            self.show_element(self.root(), clip, Ink::NONE, None, grid, into);
        }
        true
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
