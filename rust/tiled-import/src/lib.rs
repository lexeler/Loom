#![forbid(unsafe_code)]

mod collision;
mod data;
mod json;
mod tiles;

use json::{Fields, Object, Value};
use std::collections::{BTreeMap, HashMap};
type Result<T> = std::result::Result<T, String>;
pub const MAX_BYTES: usize = 8 << 20;
const MAX_CELLS: usize = 1 << 20;
const GID_MASK: usize = 0x0fff_ffff;
const INFINITE: &str = "infinite maps are not supported; disable Infinite in the map properties";

#[derive(Debug, Default)]
pub struct Tilemap {
    pub width: usize,
    pub height: usize,
    pub tile_width: usize,
    pub tile_height: usize,
    pub tilesets: Vec<Tileset>,
    pub layers: Vec<Layer>,
    pub objects: Vec<MapObject>,
}
#[derive(Debug)]
pub struct Tileset {
    pub first_gid: u32,
    pub image: String,
    pub image_width: usize,
    pub image_height: usize,
    pub tile_width: usize,
    pub tile_height: usize,
    pub columns: usize,
    pub tile_count: usize,
    pub margin: usize,
    pub spacing: usize,
    pub tiles: BTreeMap<u32, TileInfo>,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(u8)]
pub enum Collision {
    None,
    Solid,
    OneWay,
    SlopeRight,
    SlopeLeft,
    Custom,
}
#[derive(Debug)]
pub struct TileInfo {
    pub collision: Collision,
    pub shapes: Vec<Vec<[f32; 2]>>,
    pub trigger: Option<String>,
}
#[derive(Debug)]
pub struct Layer {
    pub name: String,
    pub width: usize,
    pub height: usize,
    pub gids: Vec<u32>,
    pub visible: bool,
    pub opacity: f32,
    pub collides: bool,
    pub offset: [f32; 2],
    pub parallax: [f32; 2],
}
#[derive(Debug)]
pub struct MapObject {
    pub id: usize,
    pub name: String,
    pub kind: String,
    pub x: f32,
    pub y: f32,
    pub width: f32,
    pub height: f32,
    pub properties: BTreeMap<String, String>,
}

fn property_text(v: &Value<'_>) -> Option<String> {
    match v {
        Value::Text(t) => Some(t.to_string()),
        Value::Number(n) if n.fract() == 0.0 && n.abs() < 1e15 => Some((*n as i64).to_string()),
        Value::Number(n) => {
            let s = format!("{n:?}");
            if let Some((mantissa, exponent)) = s.split_once('e') {
                Some(format!("{mantissa}e{:+03}", exponent.parse::<i32>().ok()?))
            } else {
                Some(s)
            }
        }
        Value::Bool(b) => Some(b.to_string()),
        _ => None,
    }
}

type Properties<'a> = HashMap<&'a str, Value<'a>>;
fn properties<'a>(o: &'a Object<'_>) -> Result<Properties<'a>> {
    let mut props = HashMap::new();
    let mut add = |key: &'a str, v: &'a Value<'_>, color: bool| -> Result<()> {
        if key.len() > 256 {
            return Err("property name is longer than 256 bytes".into());
        }
        let value = match v {
            Value::Text(t) if t.len() > 256 => {
                return Err(format!("property {key} is longer than 256 bytes"));
            }
            Value::Text(t) if color && t.len() == 9 && t.starts_with('#') => {
                let digits = &t[1..];
                let start = digits.chars().take(2).collect::<String>();
                Value::Text(format!("#{}{start}", &digits[start.len()..]).into())
            }
            Value::Text(t) => Value::Text(t.as_ref().into()),
            Value::Number(n) => Value::Number(*n),
            Value::Bool(b) => Value::Bool(*b),
            _ => Value::Null,
        };
        props.insert(key, value);
        Ok(())
    };
    match o.get("properties") {
        None => {}
        Some(Value::Array(list)) => {
            if list.len() > 64 {
                return Err("more than 64 properties".into());
            }
            for entry in list {
                let obj = entry.as_object("property must have a name")?;
                let name = obj.text("name")?.ok_or("property must have a name")?;
                if let Some(v) = obj.get("value") {
                    add(
                        name,
                        v,
                        obj.get("type").and_then(Value::as_str) == Some("color"),
                    )?;
                }
            }
        }
        Some(Value::Object(dict)) => {
            if dict.len() > 64 {
                return Err("more than 64 properties".into());
            }
            for (name, v) in dict {
                let color = matches!(o.get("propertytypes"),Some(Value::Object(types)) if types.get(name).and_then(Value::as_str)==Some("color"));
                add(name, v, color)?;
            }
        }
        _ => return Err("properties must be an array".into()),
    }
    Ok(props)
}

