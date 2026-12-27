use super::{LivePage, Measurements, frame::Writer, input::*, interaction::scalar};
use crate::find_text;
use loom_runtime::{
    controls::{Point, batch::{Input as Control, TimedInput}, keyboard::{COMMAND, CONTROL, SHIFT}, shown_text},
    identity::InstanceId,
    layout::page::TextSpot,
    model::Value,
    page::Snapshot,
    session::Input,
};
use std::ops::Range;

const GLYPHS: u32 = 10;
const SELECTABLE: u16 = 56;

const CHARACTER: u8 = 0;
const WORD: u8 = 1;
const PARAGRAPH: u8 = 2;

pub(crate) fn union<T: Ord>(a: Range<T>, b: Range<T>) -> Range<T> {
    a.start.min(b.start)..a.end.max(b.end)
}

pub(crate) fn hit(x: f64, y: f64, width: f64, height: f64) -> bool {
    x >= 0. && y >= 0. && x <= width && y <= height
}

#[derive(PartialEq)]
struct Glyph {
    bytes: Range<usize>,
    left: f64,
    right: f64,
    backwards: bool,
}

#[derive(PartialEq)]
struct Line {
    start: usize,
    end: usize,
    end_x: f64,
    left: f64,
    width: f64,
    middle: f64,
    y: f64,
    height: f64,
    glyphs: Range<usize>,
}

impl Line {
    fn offset(&self, glyphs: &[Glyph], x: f64, under: bool) -> usize {
        let x = x - self.left;
        let distance = |g: &Glyph| (g.left - x).max(x - g.right);
        let Some(g) = glyphs[self.glyphs.clone()].iter().min_by(|a, b| distance(a).total_cmp(&distance(b))) else {
            return self.start;
        };
        if under || (x * 2. < g.left + g.right) != g.backwards {
            g.bytes.start
        } else {
            g.bytes.end
        }
    }
}

pub(super) struct Selection {
    spot: TextSpot,
    identity: InstanceId,
    resources: u64,
    cached: Vec<u8>,
    lines: Vec<Line>,
    glyphs: Vec<Glyph>,
    unit: u8,
    anchor: Range<usize>,
    range: Range<usize>,
    press: Option<Point>,
    dragged: bool,
}

fn selectable(s: &Snapshot<'_, '_>, instance: u32) -> Option<(InstanceId, bool)> {
    let item = s.session.instances().get(instance as usize)?;
    let props = item.properties.slice(s.session.properties())?;
    let value = props.iter().rev().find(|p| p.key == SELECTABLE && p.action.is_none())?.value;
    let values = s.session.values();
    values.truth(value).ok()?.then(|| (item.identity, matches!(value, Value::String(id) if values.string(id).ok() == Some("all"))))
}

impl Selection {
    fn place(&mut self, metrics: &Measurements) -> Option<(f64, f64)> {
        let mut query = self.spot.instance.to_le_bytes().to_vec();
        metrics.hosted.as_ref()?.asker.ask_with(GLYPHS, &mut query, |answer| {
            packet(answer, |value| self.read(value))
        })
    }

    fn read(&mut self, value: Input<'_>) -> Option<(f64, f64)> {
        let spot = &self.spot;
        let &[height, line_height, rows] = list(value)? else { return None };
        let height = scalar(height)?;
        let top = spot.inner.y + ((spot.inner.height - height) / 2.).round().max(0.);
        let line_height = scalar(line_height)?;
        let mut lines = Vec::new();
        let mut glyphs = Vec::new();
        for &row in list(rows)? {
            let &[start, end, lead, width, mid, baseline, descent, end_x, parts] = list(row)? else { return None };
            let (start, end) = (integer(start)?, integer(end)?);
            spot.text.get(start..end)?;
            let first = glyphs.len();
            let mut next = start;
            for &part in list(parts)? {
                let &[a, b, left, right, Input::Bool(backwards)] = list(part)? else { return None };
                let bytes = integer(a)?..integer(b)?;
                if bytes.start != next || bytes.is_empty() || bytes.end > end || !spot.text.is_char_boundary(bytes.end) {
                    return None;
                }
                next = bytes.end;
                glyphs.push(Glyph { bytes, left: scalar(left)?, right: scalar(right)?, backwards });
            }
            let band = find_text::selection_band(scalar(baseline)?, line_height, scalar(descent)?, 0.);
            lines.push(Line {
                start, end, end_x: scalar(end_x)?, left: spot.inner.x + scalar(lead)?, width: scalar(width)?,
                middle: top + scalar(mid)?, y: top + band.y, height: band.height, glyphs: first..glyphs.len(),
            });
        }
        if self.lines != lines || self.glyphs != glyphs {
            self.lines = lines;
            self.glyphs = glyphs;
            self.cached.clear();
        }
        Some((top, height))
    }

    fn refresh(&mut self, snap: &Snapshot<'_, '_>, metrics: &Measurements) -> Option<()> {
        let instance = self.spot.instance;
        if selectable(snap, instance)?.0 != self.identity { return None }
        let spot = snap.layout.text_spot(snap.session, instance, Point::default()).ok()??;
        if spot.text != self.spot.text { return None }
        if spot.inner != self.spot.inner || spot.layout != self.spot.layout || snap.resources != self.resources {
            self.spot = spot;
            self.resources = snap.resources;
            self.place(metrics)?;
        }
        Some(())
    }

    fn line(&self, p: Point) -> Option<&Line> {
        let index = self.lines.windows(2).rposition(|pair| pair[0].middle + pair[1].middle <= 2. * p.y);
        self.lines.get(index.map_or(0, |i| i + 1))
    }

