#![forbid(unsafe_code)]
use loom_tiled_import::{Tilemap, parse_as};
use std::{
    collections::HashMap,
    io::{self, BufRead, BufWriter, Write},
};

struct Output(Vec<u8>);
impl Output {
    fn word(&mut self, v: u32) {
        self.0.extend_from_slice(&v.to_le_bytes())
    }
    fn values(&mut self, values: &[usize]) {
        for &v in values {
            self.word(v as u32)
        }
    }
    fn floats(&mut self, values: &[f32]) {
        for v in values {
            self.word(v.to_bits())
        }
    }
    fn text(&mut self, text: &str) {
        self.word(text.len() as u32);
        self.0.extend_from_slice(text.as_bytes())
    }
    fn map(&mut self, m: Tilemap) {
        self.values(&[
            1,
            m.width,
            m.height,
            m.tile_width,
            m.tile_height,
            m.tilesets.len(),
        ]);
        for t in m.tilesets {
            self.word(t.first_gid);
            self.text(&t.image);
            self.values(&[
                t.image_width,
                t.image_height,
                t.tile_width,
                t.tile_height,
                t.columns,
                t.tile_count,
                t.margin,
                t.spacing,
                t.tiles.len(),
            ]);
            for (id, info) in t.tiles {
                self.word(id);
                self.word(info.collision as u32);
                self.text(info.trigger.as_deref().unwrap_or(""));
                self.word(info.shapes.len() as u32);
                for shape in info.shapes {
                    self.word(shape.len() as u32);
                    for point in shape {
                        self.floats(&point)
                    }
                }
            }
        }
        self.word(m.layers.len() as u32);
        for l in m.layers {
            self.text(&l.name);
            self.values(&[l.width, l.height, l.visible as usize, l.collides as usize]);
            self.floats(&[
                l.opacity,
                l.offset[0],
                l.offset[1],
                l.parallax[0],
                l.parallax[1],
            ]);
            for gid in l.gids {
                self.word(gid)
            }
        }
        self.word(m.objects.len() as u32);
        for o in m.objects {
            self.word(o.id as u32);
            self.text(&o.name);
            self.text(&o.kind);
            self.floats(&[o.x, o.y, o.width, o.height]);
            self.word(o.properties.len() as u32);
            for (k, v) in o.properties {
                self.text(&k);
                self.text(&v)
            }
        }
    }
}
fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut sink = BufWriter::new(io::stdout().lock());
    let mut out = Output(Vec::new());
    let apple = std::env::var_os("TILED_APPLE").map_or(cfg!(target_vendor = "apple"), |v| v == "1");
    for row in io::stdin().lock().lines() {
        let row = row?;
        let mut parts = row
            .split(' ')
            .map(|s| loom_wire_bytes::decode_base64(s.as_bytes()).ok_or("base64"));
        let bytes = parts.next().ok_or("data")??;
        let map = match parts.next() {
            Some(set) => parse_as(
                apple,
                &bytes,
                Some((
                    "maps/main.tmj",
                    &HashMap::from([("tiles/a.tsj".into(), set?)]),
                )),
            ),
            None => parse_as::<Vec<u8>>(apple, &bytes, None),
        };
        out.0.clear();
        match map {
            Ok(m) => out.map(m),
            Err(error) => {
                out.word(0);
                out.text(&error)
            }
        }
        sink.write_all(&(out.0.len() as u64).to_le_bytes())?;
        sink.write_all(&out.0)?;
    }
    Ok(())
}