struct Parser {
    map: Tilemap,
    apple: bool,
    cells: usize,
    explicit: Vec<bool>,
    anchors: BTreeMap<usize, [f32; 2]>,
}
struct Group {
    name: String,
    offset: [f32; 2],
    parallax: [f32; 2],
    opacity: f32,
    visible: bool,
    collides: Option<bool>,
}
impl Parser {
    fn layers(&mut self, entries: &[Value<'_>], depth: usize, parent: &Group) -> Result<()> {
        if depth > 8 {
            return Err("layer groups nest deeper than 8".into());
        }
        for entry in entries {
            let o = entry.as_object("layer must be an object")?;
            let kind = o.text("type")?.ok_or("layer has no type")?;
            let local = o.text("name")?.unwrap_or("");
            let name = if parent.name.is_empty() {
                local.to_owned()
            } else {
                format!("{}/{local}", parent.name)
            };
            let offset = [
                parent.offset[0] + o.float("offsetx", 0.0)?,
                parent.offset[1] + o.float("offsety", 0.0)?,
            ];
            let visible = o.boolean("visible")?.unwrap_or(true) && parent.visible;
            let opacity = parent.opacity * o.float("opacity", 1.0)?.clamp(0.0, 1.0);
            let parallax = [
                parent.parallax[0] * o.float("parallaxx", 1.0)?,
                parent.parallax[1] * o.float("parallaxy", 1.0)?,
            ];
            if parallax.iter().any(|v| v.abs() > 1e7) {
                return Err(format!(
                    "Combined parallax exceeds the coordinate range for layer {name}"
                ));
            }
            let props = properties(o)?;
            let collides = props
                .get("collides")
                .map(|v| v.boolean("collides"))
                .transpose()?
                .or(parent.collides);
            match kind {
                "tilelayer" => {
                    if o.contains_key("chunks") {
                        return Err(INFINITE.into());
                    }
                    if self.map.layers.len() >= 16 {
                        return Err("map has more than 16 tile layers".into());
                    }
                    let width = o.int("width", 1, 4096, false)?.unwrap_or(self.map.width);
                    let height = o.int("height", 1, 4096, false)?.unwrap_or(self.map.height);
                    let cells = width * height;
                    self.cells = self
                        .cells
                        .checked_sub(cells)
                        .ok_or("tile layers have more than 1048576 cells in total")?;
                    let gids = data::gids(o, cells)?;
                    self.map.layers.push(Layer {
                        name,
                        width,
                        height,
                        gids,
                        visible,
                        opacity,
                        offset,
                        parallax,
                        collides: collides.unwrap_or(false),
                    });
                    self.explicit.push(collides.is_some());
                }
                "group" => self.layers(
                    o.list("layers")?,
                    depth + 1,
                    &Group {
                        name,
                        offset,
                        parallax,
                        opacity,
                        visible,
                        collides,
                    },
                )?,
                "objectgroup" => {
                    for item in o.list("objects")? {
                        let object = item.as_object("object must be an object")?;
                        if self.map.objects.len() >= 4096 {
                            return Err("map has more than 4096 objects".into());
                        }
                        let parsed = self.map_object(object, offset)?;
                        self.map.objects.push(parsed);
                    }
                }
                _ => {}
            }
        }
        Ok(())
    }
    fn map_object(&self, o: &Object<'_>, offset: [f32; 2]) -> Result<MapObject> {
        let id = o.int("id", 0, i32::MAX as usize, false)?.unwrap_or(0);
        let name = o.text("name")?.unwrap_or("").into();
        let kind = o.kind()?.unwrap_or("").into();
        let mut x = o.float("x", 0.0)?;
        let mut y = o.float("y", 0.0)?;
        let size = |v: f32| if v >= 0.0 { v } else { 0.0 };
        let width = size(o.float("width", 0.0)?);
        let height = size(o.float("height", 0.0)?);
        if let Some(v) = o.get("gid") {
            let n = v.number().ok_or("object gid must be a number")?;
            let tile = if n.fract() == 0.0 && (0.0..=u32::MAX as f64).contains(&n) {
                n as usize & GID_MASK
            } else {
                0
            };
            let anchor = self
                .anchors
                .range(..=tile)
                .next_back()
                .map_or([0.0, 1.0], |(_, p)| *p);
            x -= anchor[0] * width;
            y -= anchor[1] * height;
        }
        let properties = properties(o)?
            .into_iter()
            .filter_map(|(k, v)| Some((k.to_string(), property_text(&v)?)))
            .collect();
        Ok(MapObject {
            id,
            name,
            kind,
            x: x + offset[0],
            y: y + offset[1],
            width,
            height,
            properties,
        })
    }
}
const APPLE: bool = cfg!(target_vendor = "apple");

pub fn parse(bytes: &[u8]) -> Result<Tilemap> {
    read_map(bytes, None, APPLE)
}
pub fn parse_with_resources(
    bytes: &[u8],
    map_path: &str,
    tilesets: &HashMap<String, impl AsRef<[u8]>>,
) -> Result<Tilemap> {
    parse_as(APPLE, bytes, Some((map_path, tilesets)))
}
#[doc(hidden)]
pub fn parse_as<T: AsRef<[u8]>>(
    apple: bool,
    bytes: &[u8],
    resources: Option<(&str, &HashMap<String, T>)>,
) -> Result<Tilemap> {
    let Some((map_path, tilesets)) = resources else {
        return read_map(bytes, None, apple);
    };
    let map_path = tiles::resolve(map_path, "")?;
    let tilesets = tilesets
        .iter()
        .map(|(path, data)| (path.as_str(), data.as_ref()))
        .collect();
    read_map(bytes, Some((map_path, tilesets)), apple)
}
type Resources<'a> = (String, HashMap<&'a str, &'a [u8]>);
fn read_map(bytes: &[u8], resources: Option<Resources<'_>>, apple: bool) -> Result<Tilemap> {
    if bytes.len() > MAX_BYTES {
        return Err(format!("map is {} bytes, limit {MAX_BYTES}", bytes.len()));
    }
    let text = json::utf8(bytes, apple).ok_or("map is not valid JSON")?;
    let o = json::object(&text, "map", apple)?;
    let orientation = o.text("orientation")?.unwrap_or("orthogonal");
    if orientation != "orthogonal" {
        return Err(format!(
            "orientation {orientation} is not supported; only orthogonal maps are"
        ));
    }
    if o.boolean("infinite")? == Some(true) {
        return Err(INFINITE.into());
    }
    let width = o.required("width", 1, 4096, false)?;
    let height = o.required("height", 1, 4096, false)?;
    if width * height > MAX_CELLS {
        return Err(format!(
            "map has {} cells, limit {MAX_CELLS}",
            width * height
        ));
    }
    let tile_width = o.required("tilewidth", 1, 4096, false)?;
    let tile_height = o.required("tileheight", 1, 4096, false)?;
    let mut parser = Parser {
        map: Tilemap {
            width,
            height,
            tile_width,
            tile_height,
            ..Default::default()
        },
        apple,
        cells: MAX_CELLS,
        explicit: Vec::new(),
        anchors: BTreeMap::new(),
    };
    let sets = o.list("tilesets")?;
    if sets.len() > 32 {
        return Err(format!("map has {} tilesets, limit 32", sets.len()));
    }
    let mut budget = MAX_BYTES - bytes.len();
    for entry in sets {
        let set = parser.tileset(
            entry.as_object("tileset must be an object")?,
            resources.as_ref(),
            &mut budget,
        )?;
        if parser
            .map
            .tilesets
            .iter()
            .any(|s| s.first_gid == set.first_gid)
        {
            return Err(format!("two tilesets share firstgid {}", set.first_gid));
        }
        parser.map.tilesets.push(set);
    }
    parser.layers(
        o.list("layers")?,
        1,
        &Group {
            name: String::new(),
            offset: [0.0; 2],
            parallax: [1.0; 2],
            opacity: 1.0,
            visible: true,
            collides: None,
        },
    )?;
    if !parser.map.layers.iter().any(|l| l.collides) {
        for (layer, explicit) in parser.map.layers.iter_mut().zip(parser.explicit) {
            if !explicit {
                layer.collides = true
            }
        }
    }
    Ok(parser.map)
}