    fn span(&self, at: usize) -> Range<usize> {
        match self.unit {
            CHARACTER => at..at,
            WORD => shown_text::word(&self.spot.text, at, false).unwrap_or(at..at),
            PARAGRAPH => shown_text::paragraph(&self.spot.text, at, false),
            _ => 0..self.spot.text.len(),
        }
    }

    fn extend(&mut self, p: Point, shift: bool) {
        let Some(line) = self.line(p) else { return };
        let (anchor, reached) = if shift {
            if p.x >= line.left + line.width { return; }
            let at = line.offset(&self.glyphs, p.x, false);
            (&self.range, at..at)
        } else {
            (&self.anchor, self.span(line.offset(&self.glyphs, p.x, self.unit != CHARACTER)))
        };
        let range = union(anchor.clone(), reached);
        if self.range != range {
            self.range = range;
            self.cached.clear();
        }
    }

    fn encode(&self) -> Option<Vec<u8>> {
        let mut w = Writer(Vec::new());
        w.u32(self.spot.instance)?;
        let text = self.spot.text.get(self.range.clone())?;
        let start = self.spot.text[..self.range.start].encode_utf16().count();
        w.count(start)?;
        w.count(start + text.encode_utf16().count())?;
        w.string(text)?;
        if self.range.is_empty() {
            w.count(0)?;
            return Some(w.0);
        }
        let mut rects = Vec::new();
        for (i, line) in self.lines.iter().enumerate() {
            let mut spans: Vec<_> = self.glyphs[line.glyphs.clone()].iter()
                .filter(|g| self.range.contains(&g.bytes.start))
                .map(|g| g.left..g.right).collect();
            if spans.is_empty() && self.range.contains(&line.end)
                && self.lines.get(i + 1).is_some_and(|next| next.start > line.end)
            {
                spans.push(line.end_x..line.end_x);
            }
            spans.sort_by(|a, b| a.start.total_cmp(&b.start));
            spans.dedup_by(|next, last| {
                let joins = next.start - last.end < 0.01;
                if joins { last.end = last.end.max(next.end); }
                joins
            });
            for part in spans {
                rects.push([line.left + part.start, line.y, part.end - part.start, line.height]);
            }
        }
        w.count(rects.len())?;
        for rect in rects { w.floats(&rect)?; }
        Some(w.0)
    }
}

pub(super) fn check(selection: &mut Option<Selection>, snap: &Snapshot<'_, '_>, metrics: &Measurements) {
    if let Some(selected) = selection && selected.refresh(snap, metrics).is_none() {
        *selection = None;
    }
}

impl LivePage {
    fn press_text(&mut self, index: usize, point: Point, clicks: u32, shift: bool) -> Option<Selection> {
        let spot = self.metrics.presses.get_mut(index).and_then(Option::take);
        if shift && let Some(mut selection) = self.selection.take()
            && (!selection.range.is_empty() || spot.as_ref().is_some_and(|h| h.instance == selection.spot.instance))
        {
            if let Some(local) = self.page.text_point(point, selection.spot.instance) {
                selection.extend(local, true);
            }
            selection.press = None;
            return Some(selection);
        }
        let spot = spot?;
        let snap = self.page.snapshot().ok()?;
        let (identity, whole) = selectable(&snap, spot.instance)?;
        let unit = find_text::unit(clicks as isize, whole);
        let p = spot.point;
        let mut selection = Selection {
            spot, identity, resources: snap.resources, cached: Vec::new(), unit,
            lines: Vec::new(), glyphs: Vec::new(), anchor: 0..0, range: 0..0, press: Some(point), dragged: false,
        };
        let (top, height) = selection.place(&self.metrics)?;
        let line = selection.line(p)?;
        if !hit(p.x - line.left, p.y - top, line.width, height) { return None }
        let at = line.offset(&selection.glyphs, p.x, unit != CHARACTER);
        let link = if unit == WORD {
            selection.spot.link_range(snap.session.values(), at)
        } else { None };
        selection.anchor = link.unwrap_or_else(|| selection.span(at));
        selection.range = selection.anchor.clone();
        Some(selection)
    }

    pub(super) fn select_text(&mut self, events: &[TimedInput<'_>], modifiers: u32, w: &mut Writer) -> Option<()> {
        let mut copy = String::new();
        let mut index = 0;
        for input in events {
            match input.event {
                Control::ClickPress { point, clicks } => {
                    self.selection = self.press_text(index, point, clicks, modifiers & SHIFT != 0);
                    index += 1;
                }
                Control::MovePress { point, .. } => {
                    if let Some(s) = &mut self.selection && let Some(start) = s.press
                        && (s.dragged || (point.x - start.x).hypot(point.y - start.y) > 2.)
                        && let Some(local) = self.page.text_point(point, s.spot.instance)
                    {
                        s.dragged = true;
                        s.extend(local, false);
                    }
                }
                Control::Release { .. } | Control::CancelPress => {
                    if let Some(s) = &mut self.selection { s.press = None; }
                }
                Control::Key("c") if modifiers & (CONTROL | COMMAND) != 0 => {
                    if let Some(s) = &self.selection { copy = s.spot.text.get(s.range.clone())?.to_owned(); }
                }
                _ => {}
            }
        }
        self.metrics.presses.clear();
        if let Some(s) = &mut self.selection {
            if s.cached.is_empty() { s.cached = s.encode()?; }
            w.put(b"LPT1")?;
            w.string(&copy)?;
            w.put(&s.cached)?;
        }
        Some(())
    }
}
