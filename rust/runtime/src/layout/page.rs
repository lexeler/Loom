use super::box_model::Size;
use super::engine::{Layout, Measurer, TextAnswer};
use super::flights::Flights;
use super::geometry::{Report, Target};
use super::legend::Legend;
use super::shapes;
use super::rows::NONE_ROW;
use super::style::{Input, LayoutStyle, flag};
use super::tree::{EMPTY_REVEAL, Kind, NIL, ParentChange, Tree, bit};
use super::window::{Asked, Margins, Pin, PinnedRow};
use crate::hashing::{Map, WordHasher};
use crate::display::{
    Defaults, EffectTable, Effects, GradientSpace, GradientSpaces, HostWallpaper, Ink,
    MotionLimits, Movers, Paint, Pose, Reach, Theme,
};
use crate::identity::InstanceId;
use crate::model::Value;
use crate::session::{Edit, EvaluatedProperty, Instance, RowFacts, RowInputs, Session};
use std::collections::hash_map::Entry;
use crate::values::{Error, Result, Values};
use std::hash::{Hash, Hasher};
use std::ops::Range;
use std::sync::atomic::{AtomicU64, Ordering};

const TEXT: u16 = 0;
const VALUE: u16 = 30;
const ID: u16 = 48;
const VERTICAL: u16 = 188;
const LINE_WIDTH: u16 = 119;
const LINEAR: u16 = 169;
const LINE_LIMIT: u16 = 27;
const IMAGE: u16 = 29;
const ELASTIC: u16 = 225;
const BINDING: u16 = 37;
const STEPS: u16 = 65;
const CONTENT_INSETS: u16 = 245;
const SERIES: u16 = 207;
const CHART_OPTIONS: u16 = 211;
const GLASS_WAVE: u16 = 279;
const SPANS: u16 = 125;
const MAX_SPANS: usize = 512;
const PAINT_ONLY: [u64; 5] = [
    0x6dcffc39c0fe0000,
    0xc03e6001fffffff1,
    0x27ff6fbfe33c0787,
    0xea8ffffe7e377fc6,
    0x33bf7e5d8c,
];

pub fn affects_layout(key: u16) -> bool {
    PAINT_ONLY
        .get(key as usize / 64)
        .is_none_or(|word| word >> (key % 64) & 1 == 0)
}

pub(crate) fn input<'a>(values: Values<'a>, value: Value) -> Result<Input<'a>> {
    Ok(match value {
        Value::Null => Input::Null,
        Value::Bool(v) => Input::Bool(v),
        Value::Int(v) => Input::Int(v),
        Value::Double(v) => Input::Double(v),
        Value::String(id) => Input::Text(values.string(id)?),
        other => Input::Aggregate {
            empty: !values.truth(other)?,
        },
    })
}

pub(super) struct Learned {
    pub facts: RowFacts,
    edit: Option<Edit>,
    revision: u64,
    version: u64,
}

#[derive(Clone, Copy, PartialEq)]
pub(super) struct Rest {
    revision: u64,
    edits: [u64; 3],
    numbers: [u64; 6],
    flags: [bool; 5],
}

#[derive(Clone, Copy, PartialEq)]
pub(super) struct LayoutKey {
    revision: u64,
    numbers: [u64; 5],
    flags: [bool; 5],
}

#[derive(Default)]
pub(super) struct ScrollScratch {
    pub(super) held: Vec<Pin>,
    pub(super) pins: Vec<Pin>,
    pub(super) pin_pool: Vec<Vec<PinnedRow>>,
    pub(super) survivor_places: Vec<(usize, f64)>,
    pub(super) survivor_starts: Vec<f64>,
    pub(super) kept: Vec<u32>,
    pub(super) built: Vec<u32>,
    pub(super) asked: Vec<Asked>,
    pub(super) reports: Vec<Report>,
    pub(super) splice_buf: Vec<u32>,
    pub(super) join_kept: Vec<u32>,
    pub(super) join_fresh: Vec<u32>,
    pub(super) join_removed: Vec<u32>,
    pub(super) joined_fresh: Vec<Range<usize>>,
    pub(super) joined_lists: Vec<u32>,
}

#[derive(Default)]
struct Dirty {
    revision: u64,
    some: Vec<u32>,
    pub(super) elements: Vec<u32>,
    rows: bool,
    all: bool,
}

#[derive(Clone, Copy)]
pub(super) struct Bound {
    pub(super) identity: InstanceId,
    pub(super) node: u32,
    pub(super) instance: u32,
    pub(super) content: u64,
    font: u64,
    new_for_drawing: bool,
    dynamic_layer: bool,
}

pub struct TextItem<'a> {
    pub text: &'a str,
    pub line_limit: i64,
    pub instance: u32,
}

pub trait TextHost {
    fn segment_width(&mut self, _label: &str, _size: f32) -> Option<f64> { None }
    fn text(&mut self, item: TextItem<'_>, max_width: f64) -> TextAnswer;
    fn styled_text(&mut self, item: TextItem<'_>, width: f64, _: Values<'_>, _: &[EvaluatedProperty]) -> TextAnswer {
        self.text(item, width)
    }
    fn image(&mut self, name: &str) -> Size;
    fn page_text(&mut self, item: TextItem<'_>, width: f64, session: &Session<'_>, props: &[EvaluatedProperty], _spans: Value) -> TextAnswer {
        self.styled_text(item, width, session.values(), props)
    }
    fn page_image(&mut self, item: ImageItem<'_>, _: &Session<'_>) -> Size {
        self.image(item.name)
    }
    fn text_broke(&mut self, _: InstanceId) -> Option<bool> {
        None
    }
    fn first_baseline(&mut self, _: InstanceId) -> Option<f64> {
        None
    }
    fn field_prompt(&mut self, _item: TextItem<'_>, _width: f64, _: &Session<'_>, _: &[EvaluatedProperty]) -> Option<TextAnswer> {
        None
    }
    fn field_baseline(&mut self, _: &Session<'_>, _instance: u32, _height: f64) -> Option<f64> {
        None
    }
}

pub struct ImageItem<'a> {
    pub name: &'a str,
    pub width: Option<f64>,
    pub height: Option<f64>,
    pub instance: u32,
}

