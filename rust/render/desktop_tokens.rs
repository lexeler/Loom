use super::{
    Error, Snapshot, TextRequest, desktop_steps, packed,
    resources::{Paragraphs, ShapedText},
};
use loom_render::{
    Frame,
    list::TextLine,
    page_images::PageImages,
    page_text::{RTL, TextBackground, TextOutput, tokens},
    runtime::DisplayLayer,
    search_field::SearchField,
    search_icon::SearchIcon,
    text::Value,
};

pub(super) fn prepare(
    snapshot: &Snapshot<'_, '_>,
    layer: &DisplayLayer,
    request: &mut TextRequest<'_>,
    output: &mut TextOutput<'_>,
    blocks: &mut Vec<ShapedText>,
    paragraphs: &mut Paragraphs,
    resolve: impl FnOnce(&mut PageImages) -> Result<(), Error>,
) -> Result<(), Error> {
    let value = |key| {
        request
            .properties
            .iter()
            .rev()
            .find(|p| p.key == key && p.action.is_none())
            .map_or(Value::Null, |p| p.value)
    };
    let items = tokens::read(request.values, value(65)).map_err(|_| Error::Index)?;
    if items.len() == 0 {
        return Ok(());
    }
    let tree = &snapshot.layout.layout.tree;
    let rtl = tree.n(layer.element).has(RTL);
    let padding = tree.style(layer.element).padding;
    let width = (layer.frame.width - padding.horizontal()).max(0.);
    let room = (width - 10. - tokens::CHROME).max(0.);
    let mut labels = Vec::with_capacity(items.len());
    let mut widths = Vec::with_capacity(items.len());
    let mut line = desktop_steps::lines(blocks, paragraphs);
    for item in items {
        let item = item.map_err(|_| Error::Index)?;
        let raw = request.values.text(item.title).map_err(|_| Error::Index)?;
        let title = tokens::title(&raw);
        let label = line(
            if title.is_empty() { "\u{200b}" } else { &title },
            14.,
            400.,
            Some(room),
        )?;
        widths.push(label.width + tokens::CHROME);
        labels.push((item.id, label));
    }
    let flow = tokens::flow(&widths, width, false);
    let overflow = (flow.height + padding.vertical() - layer.frame.height).max(0.);
    let scroll = tree
        .scroll(layer.element)
        .map_or(0., |s| s.offset.y.clamp(0., overflow));
    let left = layer.frame.x + padding.leading;
    let top = layer.frame.y + padding.top - scroll;
    let theme = &snapshot.layout.theme;
    let accent = packed(theme.token("accent"), 1.);
    let red = packed(theme.token("red"), 1.);
    let text = packed(theme.token("accentText"), 1.);
    let tint = packed(theme.token("accentText"), 0.7);
    let failed = tokens::failed_ids(request.values, value(66))
        .map_err(|_| Error::Index)?
        .collect::<std::collections::HashSet<_>>();
    let clear = SearchField::icon(request, "icon.searchClear", 13., Some(tint), text);
    let icons = PageImages::resolve_inline(vec![clear], resolve)?;
    let icon = icons.first().and_then(Option::as_ref);
    let placed = |x: f64, w: f64| left + if rtl { width - x - w } else { x };
    for (((id, label), w), point) in labels.into_iter().zip(widths).zip(flow.origins) {
        let y = top + point.y;
        if y + 22. <= layer.frame.y || y >= layer.frame.y + layer.frame.height {
            continue;
        }
        let frame = Frame {
            x: placed(point.x, w),
            y,
            width: w,
            height: 22.,
        };
        output.background(TextBackground {
            frame,
            radius: 11.,
            color: if failed.contains(&id) { red } else { accent },
            covers_text: false,
        })?;
        output.line(TextLine {
            block: label.block,
            line: 0,
            x: placed(point.x + 9., label.width) as f32,
            baseline: (y + ((22. - label.height) / 2.).round() + label.ascent) as f32,
            scale: 1.,
            opacity: 1.,
            tint: Some(text),
        })?;
        let clear = Frame {
            x: placed(point.x + w - 21., 13.),
            y: y + 4.5,
            width: 13.,
            height: 13.,
        };
        SearchIcon::Clear.place(icon, clear, tint, output)?;
    }
    let input = tokens::input(flow.end, width, top, rtl);
    request.inner = Frame {
        x: left + input.x,
        ..input
    };
    Ok(())
}
