use crate::scroll::ControlRect;

#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct Glyph {
    start: isize,
    length: isize,
    rect: ControlRect,
    line: isize,
}

impl Glyph {
    fn end(self) -> isize {
        self.start.saturating_add(self.length)
    }
}

pub fn segments(glyphs: &[Glyph]) -> Option<Vec<u8>> {
    let mut ranges = Vec::new();
    for &g in glyphs {
        if g.start < 0 || g.length <= 0 || g.end() > u32::MAX as isize {
            return None;
        }
        ranges.push((g.start, g.end()));
    }
    ranges.sort_unstable();
    let mut spans: Vec<(isize, isize)> = Vec::new();
    for (lo, hi) in ranges {
        if let Some(previous) = spans.last_mut()
            && previous.1 >= lo
        {
            previous.1 = previous.1.max(hi);
        } else {
            spans.push((lo, hi));
        }
    }
    let mut out = Vec::new();
    let mut push = |n: usize| out.extend_from_slice(&(n as u32).to_le_bytes());
    push(spans.len());
    for &(start, end) in &spans {
        push(start as usize);
        push((end - start) as usize);
    }
    if spans.len() > 1 {
        for g in glyphs {
            push(spans.partition_point(|&(_, end)| end <= g.start));
        }
    }
    Some(out)
}

pub fn visible(glyphs: &[Glyph], start: isize, length: isize, join: bool) -> Vec<Glyph> {
    if length <= 0 {
        return Vec::new();
    }
    let end = start.saturating_add(length);
    let mut found = glyphs
        .iter()
        .copied()
        .filter(|g| g.start < end && g.end() > start && g.length > 0 && g.rect.width > 0.)
        .collect::<Vec<_>>();
    if join {
        found.sort_by(|a, b| {
            a.line
                .cmp(&b.line)
                .then_with(|| a.rect.x.total_cmp(&b.rect.x))
        });
        found.dedup_by(|next, previous| {
            let r = &mut previous.rect;
            let s = next.rect;
            if next.line != previous.line || s.x > r.x + r.width + 0.5 {
                return false;
            }
            let bottom = (r.y + r.height).max(s.y + s.height);
            r.y = r.y.min(s.y);
            r.height = bottom - r.y;
            r.width = r.width.max(s.x + s.width - r.x);
            true
        });
    }
    found
}

pub fn unit(clicks: isize, whole: bool) -> u8 {
    if clicks < 2 {
        0
    } else if clicks == 3 {
        2
    } else if whole {
        3
    } else {
        1
    }
}

pub fn pressed(x: f64, y: f64, px: f64, py: f64) -> bool {
    (x.ceil() - px.ceil()).abs() <= 1. && (y.ceil() - py.round()).abs() <= 1.
}

pub fn origin(
    content: ControlRect,
    width: f64,
    height: f64,
    center: bool,
    end: bool,
) -> ControlRect {
    let free = content.width - width;
    let dx = if center {
        (free / 2.).round()
    } else if end {
        free
    } else {
        0.
    };
    ControlRect {
        x: content.x + dx.max(0.),
        y: content.y + ((content.height - height) / 2.).round().max(0.),
        width,
        height,
    }
}