pub struct PageLayout {
    pub layout: Layout,
    pub row_keep: Option<f64>,
    pub theme: Theme,
    pub(crate) defaults: Defaults,
    pub(crate) wallpaper: (HostWallpaper, i64),
    pub(crate) spaces: GradientSpaces,
    pub(crate) outline: Option<super::focus_outline::FocusOutline>,
    worn: u64,
    pub(super) passes: u64,
    pub(super) rested: Option<Rest>,
    pub(super) laid: Option<LayoutKey>,
    pub(super) scratch: ScrollScratch,
    serial: u64,
    pub(crate) paints: Vec<Paint>,
    pub(crate) raised: usize,
    pub(crate) reaches: Vec<Reach>,
    pub(crate) turn: u64,
    pub(crate) effects: EffectTable,
    pub(crate) chart_widths: [f64; 8],
    pub(crate) segment_widths: Map<u32, Vec<f64>>,
    pub(crate) movers: Movers,
    pub(crate) row_flights: Vec<crate::display::RowFlight>,
    pub(crate) matching: crate::display::Matches,
    pub(crate) image_fades: crate::display::ImageFades,
    pub(crate) text_morphs: crate::display::TextMorphs,
    pub(crate) watched: Map<u32, crate::display::Watched>,
    pub(crate) entrances: crate::display::Entrances,
    pub(crate) pinned: Vec<(u32, Vec<super::window::PinnedRow>)>,
    pub structural_animation: f64,
    pub(crate) sprite_notes: Vec<crate::display::SpriteNote>,
    pub(crate) physics_trust: crate::model::Trust,
    pub(crate) limits: MotionLimits,
    pub(crate) poses: Map<u32, Pose>,
    pub(crate) pictures: usize,
    pub(super) root: u32,
    pub(super) bound: Vec<Bound>,
    pub(super) elements: Vec<u32>,
    pub(super) by_identity: Map<InstanceId, u32>,
    pub(super) first_child: Vec<u32>,
    pub(super) next_sibling: Vec<u32>,
    pub(super) last_child: Vec<u32>,
    pub(super) children: Vec<u32>,
    pub(super) removed: Vec<u32>,
    pub(super) flights: Flights,
    pub(super) lists: Vec<u32>,
    pub(super) margins: Margins,
    keys: Map<u32, (u64, Vec<u64>)>,
    pub(super) targets: Vec<Target>,
    pub(super) facts: Map<InstanceId, Learned>,
    inputs: Map<u32, RowInputs>,
    const_inks: Vec<[Ink; 2]>,
    const_inks_gen: u64,
    pub(super) learned: u64,
    versions: u64,
    relearned: bool,
    dirty: Dirty,
    pub(super) revision: u64,
}

static PAGES: AtomicU64 = AtomicU64::new(1);

impl Default for PageLayout {
    fn default() -> Self {
        Self {
            layout: Layout::default(),
            row_keep: None,
            theme: Theme::standard(false),
            defaults: Defaults::default(),
            wallpaper: Default::default(),
            spaces: Default::default(),
            outline: None,
            worn: 0,
            passes: 0,
            rested: None,
            laid: None,
            scratch: ScrollScratch::default(),
            serial: PAGES.fetch_add(1, Ordering::Relaxed),
            paints: Vec::new(),
            raised: 0,
            reaches: Vec::new(),
            effects: EffectTable::default(),
            chart_widths: [0.; 8],
            segment_widths: Map::default(),
            movers: Movers::default(),
            row_flights: Vec::new(),
            matching: Default::default(),
            image_fades: Default::default(),
            text_morphs: Default::default(),
            watched: Default::default(),
            entrances: Default::default(),
            pinned: Vec::new(),
            structural_animation: 0.0,
            sprite_notes: Vec::new(),
            physics_trust: crate::model::Trust::Untrusted,
            limits: MotionLimits::TRUSTED,
            turn: 0,
            poses: Map::default(),
            pictures: 0,
            root: NIL,
            bound: Vec::new(),
            elements: Vec::new(),
            by_identity: Map::default(),
            first_child: Vec::new(),
            next_sibling: Vec::new(),
            last_child: Vec::new(),
            children: Vec::new(),
            removed: Vec::new(),
            flights: Flights::default(),
            lists: Vec::new(),
            margins: Margins::default(),
            keys: Map::default(),
            targets: Vec::new(),
            facts: Map::default(),
            inputs: Map::default(),
            const_inks: Vec::new(),
            const_inks_gen: 0,
            learned: 0,
            versions: 0,
            relearned: false,
            dirty: Dirty::default(),
            revision: 0,
        }
    }
}

struct Described {
    transition: Option<crate::model::StringId>,
    matched_id: Option<crate::model::StringId>,
    effects: Option<Effects>,
    style: LayoutStyle,
    style_touched: bool,
    content: u64,
    font: u64,
    value: f64,
    elastic: bool,
    insets: [f64; 2],
    paint: Paint,
    pose: Pose,
    legend: Option<Legend>,
    name: u32,
    target: u32,
}

fn insets(values: Values<'_>, value: Value) -> Result<[f64; 2]> {
    let mut found = [0.0; 2];
    if let Value::Record(id) = value {
        let (keys, fields) = values.record(id)?;
        for (&key, &field) in keys.iter().zip(fields) {
            let at = match values.string(key)? {
                "top" => 0,
                "bottom" => 1,
                _ => continue,
            };
            let length = input(values, field)?.finite();
            found[at] = if length.is_nan() { 0.0 } else { length };
        }
    }
    Ok(found)
}

