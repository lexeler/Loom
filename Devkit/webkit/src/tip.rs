use glib::SourceId;
use gtk::{CssProvider, Label, Overlay, STYLE_PROVIDER_PRIORITY_USER, pango, prelude::*};
use std::{
    cell::{Cell, RefCell},
    rc::Rc,
    time::Duration,
};
use webkit2gtk::WebView;

const DELAY: Duration = Duration::from_secs(1);
const LASTS: Duration = Duration::from_secs(10);
const LONGEST: usize = 1000;
const EDGE: f64 = 4.0;
const BELOW: f64 = 20.0;
const ABOVE: f64 = 6.0;

pub struct Tip {
    pub over: Overlay,
    label: Label,
    style: CssProvider,
    scale: Cell<f64>,
    mouse: Cell<(f64, f64)>,
    next: RefCell<Option<SourceId>>,
}

impl Tip {
    pub fn new(view: &WebView) -> Rc<Self> {
        let (over, label, style) = (Overlay::new(), Label::new(None), CssProvider::new());
        label.style_context().add_provider(&style, STYLE_PROVIDER_PRIORITY_USER);
        label.set_halign(gtk::Align::Start);
        label.set_valign(gtk::Align::Start);
        label.set_xalign(0.0);
        label.set_line_wrap(true);
        label.set_line_wrap_mode(pango::WrapMode::WordChar);
        label.set_max_width_chars(48);
        label.set_lines(20);
        label.set_ellipsize(pango::EllipsizeMode::End);
        over.add(view);
        over.add_overlay(&label);
        over.set_overlay_pass_through(&label, true);
        view.connect_has_tooltip_notify(|view| {
            if view.has_tooltip() {
                view.set_has_tooltip(false);
            }
        });
        view.show();
        over.show();
        let tip = Rc::new(Self { over, label, style, scale: Cell::new(0.0), mouse: Cell::default(), next: RefCell::default() });
        tip.scaled(1.0);
        tip
    }

    pub fn scaled(&self, scale: f64) {
        self.hide();
        if self.scale.replace(scale) != scale {
            let css = format!("label {{ background: #333; color: #fff; border-radius: {}px; padding: {}px {}px; font: {}px sans-serif; }}", 5.0 * scale, 4.0 * scale, 8.0 * scale, 11.0 * scale);
            let _ = self.style.load_from_data(css.as_bytes());
        }
    }

    pub fn moved(self: &Rc<Self>, x: f64, y: f64) {
        self.mouse.set((x, y));
        if !self.label.is_visible() && self.next.borrow().is_some() {
            self.wait(DELAY, Self::show);
        }
    }

    pub fn aim(self: &Rc<Self>, text: &str) {
        let is_shown = self.label.is_visible();
        self.hide();
        if text.is_empty() {
            return;
        }
        self.label.set_text(&text.chars().take(LONGEST).collect::<String>());
        if is_shown { self.show() } else { self.wait(DELAY, Self::show) }
    }

    pub fn hide(&self) {
        if let Some(next) = self.next.take() {
            next.remove();
        }
        self.label.hide();
    }

    fn wait(self: &Rc<Self>, time: Duration, then: fn(&Rc<Self>)) {
        let tip = Rc::downgrade(self);
        let next = glib::timeout_add_local_once(time, move || {
            if let Some(tip) = tip.upgrade() {
                tip.next.take();
                then(&tip);
            }
        });
        if let Some(last) = self.next.replace(Some(next)) {
            last.remove();
        }
    }

    fn show(self: &Rc<Self>) {
        let (label, scale, (x, y)) = (&self.label, self.scale.get(), self.mouse.get());
        label.set_margin_start(0);
        label.set_margin_top(0);
        label.show();
        let (_, size) = label.preferred_size();
        let (width, height) = (f64::from(self.over.allocated_width()), f64::from(self.over.allocated_height()));
        let (across, down, edge) = (f64::from(size.width), f64::from(size.height), EDGE * scale);
        let below = y + BELOW * scale;
        let top = if below + down <= height - edge { below } else { edge.max(y - down - ABOVE * scale) };
        label.set_margin_start(edge.max(x.min(width - across - edge)) as i32);
        label.set_margin_top(top as i32);
        self.wait(LASTS, |tip| tip.label.hide());
    }
}