pub fn omission(laid_out: bool, secret: bool, empty: bool, displayed: bool, plain: bool) -> u8 {
    if secret {
        0
    } else if !laid_out || !displayed && !empty {
        1
    } else if !displayed {
        0
    } else if !plain {
        2
    } else {
        3
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn hidden_gaps_do_not_join_and_bidirectional_glyphs_keep_visual_order() {
        let glyph = |start, x, line| Glyph {
            start,
            length: 1,
            rect: ControlRect {
                x,
                y: 0.,
                width: 1.,
                height: 1.,
            },
            line,
        };
        let input = [
            glyph(4, 0., 1),
            glyph(1, 1., 0),
            glyph(0, 0., 0),
            glyph(3, 1., 1),
        ];
        let ranges = segments(&input).unwrap();
        let rows = ranges
            .chunks_exact(4)
            .map(|b| u32::from_le_bytes(b.try_into().unwrap()))
            .collect::<Vec<_>>();
        assert_eq!(rows, [2, 0, 2, 3, 2, 1, 0, 0, 1]);
        let rects = visible(&input, 0, 5, true);
        assert_eq!(rects.len(), 2);
        assert_eq!((rects[0].line, rects[0].rect.width), (0, 2.));
        assert_eq!(visible(&input, 1, 3, false).len(), 2);
        assert!(visible(&input, 2, 1, false).is_empty());
    }
}

#[repr(C)]
#[derive(Default)]
pub struct Scan {
    end: isize,
    can_scan: bool,
    can_append: bool,
    done: bool,
    incomplete: bool,
}
pub fn scan(
    total: isize,
    processed: isize,
    rows: isize,
    glyphs: isize,
    results: isize,
    omitted: bool,
) -> Scan {
    let can_append = results < 16_384;
    let done = processed == total;
    Scan {
        end: processed.saturating_add(rows.clamp(1, 64)).min(total),
        can_scan: glyphs > 0 && can_append,
        can_append,
        done,
        incomplete: done && omitted,
    }
}
pub fn supports(code: u8, pager: bool, width: f64, height: f64) -> bool {
    use loom_runtime::layout::tree::Kind::{self, *};
    match Kind::from_code(code) {
        Some(
            List | HList | Group | Bind | Conditional | ForEach | VStack | HStack | ZStack | Spacer
            | Rect | Circle | Divider | Text | Button | Svg | Slider | RadialProgress,
        ) => true,
        Some(HScroll) => !pager,
        Some(Image | Media) => width.is_finite() && height.is_finite(),
        _ => false,
    }
}

#[cfg(test)]
mod scan_tests {
    use super::*;
    #[test]
    fn scan_budget_and_omitted_rows() {
        let pending = scan(110, 10, 100, 1, 16_383, true);
        assert!(pending.can_scan && pending.can_append && !pending.done);
        assert_eq!(pending.end, 74);
        let empty = scan(55, 54, 0, 0, 99, false);
        assert_eq!(empty.end, 55);
        assert!(!empty.can_scan && empty.can_append);
        let final_row = scan(55, 55, 8, 1, 16_384, true);
        assert!(final_row.done && final_row.incomplete && !final_row.can_append);
        assert!(supports(4, false, 4., 4.));
        assert!(!supports(4, false, f64::NAN, 4.));
        assert!(!supports(30, true, 4., 4.));
    }
}

#[repr(C)]
#[derive(Default)]
pub struct SelectionPress {
    clear: bool,
    enabled: bool,
    respond: bool,
    anchor: bool,
    whole: bool,
    words: bool,
    multiple: bool,
    extend: bool,
}

pub fn selection(
    clicks: isize,
    shift: bool,
    native: bool,
    disabled: bool,
    whole: bool,
) -> SelectionPress {
    SelectionPress {
        clear: !shift,
        enabled: !native || !disabled,
        respond: !native || !shift,
        anchor: !shift,
        whole: clicks == 2 && whole,
        words: clicks == 2,
        multiple: clicks >= 2,
        extend: shift && clicks == 1,
    }
}

pub fn select_piece(
    selected: (isize, isize),
    line: isize,
    range: (isize, isize),
    anchor: (isize, isize),
    cursor: (isize, isize),
) -> Option<(isize, isize)> {
    let (first, last) = if cursor.0 < anchor.0 {
        (cursor, anchor)
    } else {
        (anchor, cursor)
    };
    let start = if line == first.0 { first.1 } else { range.0 };
    let end = if line == last.0 { last.1 } else { range.1 };
    if start == end {
        return Some(selected);
    }
    let total = selected
        .1
        .checked_sub(selected.0)?
        .checked_add(end.max(start).checked_sub(end.min(start))?)?;
    let lower = selected.0.min(start.min(end));
    Some((lower, lower.checked_add(total)?))
}

#[cfg(test)]
mod selection_tests {
    use super::*;
    #[test]
    fn backwards_multi_line_drag_counts_only_shown_characters() {
        let empty = (isize::MAX, isize::MAX);
        let first = select_piece(empty, 1, (6, 10), (1, 9), (0, 2)).unwrap();
        assert_eq!(first, (6, 9));
        assert_eq!(select_piece(first, 0, (0, 5), (1, 9), (0, 2)), Some((2, 8)));
        assert_eq!(select_piece(empty, 0, (0, 5), (0, 2), (0, 2)), Some(empty));
        assert_eq!(select_piece(empty, 0, (0, 5), (0, 4), (0, 1)), Some((1, 4)));
    }
}

#[repr(C)]
#[derive(Default)]
pub struct Clip {
    scrolled: bool,
    action: u8,
}

pub fn clip(
    plain: bool,
    root: bool,
    clips: bool,
    scroll: bool,
    scrolled: bool,
    viewport: bool,
    radius: f64,
) -> Clip {
    let scrolled = scrolled || scroll;
    let holds = !scroll && !(root && scrolled);
    let cut = clips && (viewport || holds);
    let action = if !plain || (cut && radius != 0.) {
        0
    } else if cut {
        2
    } else {
        1
    };
    Clip { scrolled, action }
}

pub fn clipped(
    mut rect: ControlRect,
    clip: ControlRect,
    x: f64,
    y: f64,
    glyph: bool,
) -> ControlRect {
    rect.x += x;
    rect.y += y;
    let empty = ControlRect {
        width: -1.,
        ..Default::default()
    };
    if glyph && rect.width == 0. {
        let y = rect.y + rect.height * 0.5;
        return if rect.x >= clip.x
            && rect.x < clip.x + clip.width
            && y >= clip.y
            && y < clip.y + clip.height
        {
            rect
        } else {
            empty
        };
    }
    let x = rect.x.max(clip.x);
    let y = rect.y.max(clip.y);
    let width = (rect.x + rect.width).min(clip.x + clip.width) - x;
    let height = (rect.y + rect.height).min(clip.y + clip.height) - y;
    if width > 0. && height > 0. {
        ControlRect {
            x,
            y,
            width,
            height,
        }
    } else {
        empty
    }
}

#[repr(C)]
#[derive(Default)]
pub struct Visit {
    visit: bool,
    missing: bool,
    read: bool,
}

pub fn visit(
    budget: isize,
    hidden: bool,
    opacity: f64,
    lazy: bool,
    children: isize,
    rows: isize,
    text: bool,
) -> Visit {
    let visit = budget >= 0 && !hidden && opacity > 0.;
    Visit {
        visit,
        missing: visit && lazy && children < rows,
        read: visit && text,
    }
}

pub fn center(mid: f64, view: f64, content: f64, offset: f64) -> f64 {
    loom_motion::clamped(mid - view / 2., (content - view).max(0.)) - offset
}

#[cfg(test)]
mod clip_tests {
    use super::*;
    #[test]
    fn document_scope_ignores_scrolling_masks_but_highlights_obey_them() {
        let document = clip(true, false, true, true, false, false, 0.);
        assert!(document.scrolled);
        assert_eq!(document.action, 1);
        assert_eq!(
            clip(true, true, true, false, document.scrolled, false, 0.).action,
            1
        );
        assert_eq!(
            clip(true, true, true, false, document.scrolled, true, 0.).action,
            2
        );
        assert_eq!(clip(true, true, true, false, false, true, 4.).action, 0);
        let limit = ControlRect {
            x: 0.,
            y: 0.,
            width: 30.,
            height: 20.,
        };
        let caret = ControlRect { width: 0., ..limit };
        assert_eq!(clipped(caret, limit, 29., 0., true).width, 0.);
        assert!(clipped(caret, limit, 30., 0., true).width < 0.);
        assert_eq!(clipped(limit, limit, -5., 0., false).width, 25.);
    }
}

#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct Mark {
    rect: ControlRect,
    radius: f64,
    kind: u64,
}
type Pair = (f64, f64);
fn mid_y(r: ControlRect) -> f64 {
    r.y + r.height * 0.5
}
fn groups(rects: &[ControlRect], min_width: f64) -> Vec<Mark> {
    let mut sorted = rects
        .iter()
        .copied()
        .filter_map(|mut r| {
            if r.height <= 0.
                || ![r.x, r.y, r.x + r.width, r.y + r.height]
                    .into_iter()
                    .all(f64::is_finite)
            {
                return None;
            }
            r.width = r.width.max(min_width);
            Some(Mark {
                rect: r,
                kind: 1,
                ..Mark::default()
            })
        })
        .collect::<Vec<_>>();
    sorted.sort_by(|a, b| mid_y(a.rect).total_cmp(&mid_y(b.rect)));
    for i in 1..sorted.len() {
        let (previous, next) = sorted.split_at_mut(i);
        let a = &mut previous[i - 1].rect;
        let r = &mut next[0].rect;
        let end = a.y + a.height;
        if r.y - end <= a.height.min(r.height) * 0.5
            && r.x < a.x + a.width
            && r.x + r.width > a.x
            && mid_y(*r) > mid_y(*a)
        {
            let middle = ((end + r.y) / 2.).max(mid_y(*a)).min(mid_y(*r));
            a.height = middle - a.y;
            r.height = (r.y + r.height) - middle;
            r.y = middle;
            next[0].kind = 0;
        }
    }
    sorted
}
fn at(p: Pair) -> Mark {
    Mark {
        rect: ControlRect {
            x: p.0,
            y: p.1,
            ..ControlRect::default()
        },
        ..Mark::default()
    }
}
fn cross(a: Pair, b: Pair, c: Pair) -> f64 {
    (b.0 - a.0) * (c.1 - b.1) - (b.1 - a.1) * (c.0 - b.0)
}
fn outline(rects: &[ControlRect]) -> Vec<Mark> {
    let distinct = |a: Pair, b: Pair| (a.0 - b.0).abs() > 0.001 || (a.1 - b.1).abs() > 0.001;
    let mut pts = Vec::with_capacity(rects.len() * 4);
    for p in rects
        .iter()
        .flat_map(|r| [(r.x + r.width, r.y), (r.x + r.width, r.y + r.height)])
        .chain(
            rects
                .iter()
                .rev()
                .flat_map(|r| [(r.x, r.y + r.height), (r.x, r.y)]),
        )
    {
        if pts.last().is_none_or(|&last| distinct(last, p)) {
            pts.push(p);
        }
    }
    if pts.len() > 1 && !distinct(pts[0], pts[pts.len() - 1]) {
        pts.pop();
    }
    let mut changed = true;
    while changed && pts.len() > 3 {
        changed = false;
        let n = pts.len();
        let mut kept = 0;
        for i in 0..n {
            let a = pts[if kept == 0 { n - 1 } else { kept - 1 }];
            let c = pts[if i + 1 == n { 0 } else { i + 1 }];
            if n - i + kept > 3 && cross(a, pts[i], c).abs() <= 0.0001 {
                changed = true;
            } else {
                pts[kept] = pts[i];
                kept += 1;
            }
        }
        pts.truncate(kept);
    }
    pts.into_iter().map(at).collect()
}
fn outline_segments(input: &[ControlRect], outer: f64, inner: f64) -> Vec<Mark> {
    let n = input.len();
    if n < 3 {
        return Vec::new();
    }
    let point = |i: usize| (input[i].x, input[i].y);
    let distance = |a: Pair, b: Pair| (a.0 - b.0).hypot(a.1 - b.1);
    let mut result = Vec::with_capacity(n + 2);
    let first = point(0);
    let last = point(n - 1);
    result.push(at(((first.0 + last.0) / 2., (first.1 + last.1) / 2.)));
    for i in 0..n {
        let (a, b, c) = (point((i + n - 1) % n), point(i), point((i + 1) % n));
        let radius = if cross(a, b, c) > 0. { outer } else { inner }
            .min(distance(a, b) / 2.)
            .min(distance(b, c) / 2.);
        result.push(Mark {
            rect: ControlRect {
                x: b.0,
                y: b.1,
                width: c.0,
                height: c.1,
            },
            radius,
            kind: if radius > 0.01 { 2 } else { 1 },
        });
    }
    result.push(Mark {
        kind: 3,
        ..Mark::default()
    });
    result
}
pub fn marks(kind: u8, rects: &[ControlRect], a: f64, b: f64) -> Vec<Mark> {
    match kind {
        0 => groups(rects, a),
        1 => outline(rects),
        2 => outline_segments(rects, a, b),
        _ => Vec::new(),
    }
}
pub fn selection_band(baseline: f64, height: f64, descent: f64, leading: f64) -> ControlRect {
    ControlRect {
        y: baseline - height + height * 0.12,
        height: height + (descent - leading).ceil(),
        ..ControlRect::default()
    }
}