fn describe(
    index: usize,
    session: &Session<'_>,
    theme: &mut Theme,
    const_inks: &mut Vec<[Ink; 2]>,
    kind: Kind,
    props: &[EvaluatedProperty],
    limits: &MotionLimits,
) -> Result<Described> {
    let values = session.values();
    let mut paint = Paint::default();
    let mut pose = Pose::default();
    let mut style = LayoutStyle::default();
    let mut style_touched = false;
    let mut hasher = WordHasher::default();
    let mut transition = None;
    let mut matched_id = None;
    let mut value = 0.0;
    let mut elastic = false;
    let mut edges = [0.0; 2];
    let mut legend = None;
    let mut loading_chart = None;
    let mut pointer_color = None;
    let (mut name, mut target) = (NIL, EMPTY_REVEAL);
    let mut wave = Value::Null;
    let mut has_effects = matches!(kind, Kind::PieChart | Kind::Slider | Kind::Progress | Kind::Toggle | Kind::InfiniteProgress | Kind::RadialProgress | Kind::VoiceBlob | Kind::Segments);
    let mut font = WordHasher::default();
    let (mut is_vertical, mut is_line, mut has_width) = (false, false, false);
    for prop in props.iter().filter(|p| p.action.is_none()) {
        if paint.apply_color(theme, const_inks, values, prop.key, prop.value)? {
            continue;
        }
        if matches!(prop.key, 24..=26 | 53 | 107 | 108 | 172 | 256) {
            prop.key.hash(&mut font);
            hash_value(values, prop.value, &mut font, 0)?;
        }
        let v = input(values, prop.value)?;
        has_effects |= Effects::triggers(kind, prop.key, prop.value, v);
        is_vertical |= prop.key == VERTICAL && v.truthy();
        has_width |= prop.key == LINE_WIDTH && v.double().is_some();
        is_line |= prop.key == LINEAR && v != Input::Null;
        if Pose::has(prop.key) {
            pose.apply(prop.key, v);
        } else {
            paint.apply(prop.key, v);
        }
        match prop.key {
            250 => pointer_color = crate::display::pointer_color::resting(session, index, prop.value, theme)?,
            227 if matches!(kind, Kind::SearchField | Kind::TokenField) => {
                style.set_flag(flag::BARE_SEARCH, v.truthy());
                style_touched = true;
            }
            51 => transition = if let Value::String(id) = prop.value { Some(id) } else { None },
            73 => matched_id = if let Value::String(id) = prop.value { Some(id) } else { None },
            VALUE => value = v.double().unwrap_or(0.0),
            BINDING => {
                value = v.double().unwrap_or(0.0);
                if writes_text(kind) {
                    values.text(prop.value)?.hash(&mut hasher);
                }
            }
            ELASTIC => elastic = v.truthy(),
            SERIES if kind == Kind::ChartLegend => {
                hash_value(values, prop.value, &mut hasher, 0)?;
                legend = Some(shapes::legend(values, prop.value)?);
            }
            CHART_OPTIONS if kind == Kind::Chart => {
                hash_value(values, prop.value, &mut hasher, 0)?;
                (legend, loading_chart) = shapes::placeholder(values, prop.value)?;
            }
            ID => name = label(&values.text(prop.value)?).unwrap_or(NIL),
            TEXT if kind == Kind::HScroll => {
                target = label(&values.text(prop.value)?).unwrap_or(EMPTY_REVEAL);
                target.hash(&mut hasher);
            }
            GLASS_WAVE => wave = prop.value,
            CONTENT_INSETS => edges = insets(values, prop.value)?,
            38..=40 | 290 => {}
            STEPS if matches!(kind, Kind::Segments | Kind::StepSlider) => {
                let (count, titled) = steps(values, prop.value)?;
                style.leaf.width = count as f64;
                style.set_flag(flag::TITLED, titled);
                style_touched = true;
            }
            _ if style.apply(prop.key, v) => style_touched = true,
            _ if !affects_layout(prop.key) => {}
            _ => {
                prop.key.hash(&mut hasher);
                hash_value(values, prop.value, &mut hasher, 0)?;
            }
        }
    }
    pose.flips |= matches!(kind, Kind::Toggle | Kind::StepSlider) || kind == Kind::Slider && !is_vertical;
    paint.insets = match kind {
        Kind::Divider
        | Kind::Image
        | Kind::Spinner
        | Kind::Svg
        | Kind::Media
        | Kind::Segments
        | Kind::Toggle
        | Kind::Progress
        | Kind::ColorPicker => true,
        Kind::Slider => !is_vertical && !(has_width && is_line),
        _ => false,
    };
    if kind == Kind::Svg {
        let picture = session.document().vectors().get(paint.vector as usize);
        style.leaf = picture.map_or_else(Size::default, |p| Size {
            width: p.width as f64,
            height: p.height as f64,
        });
        style_touched = true;
    }
    if kind == Kind::GlassWave {
        let (height, disc) = shapes::wave(values, wave)?;
        style.leaf.height = height;
        style.set_flag(flag::DISC, disc);
        style_touched = true;
    }
    if kind == Kind::ChartLegend && legend.is_none() {
        legend = Some(Legend::default());
    }
    let mut effects = if has_effects {
        Effects::read(values, theme, kind, props, limits)?
    } else {
        None
    };
    if pointer_color.is_some() { effects.get_or_insert_default().pointer_color = pointer_color; }
    if loading_chart.is_some() {
        effects.get_or_insert_default().loading_chart = loading_chart;
    }
    paint.masks = effects.as_ref().is_some_and(|effects| effects.is_mask);
    Ok(Described {
        transition,
        matched_id,
        effects,
        style,
        style_touched,
        content: hasher.finish(),
        font: font.finish(),
        value,
        elastic,
        insets: edges,
        paint,
        pose,
        legend,
        name,
        target,
    })
}

fn label(text: &str) -> Option<u32> {
    if text.is_empty() {
        return None;
    }
    let mut hasher = WordHasher::default();
    text.hash(&mut hasher);
    Some((hasher.finish() % EMPTY_REVEAL as u64) as u32)
}

fn steps(values: Values<'_>, value: Value) -> Result<(usize, bool)> {
    let Value::List(range) = value else {
        return Ok((0, false));
    };
    let items = values.list(range)?;
    let mut titled = false;
    for &item in items {
        titled |= match item {
            Value::Record(id) => {
                let mut found = false;
                for &key in values.record(id)?.0 {
                    found |= values.string(key)? == "title";
                }
                found
            }
            _ => true,
        };
    }
    Ok((items.len(), titled))
}

fn hash_value(values: Values<'_>, value: Value, into: &mut impl Hasher, depth: usize) -> Result<()> {
    if depth > 128 {
        return Err(Error::Limit("value depth"));
    }
    std::mem::discriminant(&value).hash(into);
    match value {
        Value::Null => {}
        Value::Bool(v) => v.hash(into),
        Value::Int(v) => v.hash(into),
        Value::Double(v) => v.to_bits().hash(into),
        Value::String(id) => values.string(id)?.hash(into),
        Value::List(range) => {
            range.count.hash(into);
            for &item in values.list(range)? {
                hash_value(values, item, into, depth + 1)?;
            }
        }
        Value::Record(id) => {
            let (keys, items) = values.record(id)?;
            keys.len().hash(into);
            for (&key, &item) in keys.iter().zip(items) {
                values.string(key)?.hash(into);
                hash_value(values, item, into, depth + 1)?;
            }
        }
        Value::Spans(id) => {
            let spans = values.spans(id)?;
            values.string(spans.text)?.hash(into);
            spans.runs.len().hash(into);
            for run in spans.runs {
                (run.location, run.length).hash(into);
                hash_value(values, run.attributes, into, depth + 1)?;
            }
        }
    }
    Ok(())
}

pub(crate) fn fingerprint(values: Values<'_>, value: Value) -> Result<u64> {
    let mut hasher = WordHasher::default();
    hash_value(values, value, &mut hasher, 0)?;
    Ok(hasher.finish())
}

