#![forbid(unsafe_code)]

use loom_tiled_import::{MAX_BYTES, parse, parse_as, parse_with_resources};

fn read_as(apple: bool, data: &[u8]) -> Result<loom_tiled_import::Tilemap, String> {
    parse_as::<Vec<u8>>(apple, data, None)
}
use std::collections::HashMap;

fn map(field: &str) -> String {
    format!(r#"{{"width":1,"height":1,"tilewidth":1,"tileheight":1,{field}}}"#)
}

fn layers(entries: &str) -> String {
    map(&format!(r#""layers":[{entries}]"#))
}

#[test]
fn byte_budget_includes_each_external_tileset() {
    let mut data = map(r#""tilesets":[{"source":"a.tsj","firstgid":1}]"#).into_bytes();
    let mut asset = br#"{"tilewidth":1,"tileheight":1,"image":"a.png"}"#.to_vec();
    asset.resize(MAX_BYTES - data.len(), b' ');
    let valid = HashMap::from([("a.tsj".to_owned(), asset)]);
    assert!(parse_with_resources(&data, "level.tmj", &valid).is_ok());
    data.push(b' ');
    assert!(
        parse_with_resources(&data, "level.tmj", &valid)
            .unwrap_err()
            .contains("map and tilesets exceed 8388608 bytes")
    );
    data.resize(MAX_BYTES + 1, b' ');
    assert_eq!(
        parse(&data).unwrap_err(),
        "map is 8388609 bytes, limit 8388608"
    );
}

#[test]
fn nested_groups_and_total_layer_cells_are_bounded() {
    let tile = r#"{"type":"tilelayer","data":[0]}"#;
    let mut entry = tile.to_string();
    for _ in 0..7 {
        entry = format!(r#"{{"type":"group","layers":[{entry}]}}"#);
    }
    assert_eq!(parse(layers(&entry).as_bytes()).unwrap().layers.len(), 1);
    entry = format!(r#"{{"type":"group","layers":[{entry}]}}"#);
    assert_eq!(
        parse(layers(&entry).as_bytes()).unwrap_err(),
        "layer groups nest deeper than 8"
    );
    assert_eq!(
        parse(layers(&[tile; 16].join(",")).as_bytes())
            .unwrap()
            .layers
            .len(),
        16
    );
    assert_eq!(
        parse(layers(&[tile; 17].join(",")).as_bytes()).unwrap_err(),
        "map has more than 16 tile layers"
    );
    let two = layers(&format!(
        r#"{tile},{{"type":"tilelayer","width":1024,"height":1024}}"#
    ));
    assert_eq!(
        parse(two.as_bytes()).unwrap_err(),
        "tile layers have more than 1048576 cells in total"
    );
}

#[test]
fn object_property_and_set_counts_are_checked() {
    let entries = vec!["{}"; 4097].join(",");
    let objects = layers(&format!(
        r#"{{"type":"objectgroup","objects":[{entries}]}}"#
    ));
    assert_eq!(
        parse(objects.as_bytes()).unwrap_err(),
        "map has more than 4096 objects"
    );
    let fields = (0..65)
        .map(|i| format!(r#""key{i}":true"#))
        .collect::<Vec<_>>()
        .join(",");
    let props = layers(&format!(
        r#"{{"type":"tilelayer","properties":{{{fields}}},"data":[0]}}"#
    ));
    assert_eq!(
        parse(props.as_bytes()).unwrap_err(),
        "more than 64 properties"
    );
    let sets = map(&format!(r#""tilesets":[{}]"#, ["{}"; 33].join(",")));
    assert_eq!(
        parse(sets.as_bytes()).unwrap_err(),
        "map has 33 tilesets, limit 32"
    );
}

fn said(text: &str) -> Option<String> {
    parse(text.as_bytes()).err()
}

fn assert_limit(at: String, over: String, message: &str) {
    assert_eq!(said(&at), None, "{message}");
    assert_eq!(said(&over).as_deref(), Some(message));
}

fn supplied(entry: &str, asset: String) -> Option<String> {
    let text = map(&format!(r#""tilesets":[{entry}]"#));
    let files = HashMap::from([("a.tsj".to_owned(), asset.into_bytes())]);
    parse_with_resources(text.as_bytes(), "level.tmj", &files).err()
}

fn referred(fields: &str) -> Option<String> {
    supplied(
        r#"{"firstgid":1,"source":"a.tsj"}"#,
        format!(r#"{{"tilewidth":1,"tileheight":1{fields}}}"#),
    )
}

#[test]
fn a_map_of_exactly_the_byte_limit_is_read() {
    let mut data = map(r#""layers":[]"#).into_bytes();
    data.resize(MAX_BYTES, b' ');
    assert!(parse(&data).is_ok());
    data.push(b' ');
    assert_eq!(
        parse(&data).unwrap_err(),
        "map is 8388609 bytes, limit 8388608"
    );
}

#[test]
fn strings_stop_after_256_bytes() {
    let (at, over) = ("a".repeat(256), "a".repeat(257));
    let name = |n: &str| {
        layers(&format!(
            r#"{{"type":"tilelayer","name":"{n}","data":[0]}}"#
        ))
    };
    assert_limit(name(&at), name(&over), "name is longer than 256 bytes");
    let value = |v: &str| {
        layers(&format!(
            r#"{{"type":"tilelayer","properties":{{"k":"{v}"}},"data":[0]}}"#
        ))
    };
    assert_limit(
        value(&at),
        value(&over),
        "property k is longer than 256 bytes",
    );
    let key = |k: &str| {
        layers(&format!(
            r#"{{"type":"tilelayer","properties":{{"{k}":1}},"data":[0]}}"#
        ))
    };
    assert_limit(
        key(&at),
        key(&over),
        "property name is longer than 256 bytes",
    );
    let refused = |n: &str| said(&map(&format!(r#""tilesets":[{{"source":"{n}"}}]"#))).unwrap();
    assert_eq!(
        refused(&over),
        format!("external tileset {at}; embed it in the map")
    );
}

#[test]
fn paths_stop_after_256_bytes() {
    let files = HashMap::<String, Vec<u8>>::new();
    let text = map(r#""layers":[]"#);
    let read = |path: &str| parse_with_resources(text.as_bytes(), path, &files).err();
    assert_eq!(read(&"a".repeat(256)), None);
    assert_eq!(
        read(&"a".repeat(257)).as_deref(),
        Some("expected a relative asset path of at most 256 bytes")
    );
    let directory = format!("{}/m.tmj", "d".repeat(200));
    let image = |length: usize| {
        let text = map(&format!(
            r#""tilesets":[{{"firstgid":1,"image":"{}"}}]"#,
            "i".repeat(length)
        ));
        parse_with_resources(text.as_bytes(), &directory, &files).err()
    };
    assert_eq!(image(55), None);
    assert_eq!(
        image(56).as_deref(),
        Some("resolved asset path exceeds 256 bytes")
    );
}

#[test]
fn a_path_with_a_control_or_format_character_is_refused() {
    let files = HashMap::<String, Vec<u8>>::new();
    let text = map(r#""layers":[]"#);
    for c in [
        '\0',
        '\u{1f}',
        '\u{7f}',
        '\u{9f}',
        '\u{ad}',
        '\u{600}',
        '\u{605}',
        '\u{61c}',
        '\u{6dd}',
        '\u{70f}',
        '\u{890}',
        '\u{8e2}',
        '\u{180e}',
        '\u{200b}',
        '\u{202e}',
        '\u{2064}',
        '\u{206f}',
        '\u{feff}',
        '\u{fff9}',
        '\u{110bd}',
        '\u{110cd}',
        '\u{13430}',
        '\u{1bca0}',
        '\u{1d173}',
        '\u{e0001}',
        '\u{e007f}',
        ':',
    ] {
        assert!(
            parse_with_resources(text.as_bytes(), &format!("a{c}b"), &files).is_err(),
            "{:x}",
            u32::from(c)
        );
    }
}

#[test]
fn properties_and_collision_objects_stop_after_64() {
    let listed = |count: usize| {
        let entries = (0..count)
            .map(|i| format!(r#"{{"name":"k{i}","value":1}}"#))
            .collect::<Vec<_>>()
            .join(",");
        layers(&format!(
            r#"{{"type":"tilelayer","properties":[{entries}],"data":[0]}}"#
        ))
    };
    assert_limit(listed(64), listed(65), "more than 64 properties");
    let keyed = |count: usize| {
        let entries = (0..count)
            .map(|i| format!(r#""k{i}":1"#))
            .collect::<Vec<_>>()
            .join(",");
        layers(&format!(
            r#"{{"type":"tilelayer","properties":{{{entries}}},"data":[0]}}"#
        ))
    };
    assert_limit(keyed(64), keyed(65), "more than 64 properties");
    let objects = |count: usize| {
        let entries = vec!["{}"; count].join(",");
        map(&format!(
            r#""tilesets":[{{"firstgid":1,"tiles":[{{"id":0,"objectgroup":{{"objects":[{entries}]}}}}]}}]"#
        ))
    };
    assert_limit(
        objects(64),
        objects(65),
        "tile has more than 64 collision objects",
    );
}

#[test]
fn tile_entries_stop_after_65536() {
    let entries = |count: usize| {
        let tiles = (0..count)
            .map(|i| format!(r#"{{"id":{i}}}"#))
            .collect::<Vec<_>>()
            .join(",");
        map(&format!(
            r#""tilesets":[{{"firstgid":1,"tiles":[{tiles}]}}]"#
        ))
    };
    assert_limit(
        entries(65536),
        entries(65537),
        "tileset has more than 65536 tile entries",
    );
}

fn tile(objects: &str, properties: &str) -> String {
    map(&format!(
        r#""tilesets":[{{"firstgid":1,"tilewidth":4096,"tileheight":4096,"tiles":[{{"id":0,{properties}"objectgroup":{{"objects":[{objects}]}}}}]}}]"#
    ))
}

fn polygon(points: &[(f64, f64)]) -> String {
    let points = points
        .iter()
        .map(|(x, y)| format!(r#"{{"x":{x},"y":{y}}}"#))
        .collect::<Vec<_>>()
        .join(",");
    format!(r#"{{"polygon":[{points}]}}"#)
}

fn round(count: usize) -> Vec<(f64, f64)> {
    (0..count)
        .map(|i| {
            let angle = std::f64::consts::TAU * i as f64 / count as f64;
            (2000.0 + 1000.0 * angle.cos(), 2000.0 + 1000.0 * angle.sin())
        })
        .collect()
}

const CONCAVE: &str = r#""properties":{"preserveConcavity":true},"#;

#[test]
fn polygons_stop_after_256_points_and_50_corners() {
    assert_limit(
        tile(&polygon(&round(256)), ""),
        tile(&polygon(&round(257)), ""),
        "collision polygon has more than 256 points",
    );
    assert_limit(
        tile(&polygon(&round(50)), CONCAVE),
        tile(&polygon(&round(51)), CONCAVE),
        "collision polygon has more than 50 corners; simplify it",
    );
}

#[test]
fn a_tile_stops_after_eight_convex_shapes_and_eight_corners() {
    let squares = |count: usize| {
        let square = r#"{"width":16,"height":16}"#;
        tile(&vec![square; count].join(","), CONCAVE)
    };
    assert_limit(
        squares(8),
        squares(9),
        "tile collision needs more than 8 convex shapes; simplify its objects",
    );
    let shapes = |points: usize| {
        let read = parse(tile(&polygon(&round(points)), "").as_bytes()).unwrap();
        read.tilesets[0].tiles[&0].shapes[0].len()
    };
    assert_eq!((shapes(8), shapes(9)), (8, 8));
}

#[test]
fn pixel_and_image_sizes_stop_at_their_limits() {
    for key in ["tilewidth", "tileheight"] {
        let of_map = |v: usize| {
            format!(r#"{{"width":1,"height":1,"tilewidth":1,"tileheight":1,"{key}":{v}}}"#)
        };
        assert_limit(
            of_map(4096),
            of_map(4097),
            &format!("{key} must be a number in 1...4096"),
        );
    }
    for (key, low, high) in [
        ("tilewidth", 1, 4096),
        ("tileheight", 1, 4096),
        ("margin", 0, 4096),
        ("spacing", 0, 4096),
        ("imagewidth", 0, 65536),
        ("imageheight", 0, 65536),
        ("columns", 0, 65536),
    ] {
        let of_set = |v: usize| {
            map(&format!(
                r#""tilesets":[{{"firstgid":1,"tilecount":1,"{key}":{v}}}]"#
            ))
        };
        assert_limit(
            of_set(high),
            of_set(high + 1),
            &format!("{key} must be a number in {low}...{high}"),
        );
    }
}

#[test]
fn coordinates_stop_at_ten_million() {
    for key in ["offsetx", "offsety", "opacity", "parallaxx", "parallaxy"] {
        let layer = |v: &str| layers(&format!(r#"{{"type":"tilelayer","{key}":{v},"data":[0]}}"#));
        let message = format!("{key} must be a finite number within ±10000000");
        assert_limit(layer("10000000"), layer("10000001"), &message);
        assert_limit(layer("-10000000"), layer("-10000001"), &message);
    }
    for key in ["x", "y", "width", "height"] {
        let object = |v: &str| {
            layers(&format!(
                r#"{{"type":"objectgroup","objects":[{{"{key}":{v}}}]}}"#
            ))
        };
        assert_limit(
            object("10000000"),
            object("10000001"),
            &format!("{key} must be a finite number within ±10000000"),
        );
    }
    let product = |group: usize, layer: usize| {
        layers(&format!(
            r#"{{"type":"group","name":"g","parallaxy":{group},"layers":[{{"type":"tilelayer","name":"l","parallaxy":{layer},"data":[0]}}]}}"#
        ))
    };
    assert_limit(
        product(10, 1_000_000),
        product(11, 909_091),
        "Combined parallax exceeds the coordinate range for layer g/l",
    );
    let nested = |v: &str| {
        layers(&format!(
            r#"{{"type":"group","name":"g","parallaxx":10000,"layers":[{{"type":"tilelayer","name":"l","parallaxx":{v},"data":[0]}}]}}"#
        ))
    };
    assert_limit(
        nested("1000"),
        nested("1001"),
        "Combined parallax exceeds the coordinate range for layer g/l",
    );
}

#[test]
fn sides_and_cells_stop_at_their_limits() {
    let sized = |w: usize, h: usize| {
        format!(r#"{{"width":{w},"height":{h},"tilewidth":1,"tileheight":1}}"#)
    };
    assert_limit(
        sized(4096, 1),
        sized(4097, 1),
        "width must be a number in 1...4096",
    );
    assert_limit(
        sized(1, 4096),
        sized(1, 4097),
        "height must be a number in 1...4096",
    );
    assert_limit(
        sized(1024, 1024),
        sized(1025, 1024),
        "map has 1049600 cells, limit 1048576",
    );
    for key in ["width", "height"] {
        let layer = |v: usize| {
            let zeros = vec!["0"; v].join(",");
            layers(&format!(
                r#"{{"type":"tilelayer","{key}":{v},"data":[{zeros}]}}"#
            ))
        };
        assert_limit(
            layer(4096),
            layer(4097),
            &format!("{key} must be a number in 1...4096"),
        );
    }
    let total = |last: usize| {
        let zeros = vec!["0"; 1024 * 1023].join(",");
        let rest = vec!["0"; last].join(",");
        layers(&format!(
            r#"{{"type":"tilelayer","width":1024,"height":1023,"data":[{zeros}]}},{{"type":"tilelayer","width":{last},"height":1,"data":[{rest}]}}"#
        ))
    };
    assert_limit(
        total(1024),
        total(1025),
        "tile layers have more than 1048576 cells in total",
    );
    let fitted = |columns: usize, rows: usize| {
        map(&format!(
            r#""tilesets":[{{"firstgid":1,"columns":{columns},"imageheight":{rows}}}]"#
        ))
    };
    assert_limit(
        fitted(1024, 1024),
        fitted(17, 61681),
        "tileset at firstgid 1 has too many tiles",
    );
    let count = |v: usize| map(&format!(r#""tilesets":[{{"firstgid":1,"tilecount":{v}}}]"#));
    assert_limit(
        count(1048576),
        count(1048577),
        "tilecount must be a number in 0...1048576",
    );
    let id = |v: usize| {
        map(&format!(
            r#""tilesets":[{{"firstgid":1,"tiles":[{{"id":{v}}}]}}]"#
        ))
    };
    assert_limit(
        id(1048576),
        id(1048577),
        "id must be a number in 0...1048576",
    );
}

#[test]
fn set_and_object_counts_are_read_up_to_their_limits() {
    let sets = |count: usize| {
        let sets = (1..=count)
            .map(|i| format!(r#"{{"firstgid":{i}}}"#))
            .collect::<Vec<_>>()
            .join(",");
        map(&format!(r#""tilesets":[{sets}]"#))
    };
    assert_limit(sets(32), sets(33), "map has 33 tilesets, limit 32");
    let objects = |count: usize| {
        let entries = vec!["{}"; count].join(",");
        layers(&format!(
            r#"{{"type":"objectgroup","objects":[{entries}]}}"#
        ))
    };
    assert_limit(
        objects(4096),
        objects(4097),
        "map has more than 4096 objects",
    );
}

#[test]
fn gids_and_object_ids_stop_at_their_limits() {
    let first = |v: usize| map(&format!(r#""tilesets":[{{"firstgid":{v},"tilecount":0}}]"#));
    assert_limit(
        first(0x0fff_ffff),
        first(0x1000_0000),
        "firstgid must be a number in 1...268435455",
    );
    assert_eq!(
        said(&first(0)).as_deref(),
        Some("firstgid must be a number in 1...268435455")
    );
    let tiles = |count: usize| {
        map(&format!(
            r#""tilesets":[{{"firstgid":268435454,"tilecount":{count}}}]"#
        ))
    };
    assert_limit(
        tiles(2),
        tiles(3),
        "tileset at firstgid 268435454 has too many tiles",
    );
    let strict = |id: usize| {
        supplied(
            r#"{"firstgid":268435454,"source":"a.tsj"}"#,
            format!(r#"{{"tilewidth":1,"tileheight":1,"tiles":[{{"id":{id}}}]}}"#),
        )
    };
    assert_eq!(strict(1), None);
    assert_eq!(
        strict(2).as_deref(),
        Some("external tileset a.tsj: tile id 2 exceeds the gid range")
    );
    assert_eq!(referred(""), None);
    let object = |id: &str| {
        layers(&format!(
            r#"{{"type":"objectgroup","objects":[{{"id":{id}}}]}}"#
        ))
    };
    assert_limit(
        object("2147483647"),
        object("2147483648"),
        "id must be a number in 0...2147483647",
    );
}

#[test]
fn json_nesting_stops_at_512() {
    let nested = |depth: usize| {
        map(&format!(
            r#""note":{}{}"#,
            "[".repeat(depth - 1),
            "]".repeat(depth - 1)
        ))
    };
    assert_limit(nested(512), nested(513), "map is not valid JSON");
}

#[test]
fn maps_in_utf16_and_utf32_are_read() {
    let text = layers(r#"{"type":"tilelayer","name":"z\u00e9 😀","data":[7]}"#);
    let marked = format!("\u{feff}{text}");
    for text in [&text, &marked] {
        for big in [false, true] {
            let wide: Vec<u8> = text
                .encode_utf16()
                .flat_map(|u| {
                    if big {
                        u.to_be_bytes()
                    } else {
                        u.to_le_bytes()
                    }
                })
                .collect();
            let wider: Vec<u8> = text
                .chars()
                .map(u32::from)
                .flat_map(|u| {
                    if big {
                        u.to_be_bytes()
                    } else {
                        u.to_le_bytes()
                    }
                })
                .collect();
            for (data, width) in [(wide, 2), (wider, 4)] {
                for apple in [false, true] {
                    if apple && data.starts_with(&[0xff, 0xfe, 0, 0]) {
                        assert_eq!(read_as(apple, &data).unwrap_err(), "map is not valid JSON");
                        continue;
                    }
                    assert_eq!(read_as(apple, &data).unwrap().layers[0].gids, [7]);
                    assert!(read_as(apple, &data[..data.len() - width]).is_err());
                    let mut longer = data.clone();
                    longer.resize(data.len() + width - 1, b'A');
                    assert_eq!(read_as(apple, &longer).unwrap().layers[0].gids, [7]);
                    longer.push(b'A');
                    assert!(read_as(apple, &longer).is_err());
                }
            }
        }
    }
}

#[test]
fn a_second_byte_order_mark_and_broken_units_are_refused() {
    let text = map(r#""layers":[]"#);
    let marks: [(&[u8], usize, bool); 5] = [
        (&[0xef, 0xbb, 0xbf], 1, false),
        (&[0xff, 0xfe], 2, false),
        (&[0xfe, 0xff], 2, true),
        (&[0xff, 0xfe, 0, 0], 4, false),
        (&[0, 0, 0xfe, 0xff], 4, true),
    ];
    for (mark, width, big) in marks {
        let units = |text: &str| -> Vec<u8> {
            text.bytes()
                .flat_map(|b| {
                    let mut unit = vec![0; width];
                    unit[if big { width - 1 } else { 0 }] = b;
                    unit
                })
                .collect()
        };
        let once = [mark, &units(&text)].concat();
        assert!(read_as(false, &once).is_ok(), "{mark:?}");
        assert_eq!(
            read_as(true, &once).is_ok(),
            mark != [0xff, 0xfe, 0, 0],
            "{mark:?}"
        );
        assert!(parse(&[mark, &once].concat()).is_err(), "{mark:?}");
        assert!(parse(mark).is_err(), "{mark:?}");
        let surrogate: &[u8] = match (width, big) {
            (2, false) => &[0, 0xd8],
            (2, true) => &[0xd8, 0],
            (4, false) => &[0, 0xd8, 0, 0],
            (4, true) => &[0, 0, 0xd8, 0],
            _ => &[0xff],
        };
        let broken = [once.as_slice(), surrogate].concat();
        assert!(parse(&broken).is_err(), "{mark:?}");
    }
}
