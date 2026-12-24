use crate::wire::Host;
use cairo::{Context, Format, ImageSurface, Operator};
use gtk::{OffscreenWindow, prelude::*};
use std::cell::{Cell, RefCell};

const NOTHING: [i32; 4] = [i32::MAX, i32::MAX, 0, 0];

pub struct Pixels {
    id: u32,
    host: Host,
    kept: RefCell<Option<ImageSurface>>,
    dirty: Cell<[i32; 4]>,
    waiting: Cell<bool>,
}

impl Pixels {
    pub fn new(id: u32, host: Host) -> Self {
        Self { id, host, kept: RefCell::new(None), dirty: Cell::new(NOTHING), waiting: Cell::new(false) }
    }

    pub fn damage(&self, [left, top, right, bottom]: [i32; 4]) {
        let known = self.dirty.get();
        self.dirty.set([known[0].min(left), known[1].min(top), known[2].max(right), known[3].max(bottom)]);
    }

    pub fn shown(&self) {
        self.waiting.set(false);
    }

    pub fn send(&self, window: &OffscreenWindow) {
        if self.waiting.get() || self.dirty.get() == NOTHING {
            return;
        }
        if let Some(sent) = self.copy(window) {
            self.waiting.set(sent);
        }
    }

    fn copy(&self, window: &OffscreenWindow) -> Option<bool> {
        let source = window.surface()?;
        let (width, height) = (window.allocated_width(), window.allocated_height());
        let mut kept = self.kept.borrow_mut();
        if kept.as_ref().is_none_or(|kept| kept.width() != width || kept.height() != height) {
            *kept = Some(ImageSurface::create(Format::ARgb32, width, height).ok()?);
            self.damage([0, 0, width, height]);
        }
        let kept = kept.as_mut()?;
        let [left, top, right, bottom] = self.dirty.replace(NOTHING);
        let (left, top, right, bottom) = (left.max(0), top.max(0), right.min(width), bottom.min(height));
        if left >= right || top >= bottom {
            return Some(false);
        }
        {
            let context = Context::new(&*kept).ok()?;
            context.set_operator(Operator::Source);
            context.set_source_surface(&source, 0.0, 0.0).ok()?;
            context.rectangle(left.into(), top.into(), (right - left).into(), (bottom - top).into());
            context.fill().ok()?;
        }
        kept.flush();
        let stride = kept.stride() as usize;
        let data = kept.data().ok()?;
        let (from, across) = (left as usize * 4, (right - left) as usize * 4);
        let mut rows = Vec::with_capacity(across * (bottom - top) as usize);
        for row in top as usize..bottom as usize {
            rows.extend_from_slice(&data[row * stride + from..][..across]);
        }
        let head = [self.id, width as u32, height as u32, left as u32, top as u32, (right - left) as u32, (bottom - top) as u32];
        self.host.show(head, &rows);
        Some(true)
    }
}