pub(crate) fn plain_text(values: Values<'_>, value: Value) -> Result<String> {
    let items = match value {
        Value::Spans(id) => return Ok(values.string(values.spans(id)?.text)?.to_owned()),
        Value::List(range) => values.list(range)?,
        _ => return Ok(String::new()),
    };
    let mut out = String::new();
    for &item in items.iter().take(MAX_SPANS) {
        let text = match item {
            Value::Record(id) => {
                let (keys, fields) = values.record(id)?;
                let mut found = Value::Null;
                for (&key, &field) in keys.iter().zip(fields) {
                    if values.string(key)? == "text" {
                        found = field;
                    }
                }
                found
            }
            other => other,
        };
        out += &values.text(text)?;
        if out.len() > crate::values::STRING_BYTES {
            return Err(Error::Limit("span text"));
        }
    }
    Ok(out)
}

fn last(props: &[EvaluatedProperty], keys: &[u16]) -> Option<Value> {
    props
        .iter()
        .rev()
        .find(|p| p.action.is_none() && keys.contains(&p.key))
        .map(|p| p.value)
}

pub(crate) fn is_field(kind: Kind) -> bool {
    matches!(
        kind,
        Kind::SearchField | Kind::TokenField | Kind::TimePicker | Kind::CodeField | Kind::KeyEntry
    )
}

fn writes_text(kind: Kind) -> bool {
    matches!(kind, Kind::Text | Kind::TextField)
}

fn watched(
    kind: Kind,
    props: &[EvaluatedProperty],
    values: Values<'_>,
    next: &Described,
) -> Result<Option<crate::display::Watched>> {
    use crate::display::Watched;
    let style = match last(props, &[149]) {
        Some(value) if value != Value::Null => values.text(value)?,
        _ => return Ok(None),
    };
    if style.is_empty() {
        return Ok(None);
    }
    Ok(match kind {
        Kind::Text if style == "textMorph" || last(props, &[131]).is_some_and(|v| v != Value::Null) => None,
        Kind::Text => Some(Watched::Text {
            style: style.into(),
            text: content(values, kind, props)?.0.into(),
        }),
        Kind::Image | Kind::Scroll | Kind::HScroll | Kind::List | Kind::HList => None,
        _ if kind.transparent() => None,
        _ => Some(Watched::Children {
            style: style.into(),
            animation: next
                .effects
                .as_ref()
                .and_then(|effects| effects.motions.as_ref())
                .map_or(0., |motions| motions.duration),
        }),
    })
}

fn content(values: Values<'_>, kind: Kind, props: &[EvaluatedProperty]) -> Result<(String, Value)> {
    let mut text = String::new();
    let mut spans = Value::Null;
    for prop in props.iter().filter(|p| p.action.is_none()) {
        match prop.key {
            TEXT => text = values.text(prop.value)?,
            BINDING if writes_text(kind) || is_field(kind) => text = values.text(prop.value)?,
            SPANS => {
                spans = prop.value;
                text.clear();
            }
            _ => {}
        }
    }
    if text.is_empty() && !matches!(spans, Value::Null) {
        text = plain_text(values, spans)?;
    }
    Ok((text, spans))
}

impl PageLayout {
    pub fn content(&self, session: &Session<'_>, instance: u32) -> Result<(String, Value)> {
        let instance = session.instances().get(instance as usize).ok_or(Error::InvalidReference)?;
        let props = instance.properties.slice(session.properties());
        let kind = Kind::from_code(instance.kind).unwrap_or(Kind::Group);
        content(session.values(), kind, props.ok_or(Error::InvalidReference)?)
    }

    pub fn text_size<H: TextHost>(
        &self,
        session: &Session<'_>,
        host: &mut H,
        e: u32,
        width: f64,
    ) -> Result<Size> {
        let mut measurer = PageMeasurer {
            segment_widths: None,
            session,
            bound: &self.bound,
            host,
            failure: None,
        };
        measurer.answer(e, width).map(|answer| answer.size)
    }

    pub(super) fn set_outline(&mut self, next: Option<super::focus_outline::FocusOutline>) {
        if self.outline != next {
            self.outline = next;
            self.worn = self.worn.wrapping_add(1);
        }
    }

    pub fn wear(&mut self, theme: Theme, session: &Session<'_>) -> Result<()> {
        self.defaults = Defaults::of(&theme);
        self.theme = theme;
        self.const_inks.clear();
        self.const_inks_gen = self.theme.generation();
        self.worn += 1;
        for index in 0..self.elements.len() {
            self.refresh(session, index)?;
        }
        Ok(())
    }

    pub(crate) fn serial(&self) -> u64 {
        self.serial
    }

    pub fn set_wallpaper(&mut self, wallpaper: HostWallpaper, phase: i64) {
        if self.wallpaper != (wallpaper.clone(), phase) {
            self.wallpaper = (wallpaper, phase);
            self.worn += 1;
        }
    }

    pub fn set_gradient_space(&mut self, name: &str, space: Option<GradientSpace>) {
        let known = self.spaces.get(name);
        if known != space.as_ref() {
            match space {
                Some(space) => self.spaces.insert(name.into(), space),
                None => self.spaces.remove(name),
            };
            self.worn += 1;
        }
    }

    pub fn move_gradient_space(&mut self, name: &str, offset: f64) {
        if let Some(space) = self.spaces.get_mut(name)
            && space.offset != offset
        {
            space.offset = offset;
            self.worn += 1;
        }
    }

    pub(crate) fn stamp(&self) -> [u64; 5] {
        let edits = self.layout.tree.scroll_print();
        [self.serial, self.revision, self.worn, edits, self.passes]
    }

    pub(super) fn layout_key(&self, viewport: Size) -> LayoutKey {
        let layout = &self.layout;
        LayoutKey {
            revision: self.revision,
            numbers: [
                layout.scale,
                layout.interface_scale,
                layout.resize_margin,
                viewport.width,
                viewport.height,
            ]
            .map(f64::to_bits),
            flags: [
                layout.fractional_frames,
                layout.visible_resize_only,
                layout.visible_reflow_only,
                layout.right_to_left,
                layout.holds_hidden_pages,
            ],
        }
    }

    pub(super) fn rest(&self, session: &Session<'_>, viewport: Size) -> Rest {
        let layout = &self.layout;
        let flags = [
            layout.fractional_frames,
            layout.visible_resize_only,
            layout.visible_reflow_only,
            layout.right_to_left,
            layout.holds_hidden_pages,
        ];
        let numbers = [
            layout.scale,
            layout.interface_scale,
            layout.resize_margin,
            self.row_keep.unwrap_or(f64::NEG_INFINITY),
            viewport.width,
            viewport.height,
        ];
        Rest {
            revision: session.revision(),
            edits: [
                layout.tree.scroll_print(),
                layout.arrange_count as u64,
                layout.move_count as u64,
            ],
            numbers: numbers.map(f64::to_bits),
            flags,
        }
    }