#[cfg(test)]
mod mark_tests {
    use super::*;
    #[test]
    fn adjoining_lines_form_a_single_rounded_rectangle() {
        let r = ControlRect {
            x: 3.,
            y: 7.,
            width: 10.,
            height: 20.,
        };
        let rects = [
            ControlRect { y: 28., ..r },
            r,
            ControlRect {
                x: f64::INFINITY,
                ..r
            },
        ];
        let grouped = groups(&rects, 2.);
        assert_eq!(grouped.len(), 2);
        assert_eq!(grouped[0].kind, 1);
        assert_eq!(grouped[1].kind, 0);
        assert_eq!(grouped[1].rect.y, 27.5);
        let points = outline(&[grouped[0].rect, grouped[1].rect]);
        assert_eq!(points.len(), 4);
        let path = outline_segments(&points.iter().map(|p| p.rect).collect::<Vec<_>>(), 8., 3.);
        assert_eq!(path.len(), 6);
        assert_eq!(path[1].radius, 5.);
        assert_eq!(path[5].kind, 3);
    }
}

use loom_runtime::controls::shown_text;
pub fn set_selection(
    element: bool,
    permitted: bool,
    start: isize,
    length: isize,
    limit: isize,
) -> u8 {
    if !element {
        return 1;
    }
    if !permitted {
        return 0;
    }
    if start == isize::MAX {
        return 1;
    }
    if shown_text::holds(start, length, limit) {
        2
    } else {
        0
    }
}
pub fn menu_kind(text: bool, hidden: bool, local: bool, parent: bool, selectable: bool) -> u8 {
    if !text || hidden {
        0
    } else if local || parent {
        1
    } else if selectable {
        2
    } else {
        0
    }
}
#[repr(C)]
#[derive(Default)]
pub struct CopyPlan {
    source: u8,
    all: bool,
    attributed: bool,
}
pub fn copy_plan(
    anywhere: bool,
    start: isize,
    length: isize,
    limit: isize,
    link: bool,
    header: bool,
    selection: bool,
    native: bool,
) -> CopyPlan {
    let source = if length > 0 && shown_text::holds(start, length, limit) {
        1
    } else if link {
        2
    } else if anywhere {
        3
    } else {
        0
    };
    CopyPlan {
        source,
        all: !selection && !header,
        attributed: !native && !header,
    }
}
#[cfg(test)]
mod copy_tests {
    use super::*;
    #[test]
    fn selection_precedes_a_link_and_a_word() {
        let plan = |start, link| copy_plan(true, start, 2, 4, link, false, false, false);
        assert_eq!(plan(1, true).source, 1);
        assert_eq!(plan(3, true).source, 2);
        assert_eq!(plan(isize::MAX, false).source, 3);
        let no = copy_plan(false, 0, 0, 4, false, true, false, false);
        assert!(!no.attributed && !no.all && no.source == 0);
        assert_eq!(set_selection(true, false, 0, 4, 4), 0);
        assert_eq!(set_selection(false, false, 0, 4, 4), 1);
        assert_eq!(set_selection(true, true, 3, 2, 4), 0);
        assert_eq!(set_selection(true, true, 0, 4, 4), 2);
    }
}

