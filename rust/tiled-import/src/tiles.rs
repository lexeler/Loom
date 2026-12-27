use super::*;
use std::collections::HashSet;

fn is_format(c: char) -> bool {
    matches!(
        c,
        '\u{ad}'
            | '\u{600}'..='\u{605}'
            | '\u{61c}'
            | '\u{6dd}'
            | '\u{70f}'
            | '\u{890}'..='\u{891}'
            | '\u{8e2}'
            | '\u{180e}'
            | '\u{200b}'..='\u{200f}'
            | '\u{202a}'..='\u{202e}'
            | '\u{2060}'..='\u{206f}'
            | '\u{feff}'
            | '\u{fff9}'..='\u{fffb}'
            | '\u{110bd}'
            | '\u{110cd}'
            | '\u{13430}'..='\u{1343f}'
            | '\u{1bca0}'..='\u{1bca3}'
            | '\u{1d173}'..='\u{1d17a}'
            | '\u{e0001}'
            | '\u{e0020}'..='\u{e007f}'
    )
}

pub(super) fn resolve(path: &str, document: &str) -> Result<String> {
    if path.is_empty()
        || path.len() > 256
        || path
            .chars()
            .any(|c| c == ':' || c.is_control() || is_format(c))
    {
        return Err("expected a relative asset path of at most 256 bytes".into());
    }
    let mut directory: Vec<_> = document.split('/').collect();
    directory.pop();
    let mut parts = path.split(['/', '\\']).peekable();
    while let Some(part) = parts.next() {
        if part.is_empty() || (parts.peek().is_none() && matches!(part, "." | "..")) {
            return Err("expected a relative path to an asset".into());
        }
        match part {
            ".." => {
                directory
                    .pop()
                    .ok_or("asset path escapes the resource root")?;
            }
            "." => {}
            _ => directory.push(part),
        }
    }
    let result = directory.join("/");
    if result.len() > 256 {
        return Err("resolved asset path exceeds 256 bytes".into());
    }
    Ok(result)
}
fn last(path: &str) -> &str {
    path.rsplit(['/', '\\'])
        .find(|s| !s.is_empty())
        .filter(|s| !matches!(*s, "." | ".."))
        .unwrap_or("")
}
fn load<'a>(path: &str, resources: &Resources<'a>, budget: &mut usize) -> Result<&'a [u8]> {
    let lower = path.to_lowercase();
    if !lower.ends_with(".tsj") && !lower.ends_with(".json") {
        return Err("expected a .tsj or .json tileset".into());
    }
    let bytes = *resources.1.get(path).ok_or("not supplied")?;
    *budget = budget
        .checked_sub(bytes.len())
        .ok_or("map and tilesets exceed 8388608 bytes")?;
    Ok(bytes)
}
fn standalone(o: &Object<'_>) -> Result<()> {
    if ["source", "firstgid", "layers", "tilesets"]
        .iter()
        .any(|&key| o.contains_key(key))
        || o.get("type").is_some_and(|v| v.as_str() != Some("tileset"))
        || !o.contains_key("tilewidth")
        || !o.contains_key("tileheight")
    {
        return Err("expected a standalone JSON tileset with tilewidth and tileheight".into());
    }
    Ok(())
}
impl Parser {
    pub(super) fn tileset(
        &mut self,
        o: &Object<'_>,
        resources: Option<&Resources<'_>>,
        budget: &mut usize,
    ) -> Result<Tileset> {
        if resources.is_none()
            && let Some(v) = o.get("source")
        {
            let name = v
                .as_str()
                .map_or("?", last)
                .chars()
                .take(256)
                .collect::<String>();
            return Err(format!("external tileset {name}; embed it in the map"));
        }
        let first = o.required("firstgid", 1, GID_MASK, resources.is_some())?;
        if let Some(resources) = resources
            && o.contains_key("source")
        {
            if o.len() != 2 {
                return Err(
                    "external tileset reference must contain only firstgid and source".into(),
                );
            }
            let source = o
                .text("source")?
                .ok_or("external tileset reference must contain only firstgid and source")?;
            let path = resolve(source, &resources.0)?;
            return load(&path, resources, budget)
                .and_then(|bytes| {
                    let text = json::utf8(bytes, self.apple).ok_or("tileset is not valid JSON")?;
                    let object = json::object(&text, "tileset", self.apple)?;
                    standalone(&object)?;
                    self.embedded(&object, first, Some(&path))
                })
                .map_err(|e| format!("external tileset {path}: {e}"));
        }
        self.embedded(o, first, resources.map(|r| r.0.as_str()))
    }
    fn embedded(&mut self, o: &Object<'_>, first: usize, path: Option<&str>) -> Result<Tileset> {
        let strict = path.is_some();
        let tile_width = o
            .int("tilewidth", 1, 4096, strict)?
            .unwrap_or(self.map.tile_width);
        let tile_height = o
            .int("tileheight", 1, 4096, strict)?
            .unwrap_or(self.map.tile_height);
        let margin = o.int("margin", 0, 4096, strict)?.unwrap_or(0);
        let spacing = o.int("spacing", 0, 4096, strict)?.unwrap_or(0);
        let image_width = o.int("imagewidth", 0, 65536, strict)?.unwrap_or(0);
        let image_height = o.int("imageheight", 0, 65536, strict)?.unwrap_or(0);
        let image = match (o.text("image")?, path) {
            (None, _) => String::new(),
            (Some(name), None) => last(name).into(),
            (Some(name), Some(path)) => resolve(name, path)?,
        };
        let fit =
            |size: usize, tile| (size + spacing).saturating_sub(2 * margin) / (tile + spacing);
        let columns = o
            .int("columns", 0, 65536, strict)?
            .unwrap_or_else(|| fit(image_width, tile_width));
        let rows = fit(image_height, tile_height);
        let tile_count = o
            .int("tilecount", 0, MAX_CELLS, strict)?
            .unwrap_or_else(|| columns.saturating_mul(rows));
        if tile_count > MAX_CELLS || first + tile_count > GID_MASK + 1 {
            return Err(format!("tileset at firstgid {first} has too many tiles"));
        }
        let entries = o.list("tiles")?;
        if entries.len() > 65536 {
            return Err("tileset has more than 65536 tile entries".into());
        }
        let mut ids = HashSet::new();
        let mut tiles = BTreeMap::new();
        for entry in entries {
            let tile = entry.as_object("tile entry must be an object")?;
            let id = tile.required("id", 0, MAX_CELLS, strict)?;
            if strict {
                if first + id > GID_MASK {
                    return Err(format!("tile id {id} exceeds the gid range"));
                }
                if !ids.insert(id) {
                    return Err(format!("duplicate tile id {id}"));
                }
                if tile.contains_key("image") {
                    return Err("per-tile images are not supported; use an atlas".into());
                }
            }
            if tile_count != 0 && id >= tile_count {
                return Err(format!(
                    "tile id {id} is outside the tileset ({tile_count} tiles)"
                ));
            }
            if let Some(info) = info(tile, tile_width, tile_height)? {
                tiles.insert(id as u32, info);
            }
        }
        let anchor = match o.text("objectalignment")?.unwrap_or("") {
            "topleft" => [0.0, 0.0],
            "top" => [0.5, 0.0],
            "topright" => [1.0, 0.0],
            "left" => [0.0, 0.5],
            "center" => [0.5, 0.5],
            "right" => [1.0, 0.5],
            "bottom" => [0.5, 1.0],
            "bottomright" => [1.0, 1.0],
            _ => [0.0, 1.0],
        };
        self.anchors.insert(first, anchor);
        Ok(Tileset {
            first_gid: first as u32,
            image,
            image_width,
            image_height,
            tile_width,
            tile_height,
            columns,
            tile_count,
            margin,
            spacing,
            tiles,
        })
    }
}