    pub(super) fn is_calm(&self) -> bool {
        let layout = &self.layout;
        self.root != NIL
            && layout.tree.boundaries.is_empty()
            && layout.deferred.is_empty()
            && layout.tree.n(self.root).bits & bit::PENDING == 0
    }

    pub fn pose(&self, e: u32) -> Pose {
        let mut pose = self.poses.get(&e).copied().unwrap_or_default();
        if self.layout.tree.n(e).has(bit::MIRRORED) {
            pose.offset[0] = -pose.offset[0];
        }
        pose
    }

    pub fn root(&self) -> u32 {
        self.root
    }

    pub fn element(&self, instance: usize) -> Option<u32> {
        self.elements.get(instance).copied()
    }

    pub(crate) fn instance_of(&self, element: u32) -> u32 {
        self.bound[element as usize].instance
    }

    pub(super) fn node(&self, element: u32) -> u32 {
        self.bound[element as usize].node
    }

    pub(crate) fn identity(&self, element: u32) -> InstanceId {
        self.bound[element as usize].identity
    }

    pub(super) fn live(&self, id: InstanceId) -> Option<u32> {
        self.by_identity.get(&id).copied()
    }

    pub(super) fn is_hidden(&self, mut e: u32) -> bool {
        let tree = &self.layout.tree;
        while e != NIL && !tree.style(e).has(flag::HIDDEN) {
            e = tree.n(e).parent;
        }
        e != NIL
    }

    pub(super) fn lies_in(&self, mut e: u32, ancestor: u32) -> bool {
        while e != NIL && e != ancestor {
            e = self.layout.tree.n(e).parent;
        }
        e != NIL
    }

    pub fn instance(&self, element: u32) -> Option<u32> {
        self.bound.get(element as usize).map(|b| b.instance)
    }

    pub(super) fn note(&mut self, session: &Session<'_>) {
        let (revision, dirty) = (session.revision(), &mut self.dirty);
        if dirty.revision == revision {
            return;
        }
        let next = dirty.revision + 1 == revision && self.revision != 0;
        match session.changed() {
            Some(changed) if next && !dirty.rows => dirty.some.extend_from_slice(changed),
            None if next && session.rearranged().is_some() => {
                let known = dirty.some.drain(..).map(|index| self.elements[index as usize]);
                dirty.elements.extend(known);
                dirty.rows = true;
            }
            _ => dirty.all = true,
        }
        dirty.revision = revision;
    }

    pub(super) fn is_all_dirty(&self) -> bool {
        self.dirty.all
    }

    pub(super) fn revision(&self) -> u64 {
        self.revision
    }

    pub(super) fn has_relearned(&self) -> bool {
        self.relearned
    }

    pub(super) fn has_changes(&self) -> bool {
        self.flights.built || self.dirty.revision != self.revision
    }

    pub(super) fn learn(&mut self, session: &mut Session<'_>) -> Result<()> {
        self.note(session);
        if self.learned == session.revision() {
            return Ok(());
        }
        let mut fresh = Vec::new();
        let elements: &[u32] = if self.dirty.all || self.dirty.rows {
            fresh = session.instances().iter()
                .filter(|i| i.kind == Kind::ForEach as u8)
                .map(|i| i.identity)
                .filter(|&id| session.lazy_rows(id).is_some())
                .collect();
            &[]
        } else {
            self.lists.as_slice()
        };
        let known = elements.iter().map(|&e| self.bound[e as usize].identity);
        let lists = fresh.iter().copied().chain(known);
        for id in lists.clone() {
            let node = session.list_node(id).ok_or(Error::InvalidReference)?;
            let revision = match self.inputs.entry(node) {
                Entry::Occupied(known) => session.newest(known.get())?,
                Entry::Vacant(place) => session.newest(place.insert(session.row_inputs(id)?))?,
            };
            let known = self.facts.get_mut(&id);
            if known.as_ref().is_some_and(|known| known.revision == revision) {
                continue;
            }
            let edit = session.row_edit(id)?;
            let facts = session.row_facts(id)?;
            if let Some(edit) = edit
                && known.as_ref().is_some_and(|old| !old.facts.keys.is_empty())
                && self.entrances.observes()
            {
                self.entrances.edited(id, edit.start..edit.new_end);
            }
            if let Some(known) = known
                && known.facts == facts
                && edit.is_none_or(Edit::is_nothing)
            {
                known.revision = revision;
                continue;
            }
            self.versions += 1;
            self.relearned = true;
            let version = self.versions;
            self.facts.insert(id, Learned { facts, edit, revision, version });
        }
        if self.facts.len() > fresh.len() + elements.len() {
            self.facts.retain(|id, _| lists.clone().any(|known| known == *id));
        }
        self.learned = session.revision();
        Ok(())
    }

    fn matches(&self, instances: &[Instance]) -> bool {
        self.elements.len() == instances.len()
            && self.elements.iter().zip(instances).all(|(&e, i)| {
                let index = i.row_index.unwrap_or(u32::MAX);
                self.bound[e as usize].identity == i.identity
                    && (index == u32::MAX || self.layout.tree.n(e).row == index)
            })
    }

    pub fn sync(&mut self, session: &Session<'_>) -> Result<()> {
        self.physics_trust = session.trust();
        self.limits = MotionLimits::of(session.trust());
        self.note(session);
        if self.revision == session.revision() {
            return Ok(());
        }
        if self.revision == 0 || self.const_inks_gen != self.theme.generation() {
            if self.revision != 0 {
                self.worn += 1;
            }
            self.const_inks.clear();
            self.const_inks_gen = self.theme.generation();
        }
        if self.revision == 0 {
            self.margins = Margins::read(session)?;
            self.layout.fractional_frames = self.margins.fractional;
            if let Some(duration) = self.margins.structural {
                self.structural_animation = duration;
            }
            self.pictures = session.document().vectors().len();
        }
        let instances = session.instances();
        let all = self.dirty.all;
        let moved = all || self.dirty.rows;
        let news = self.rearranged(session);
        let same = !self.relearned && news.is_none() && (!moved || self.matches(instances));
        if moved && news.is_none() && instances.iter().any(|i| Kind::from_code(i.kind).is_none()) {
            return Err(Error::Unsupported("element kind"));
        }
        self.layout.tree.begin_marks();
        let joined = match news {
            Some(news) => {
                self.follow(session, news)?;
                true
            }
            None => false,
        };
        self.movers.updates.restructured |= !same;
        if !same && !joined {
            self.adopt(instances);
        }
        if all {
            for index in 0..instances.len() {
                self.refresh(session, index)?;
            }
        } else {
            for at in 0..self.dirty.some.len() {
                self.refresh(session, self.dirty.some[at] as usize)?;
            }
            for at in 0..self.dirty.elements.len() {
                let index = self.bound[self.dirty.elements[at] as usize].instance;
                if index != u32::MAX {
                    self.refresh(session, index as usize)?;
                }
            }
        }
        if joined {
            let fresh = std::mem::take(&mut self.scratch.joined_fresh);
            let lists = std::mem::take(&mut self.scratch.joined_lists);
            let join_result = self.join(session, &fresh, &lists);
            let target_result = if join_result.is_ok() {
                self.release();
                self.follow_targets(session, &fresh)
            } else {
                Ok(())
            };
            self.scratch.joined_fresh = fresh;
            self.scratch.joined_lists = lists;
            join_result?;
            target_result?;
        } else if !same {
            self.lists.clear();
            self.connect(session, 0..instances.len())?;
            self.release();
            self.find_targets(session)?;
        }
        self.layout.tree.end_marks();
        self.dirty.some.clear();
        self.dirty.elements.clear();
        self.dirty.rows = false;
        self.dirty.all = false;
        self.relearned = false;
        self.revision = session.revision();
        Ok(())
    }