pub fn walk(
    processed: isize,
    total: isize,
    first: isize,
    rows: isize,
    glyphs: isize,
    results: isize,
    now: f64,
    deadline: f64,
) -> isize {
    let policy = scan(total, first, rows, glyphs, results, false);
    if processed >= policy.end {
        return -1;
    }
    if processed > first && now >= deadline {
        return -2;
    }
    if !policy.can_scan {
        return -3;
    }
    processed
}

pub fn within(start: isize, count: isize, offset: isize, length: isize, total: isize) -> isize {
    if !shown_text::holds(offset, length, total) {
        return -1;
    }
    offset
        .checked_sub(start)
        .filter(|&i| shown_text::holds(i, length, count))
        .unwrap_or(-1)
}
#[cfg(test)]
mod walk_tests {
    use super::*;
    #[test]
    fn pauses_before_charging_the_next_projection() {
        let next = |index, now, glyphs| walk(index, 100, 7, 4, glyphs, 1, now, 1.);
        assert_eq!(next(7, 1., 100), 7);
        assert_eq!(next(8, 1., 0), -2);
        assert_eq!(next(8, 0., 0), -3);
        assert_eq!(next(11, 2., 0), -1);
        assert_eq!(walk(7, 30, 7, 8, 1, 16384, 0., 1.), -3);
    }
    #[test]
    fn scrolled_matches_must_still_fit_the_segment_and_current_text() {
        assert_eq!(within(4, 6, 8, 2, 10), 4);
        assert_eq!(within(4, 6, 8, 2, 9), -1);
        assert_eq!(within(4, 6, 9, 2, 12), -1);
        assert_eq!(within(4, 6, 3, 2, 12), -1);
        assert_eq!(within(isize::MIN, 6, 3, 2, 12), -1);
    }
}