fn named(name: &str) -> Option<Collision> {
    Some(match name.to_lowercase().as_str() {
        "none" => Collision::None,
        "solid" => Collision::Solid,
        "oneway" | "one-way" | "one_way" => Collision::OneWay,
        "sloperight" | "slope-right" | "slope_right" | "/" => Collision::SlopeRight,
        "slopeleft" | "slope-left" | "slope_left" | "\\" => Collision::SlopeLeft,
        "custom" => Collision::Custom,
        _ => return None,
    })
}
fn info(tile: &Object<'_>, w: usize, h: usize) -> Result<Option<TileInfo>> {
    let props = properties(tile)?;
    let collision = if let Some(v) = props.get("collision") {
        let name = v
            .as_str()
            .ok_or("tile property collision must be a string")?;
        Some(named(name).ok_or_else(|| format!("unknown collision {name}"))?)
    } else if props.get("solid").map(|v| v.boolean("solid")).transpose()? == Some(true) {
        Some(Collision::Solid)
    } else if props
        .get("oneWay")
        .or_else(|| props.get("oneway"))
        .map(|v| v.boolean("oneWay"))
        .transpose()?
        == Some(true)
    {
        Some(Collision::OneWay)
    } else {
        tile.kind()?.and_then(named)
    };
    let trigger = props
        .get("trigger")
        .map(|v| v.as_str().ok_or("tile property trigger must be a string"))
        .transpose()?
        .filter(|s| !s.is_empty())
        .map(str::to_owned);
    let mut shapes = Vec::new();
    if let Some(group) = tile.get("objectgroup") {
        let entries = group
            .as_object("tile objectgroup must be an object")?
            .list("objects")?;
        if entries.len() > 64 {
            return Err("tile has more than 64 collision objects".into());
        }
        let preserve = props
            .get("preserveConcavity")
            .map(|v| v.boolean("preserveConcavity"))
            .transpose()?
            .unwrap_or(false);
        let mut split = preserve;
        for entry in entries {
            let o = entry.as_object("tile collision object must be an object")?;
            let pieces = collision::shapes(o, [1.0 / w as f64, 1.0 / h as f64], preserve)?;
            split |= pieces.len() > 1;
            shapes.extend(pieces);
            if split && shapes.len() > 8 {
                return Err(
                    "tile collision needs more than 8 convex shapes; simplify its objects".into(),
                );
            }
        }
    }
    let collision = collision.unwrap_or(if shapes.is_empty() {
        Collision::None
    } else {
        Collision::Custom
    });
    Ok(
        (collision != Collision::None || !shapes.is_empty() || trigger.is_some()).then_some(
            TileInfo {
                collision,
                shapes,
                trigger,
            },
        ),
    )
}