    pub(crate) fn dynamic_layer(&self, element: u32) -> bool {
        self.bound.get(element as usize).is_some_and(|b| b.dynamic_layer)
    }

    pub(super) fn create(&mut self, instance: &Instance) -> u32 {
        let kind = Kind::from_code(instance.kind).unwrap_or(Kind::Group);
        let e = self.layout.tree.create_default(kind);
        let bound = Bound {
            identity: instance.identity,
            node: instance.node.0,
            instance: 0,
            content: 0,
            font: 0,
            new_for_drawing: self.entrances.observes(),
            dynamic_layer: false,
        };
        if e as usize == self.bound.len() {
            self.bound.push(bound);
            self.paints.push(Paint::default());
        } else {
            self.bound[e as usize] = bound;
        }
        self.by_identity.insert(instance.identity, e);
        self.dirty.elements.push(e);
        e
    }

    pub(super) fn adopt_children(&mut self, e: u32) {
        if self.layout.tree.children(e) != self.children.as_slice() {
            self.layout.tree.set_children(e, &self.children);
            self.layout.tree.mark(e, true, ParentChange::None);
        }
    }

    fn release(&mut self) {
        for e in self.removed.drain(..) {
            if !self.keys.is_empty() {
                self.keys.remove(&e);
            }
            if !self.poses.is_empty() {
                self.poses.remove(&e);
            }
            if !self.effects.is_empty() {
                self.effects.remove(&e);
            }
            if !self.segment_widths.is_empty() {
                self.segment_widths.remove(&e);
            }
            self.movers.forget(e);
            if !self.row_flights.is_empty() {
                self.row_flights.retain(|row| row.element() != e);
            }
            self.matching.forget(e);
            self.image_fades.forget(e);
            self.text_morphs.forget(e);
            if !self.watched.is_empty() {
                self.watched.remove(&e);
            }
            self.entrances.forget(e);
            if !self.layout.legends.is_empty() {
                self.layout.legends.remove(&e);
            }
            self.layout.tree.remove(e);
        }
        self.layout.tree.recycle();
    }

    fn adopt(&mut self, instances: &[Instance]) {
        let fresh = u32::MAX;
        for &e in &self.elements {
            self.bound[e as usize].instance = fresh;
        }
        let old = std::mem::take(&mut self.elements);
        self.elements.reserve(instances.len());
        for (index, instance) in instances.iter().enumerate() {
            let e = match self.by_identity.get(&instance.identity) {
                Some(&e) => e,
                None => self.create(instance),
            };
            self.bound[e as usize].instance = index as u32;
            self.elements.push(e);
        }
        self.removed.clear();
        for e in old {
            if self.bound[e as usize].instance == fresh {
                self.by_identity.remove(&self.bound[e as usize].identity);
                self.removed.push(e);
            }
        }
    }