#[repr(C)]
#[derive(Default)]
pub struct Release {
    pub multiple: bool,
    pub compare: bool,
    pub extend: bool,
    pub seek: bool,
    pub handled: bool,
}
pub fn release(
    clicks: isize,
    shift: bool,
    native: bool,
    anchored: bool,
    pressed: bool,
    same: bool,
    length: isize,
    selected: bool,
) -> Release {
    let press = selection(clicks, shift, native, false, false);
    Release {
        multiple: press.multiple,
        compare: press.words && pressed && same && length > 0,
        extend: press.extend && selected,
        seek: native && !anchored,
        handled: selected || anchored,
    }
}
pub fn copy_source(hosted: bool, paragraph: bool, original: bool, matching: bool) -> u8 {
    if original && matching {
        1
    } else if hosted && paragraph {
        2
    } else {
        0
    }
}
pub fn copy_links(library: bool, markdown: bool) -> u8 {
    if library {
        1
    } else if markdown {
        2
    } else {
        0
    }
}
pub fn menu_passive(text: bool, selectable: bool, disabled: bool, direct: bool) -> bool {
    text && !selectable && !disabled && direct
}
#[cfg(test)]
mod copying_tests {
    use super::*;
    #[test]
    fn original_formatting_requires_the_exact_displayed_text() {
        assert_eq!(copy_source(true, true, true, true), 1);
        assert_eq!(copy_source(true, true, true, false), 2);
        assert_eq!(copy_source(false, true, true, false), 0);
        assert_eq!(copy_links(false, true), 2);
        assert_eq!(copy_links(true, true), 1);
    }
    #[test]
    fn release_distinguishes_dragged_words_from_extension() {
        let words = release(2, false, true, true, true, true, 4, true);
        assert!(words.compare && words.handled && !words.extend);
        let shift = release(1, true, true, false, false, true, 2, true);
        assert!(shift.extend && shift.seek && !shift.compare);
        assert!(!release(1, true, false, false, false, false, 0, false).handled);
    }
}