    fn refresh(&mut self, session: &Session<'_>, index: usize) -> Result<()> {
        let e = self.elements[index];
        let instance = &session.instances()[index];
        let props = instance
            .properties
            .slice(session.properties())
            .ok_or(Error::InvalidReference)?;
        let tree = &mut self.layout.tree;
        let kind = tree.n(e).kind;
        let next = describe(index, session, &mut self.theme, &mut self.const_inks, kind, props, &self.limits)?;
        let document = session.document();
        self.bound[e as usize].dynamic_layer = document.tree.node(instance.node)
            .and_then(|node| node.properties.slice(&document.tree.properties))
            .is_some_and(|properties| properties.iter().any(|p| {
                p.key == 199 || (matches!(p.key, 17 | 21..=23 | 44..=47 | 174)
                    && matches!(p.value, crate::model::PropertyValue::Expression(_)))
            }));
        let transition = next.transition.map(|id| session.values().string(id)).transpose()?.unwrap_or("");
        let id = next.matched_id.map(|id| session.values().string(id)).transpose()?.unwrap_or("");
        self.matching.name(e, id);
        self.entrances.style(e, transition);
        if kind == Kind::Image {
            self.image_fades.update(e, session.values(), last(props, &[127]), last(props, &[IMAGE]))?;
        }
        if kind == Kind::Text {
            if matches!(last(props, &[149]), Some(Value::String(key)) if session.values().string(key)? == "textMorph") {
                let (text, _) = content(session.values(), kind, props)?;
                let curve = next.effects.as_ref().and_then(|fx| fx.motions.as_ref()).and_then(|m| m.moves());
                self.text_morphs.update(e, text, curve);
            } else {
                self.text_morphs.forget(e);
            }
        }
        let watched = watched(kind, props, session.values(), &next)?;
        self.watch(e, watched);
        if std::mem::take(&mut self.bound[e as usize].new_for_drawing) {
            if let (Some(index), Some(parent)) = (instance.row_index, instance.parent)
                && let Some(list) = session.instances().get(parent as usize)
                && session.lazy_rows(list.identity).is_some()
            {
                self.entrances.row(e, list.identity, index as usize);
            }
            let animated_media = self.layout.tree.n(e).kind == Kind::Media
                && (self.movers.updates.records || self.structural_animation > 0.0);
            self.entrances.inserted(e, transition, animated_media);
        }
        if self.movers.updates.records {
            let owns = next.effects.as_ref().is_some_and(|effects| effects.motions.is_some());
            self.record(e, owns);
        }
        let tree = &self.layout.tree;
        let paint = &mut self.paints[e as usize];
        let was_reached = tree.n(e).has(bit::REACHED);
        let repaints = was_reached && *paint != next.paint;
        let clips = paint.clips != next.paint.clips;
        let lifts = paint.depth != next.paint.depth;
        self.raised += usize::from(next.paint.depth != 0.0);
        self.raised -= usize::from(paint.depth != 0.0);
        *paint = next.paint;
        let still = next.pose.is_still();
        let old = if still {
            if self.poses.is_empty() { None } else { self.poses.remove(&e) }
        } else {
            self.poses.insert(e, next.pose)
        };
        let mut spreads = old != (!still).then_some(next.pose);
        spreads |= match next.effects {
            Some(effects) if self.effects.get(&e).is_none_or(|old| **old != effects) => {
                self.effects.insert(e, effects.into());
                true
            }
            Some(_) => false,
            None => !self.effects.is_empty() && self.effects.remove(&e).is_some(),
        };
        if let Some(legend) = next.legend {
            self.layout.legends.insert(e, legend);
        } else if kind == Kind::Chart && !self.layout.legends.is_empty() {
            self.layout.legends.remove(&e);
        }
        let tree = &mut self.layout.tree;
        tree.m(e).name = next.name;
        let old_id = tree.style_id(e);
        let (restyled, new_id) = if !next.style_touched && tree.is_default_style(e) {
            (false, old_id)
        } else {
            let id = if next.style_touched {
                tree.intern_derived_style(next.style.derived())
            } else {
                tree.intern_default_style()
            };
            if id == old_id {
                tree.release_style_id(id);
                (false, old_id)
            } else {
                (true, id)
            }
        };
        let mut hides = false;
        let rewritten = self.bound[e as usize].content != next.content;
        let font = std::mem::replace(&mut self.bound[e as usize].font, next.font);
        let font_changed = font != next.font;
        if font_changed && tree.n(e).kids.count != 0 {
            tree.invalidate_subtree(e);
        }
        let mut layout = restyled || rewritten || font_changed;
        let mut change = ParentChange::None;
        if restyled {
            let vertical = tree.host_kind(e) == Some(Kind::VStack);
            let (old, new) = (tree.style_by_id(old_id), tree.style_by_id(new_id));
            let was_hidden = old.has(flag::HIDDEN);
            hides = was_hidden != new.has(flag::HIDDEN);
            if hides && self.movers.updates.records {
                self.movers.updates.hidden.push((e, was_hidden));
            }
            change = old.parent_change(new, vertical);
            let spaced = old.spacing.to_bits() != new.spacing.to_bits();
            tree.replace_style_id(e, new_id);
            if spaced && (kind == Kind::HList || kind == Kind::List && !tree.style(e).has(flag::GRID)) {
                for &list in &self.lists {
                    if tree.host(list) == Some(e) {
                        tree.rows_mut(list).request_reflow(0, NONE_ROW, false);
                    }
                }
            }
        }
        if hides || spreads || clips {
            tree.forget_reach(e);
        }
        if lifts && tree.n(e).parent != NIL {
            let parent = tree.n(e).parent;
            tree.forget_reach(parent);
        }
        if kind == Kind::HScroll || kind == Kind::Scroll {
            let pager = tree.is_pager(e);
            let scroll = tree.own_scroll(e);
            layout |= pager && scroll.value != next.value;
            scroll.value = next.value;
            scroll.elastic = next.elastic;
            scroll.target = next.target;
            layout |= [scroll.inset_top, scroll.inset_bottom] != next.insets;
            [scroll.inset_top, scroll.inset_bottom] = next.insets;
        }
        self.bound[e as usize].content = next.content;
        if layout {
            if change == ParentChange::Visibility {
                tree.forget_laid(e);
            }
            tree.mark(e, true, change);
        }
        if repaints || was_reached && restyled {
            self.repaint(e);
        }
        Ok(())
    }

    pub(super) fn fill_rows(&mut self, session: &Session<'_>, index: usize, count: usize) -> Result<()> {
        let e = self.elements[index];
        let tree = &mut self.layout.tree;
        let learned = self.facts.get(&session.instances()[index].identity);
        let facts = learned.map(|learned| &learned.facts);
        let version = learned.map_or(0, |learned| learned.version);
        let hint = |at: usize| {
            facts.and_then(|f| f.heights.get(at)).map_or(0.0, |&h| super::rows::stored(h))
        };
        if !tree.is_lazy(e) {
            let rows = tree.make_lazy(e);
            rows.elements = vec![NIL; count];
            rows.heights = (0..count).map(hint).collect();
            tree.mark(e, true, ParentChange::None);
        }
        let keys = facts.map_or(&[][..], |f| &f.keys);
        let (laid, known) = self.keys.entry(e).or_default();
        if tree.rows(e).count() != count || *laid != version {
            tree.forget_laid(e);
            tree.mark(e, true, ParentChange::None);
            if tree.host(e).is_some_and(|list| tree.style(list).has(flag::GRID)) {
                self.layout.capture_grid_anchor(e, true);
            }
            let tree = &mut self.layout.tree;
            let edit = learned.and_then(|learned| learned.edit);
            tree.rows_mut(e).follow(known, keys, count, edit, hint);
            known.clear();
            known.extend_from_slice(keys);
        }
        let tree = &mut self.layout.tree;
        *laid = version;
        let headers = facts.map_or(&[][..], |f| &f.sections);
        if tree.rows(e).headers != headers {
            let rows = tree.rows_mut(e);
            rows.headers = headers.to_vec();
            rows.request_reflow(0, usize::MAX, true);
            for at in 0..tree.children(e).len() {
                let row = tree.children(e)[at];
                tree.invalidate(row);
            }
            tree.mark(e, true, ParentChange::None);
        }
        for element in tree.rows_mut(e).elements.iter_mut() {
            *element = NIL;
        }
        for at in 0..tree.children(e).len() {
            let row = tree.children(e)[at];
            let instance = &session.instances()[self.bound[row as usize].instance as usize];
            if let Some(at) = instance.row_index {
                tree.realized(e, at as usize, row);
            }
        }
        Ok(())
    }

    pub(super) fn fill_rows_incremental(
        &mut self,
        session: &Session<'_>,
        index: usize,
        count: usize,
        kept: &[u32],
        removed: &[u32],
        fresh: &[u32],
    ) -> Result<()> {
        let e = self.elements[index];
        let instances = session.instances();
        let learned = self.facts.get(&instances[index].identity);
        let version = learned.map_or(0, |learned| learned.version);
        let headers = learned.map_or(&[][..], |learned| &learned.facts.sections);
        let tree = &mut self.layout.tree;
        let can_reuse = tree.is_lazy(e)
            && tree.rows(e).count() == count
            && self.keys.get(&e).is_some_and(|(laid, _)| *laid == version)
            && tree.rows(e).headers == headers
            && kept.iter().all(|&row| {
                let inst = &instances[self.bound[row as usize].instance as usize];
                inst.row_index.unwrap_or(NIL) == tree.n(row).row
            });
        if !can_reuse {
            return self.fill_rows(session, index, count);
        }
        for &row in removed {
            let slot = tree.n(row).row as usize;
            if let Some(cell) = tree.rows_mut(e).elements.get_mut(slot)
                && *cell == row
            {
                *cell = NIL;
            }
        }
        for &row in fresh {
            if let Some(at) = instances[self.bound[row as usize].instance as usize].row_index {
                tree.realized(e, at as usize, row);
            }
        }
        Ok(())
    }