pub fn simple_text(page: u64) -> bool {
    use loom_runtime::layout::tree::Kind::{self, *};
    crate::with_page_snapshot(page, |s| {
        let tree = &s.session.document().tree;
        tree.nodes.iter().all(|n| {
            matches!(
                Kind::from_code(n.kind),
                Some(Text | VStack | HStack | ZStack | Spacer | Rect)
            )
        }) && !tree.properties.iter().any(|p| {
            matches!(
                p.key,
                241 | 125 | 79 | 42 | 47 | 46 | 146 | 147 | 135 | 84 | 72 | 173 | 149
            )
        })
    })
    .unwrap_or(false)
}
pub fn ready(
    live: bool,
    deferred: bool,
    simple: bool,
    rows: bool,
    pending: bool,
    working: bool,
) -> bool {
    live && deferred && simple && !rows && !pending && !working
}
pub fn plane(
    hidden: bool,
    opacity: f64,
    mask: bool,
    shader: bool,
    filters: bool,
    affine: bool,
    identity: bool,
) -> bool {
    !hidden && opacity > 0. && !mask && !shader && !filters && affine && identity
}
pub fn supported_node(
    count: usize,
    kind: u8,
    pager: bool,
    width: f64,
    height: f64,
    plain: bool,
    has_runs: bool,
) -> u8 {
    use loom_runtime::layout::tree::Kind;
    if count > 2048 || !plain || !supports(kind, pager, width, height) {
        0
    } else if Kind::from_code(kind) == Some(Kind::Text) && has_runs {
        2
    } else {
        1
    }
}
#[cfg(test)]
mod displayed_tests {
    use super::*;
    #[test]
    fn pending_rows_cannot_be_searched_as_the_previous_display() {
        assert!(ready(true, true, true, false, false, false));
        assert!(!ready(true, true, true, true, false, false));
        assert!(!ready(true, true, true, false, true, false));
        assert!(plane(false, 1., false, false, false, true, true));
        assert!(!plane(false, 1., true, false, false, true, true));
        assert!(!plane(true, 1., false, false, false, true, true));
    }
    #[test]
    fn rich_text_checks_every_image_and_rejects_host_content() {
        let check = |n, runs| {
            supported_node(
                n,
                loom_runtime::layout::tree::Kind::Text as u8,
                false,
                0.,
                0.,
                true,
                runs,
            )
        };
        assert_eq!(check(2048, true), 2);
        assert_eq!(check(2048, false), 1);
        assert_eq!(check(2049, false), 0);
    }
}

pub fn copier(after: u8, rich: bool, plain: bool) -> u8 {
    if after == 0 && rich { 1 }
    else if after <= 1 && plain { 2 }
    else { 0 }
}

#[test]
fn copying_tries_the_rich_handler_before_plain_text_and_then_the_host() {
    assert_eq!(copier(0,true,true),1);
    assert_eq!(copier(0,false,true),2);
    assert_eq!(copier(1,true,true),2);
    assert_eq!(copier(1,true,false),0);
    assert_eq!(copier(2,true,true),0);
}

#[repr(C)]
#[derive(Clone, Copy, Default, PartialEq, Eq)]
pub struct Match {
    generation: [u8; 16],
    index: isize,
    start: isize,
    length: isize,
}

pub fn accepts(hits: &[Match], current: Match, lengths: &[i64]) -> bool {
    let mut found = current.index < 0;
    for hit in hits {
        let Some(&limit) = lengths.get(hit.index as usize) else { return false };
        if hit.generation != current.generation || hit.length <= 0 || !loom_runtime::controls::shown_text::holds(hit.start,hit.length,limit as isize) {
            return false;
        }
        found |= *hit == current;
    }
    found
}

pub fn runs(hits: &[Match], ends: &mut [i64]) -> usize {
    let mut used = 0;
    for (i, hit) in hits.iter().enumerate() {
        if hits.get(i+1).is_none_or(|next| next.index != hit.index || next.generation != hit.generation) {
            ends[used] = (i+1) as i64;
            used += 1;
        }
    }
    used
}

#[test]
fn runs_keep_search_order_and_refuse_stale_generations() {
    let a = Match { length: 1, ..Default::default() };
    let b = Match { index: 1, ..a };
    let c = Match { generation: [1;16], ..a };
    let mut ends = [0;5];
    assert_eq!(runs(&[a,a,b,a,c], &mut ends),4);
    assert_eq!(ends,[2,3,4,5,0]);
    assert!(accepts(&[a,b], b, &[1,2]));
    assert!(!accepts(&[a,b], c, &[1,2]));
    assert!(!accepts(&[a,c], a, &[1]));
    assert!(!accepts(&[a,b], b, &[1]));
    assert!(!accepts(&[a,b], Match {start:1,..b}, &[1,2]));
    assert!(!accepts(&[a,b], a, &[0,2]));
}