    pub fn scroll_by(&mut self, e: u32, distance: f64) -> bool {
        let tree = &mut self.layout.tree;
        let node = tree.n(e);
        let (kind, width) = (node.kind, node.frame.width);
        if !distance.is_finite() || !matches!(kind, Kind::Scroll | Kind::HScroll) {
            return false;
        }
        let offset = tree.offset(e);
        if kind == Kind::HScroll {
            let furthest = (tree.content(e).width - width).max(0.0);
            let x = (offset.x + distance).max(0.0).min(furthest);
            tree.own_scroll(e).offset.x = x;
            if x != offset.x && tree.is_pager(e) {
                tree.invalidate(e);
                self.laid = None;
            }
            return x != offset.x;
        }
        let furthest = tree.max_offset(e);
        let y = (offset.y + distance).max(0.0).min(furthest);
        let bottom = tree.anchors_bottom(e);
        let scroll = tree.own_scroll(e);
        scroll.offset.y = y;
        if bottom {
            scroll.sticks_to_bottom = y >= furthest - 0.5;
        }
        y != offset.y
    }

    pub fn layout<H: TextHost>(
        &mut self,
        session: &Session<'_>,
        host: &mut H,
        viewport: Size,
    ) -> Result<()> {
        self.laid = None;
        self.sync(session)?;
        if self.root == NIL {
            return Err(Error::InvalidReference);
        }
        if self.layout.legends.values().any(|legend| legend.above == super::legend::CARD_HEIGHT && legend.letters.len() > 1) {
            self.chart_widths = crate::display::chart_loading::measure(host);
        }
        let mut measure = PageMeasurer {
            segment_widths: Some(&mut self.segment_widths),
            session,
            bound: &self.bound,
            host,
            failure: None,
        };
        self.layout.layout(&mut measure, self.root, viewport);
        match measure.failure {
            Some(error) => Err(error),
            None => {
                if self.is_calm() {
                    self.laid = Some(self.layout_key(viewport));
                }
                Ok(())
            }
        }
    }
}

struct PageMeasurer<'a, 'd, H> {
    segment_widths: Option<&'a mut Map<u32, Vec<f64>>>,
    session: &'a Session<'d>,
    bound: &'a [Bound],
    host: &'a mut H,
    failure: Option<Error>,
}

impl<'a, H: TextHost> PageMeasurer<'a, '_, H> {
    fn properties(&self, e: u32) -> (u32, &'a [EvaluatedProperty]) {
        let index = self.bound[e as usize].instance;
        let props = self
            .session
            .instances()
            .get(index as usize)
            .and_then(|i| i.properties.slice(self.session.properties()));
        (index, props.unwrap_or_default())
    }

    fn identity(&self, e: u32) -> Option<InstanceId> {
        let index = self.bound[e as usize].instance;
        self.session.instances().get(index as usize).map(|i| i.identity)
    }

    fn answer(&mut self, e: u32, max_width: f64) -> Result<TextAnswer> {
        let (instance, props) = self.properties(e);
        let values = self.session.values();
        let line_limit = last(props, &[LINE_LIMIT]).and_then(|v| values.integer(v));
        let kind = Kind::from_code(self.session.instances()[instance as usize].kind);
        let (text, spans) = content(values, kind.unwrap_or(Kind::Group), props)?;
        Ok(self.host.page_text(
            TextItem {
                text: &text,
                line_limit: line_limit.unwrap_or(0),
                instance,
            },
            max_width, self.session, props, spans,
        ))
    }
}

impl<H: TextHost> Measurer for PageMeasurer<'_, '_, H> {
    fn control(&mut self, tree: &Tree, e: u32, max_width: f64) -> Option<Size> {
        if tree.n(e).kind == Kind::TokenField {
            let (instance, props) = self.properties(e);
            return crate::controls::tokens::measure(self.session, instance, props, max_width, self.host);
        }
        if tree.n(e).kind == Kind::TextField {
            let (instance, props) = self.properties(e);
            return crate::controls::field_label::measure_field(
                self.session, instance, props, max_width, tree.style(e).padding, self.host,
            );
        }
        if tree.n(e).kind != Kind::Segments { return None; }
        let (_, props) = self.properties(e);
        let titles = crate::display::SegmentTitles::read(self.session.values(), props).ok()?;
        let widths = self.segment_widths.as_mut()?.entry(e).or_default();
        widths.clear();
        for (index, label) in titles.labels.iter().enumerate() {
            let width = self.host.segment_width(label, titles.font_size())?;
            widths.push(titles.item(index, Size { width, height: 0. }).width);
        }
        let mut measured = widths.iter().copied();
        titles.measure(tree.style(e), max_width, |_, _| measured.next())
    }

    fn text(&mut self, _: &Tree, e: u32, max_width: f64) -> TextAnswer {
        self.answer(e, max_width).unwrap_or_else(|error| {
            self.failure.get_or_insert(error);
            TextAnswer {
                size: Size::default(),
                reusable: false,
            }
        })
    }

    fn text_broke(&mut self, _: &Tree, e: u32) -> Option<bool> {
        self.host.text_broke(self.identity(e)?)
    }

    fn first_baseline(&mut self, _: &Tree, e: u32) -> Option<f64> {
        self.host.first_baseline(self.identity(e)?)
    }

    fn field_baseline(&mut self, _: &Tree, e: u32, height: f64) -> Option<f64> {
        self.host.field_baseline(self.session, self.bound[e as usize].instance, height)
    }

    fn image(&mut self, tree: &Tree, e: u32) -> Size {
        let (instance, props) = self.properties(e);
        let name = last(props, &[IMAGE]).map(|v| self.session.values().text(v));
        let style = tree.style(e);
        let given = |side: f64| side.is_finite().then_some(side);
        match name.transpose() {
            Ok(name) => self.host.page_image(
                ImageItem {
                    name: name.as_deref().unwrap_or(""),
                    width: given(style.width),
                    height: given(style.height),
                    instance,
                },
                self.session,
            ),
            Err(error) => {
                self.failure.get_or_insert(error);
                Size::default()
            }
        }
    }
}
