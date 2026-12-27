#![forbid(unsafe_code)]

use crate::{LoomBridgeAnswer, bytes};
use loom_tiled_import::{Tilemap, parse, parse_with_resources};
use std::collections::HashMap;

const REFUSED: u8 = 0;
const READ: u8 = 1;

struct Reply(Vec<u8>);

impl Reply {
    fn word(&mut self, value: u32) {
        self.0.extend_from_slice(&value.to_le_bytes())
    }
    fn words(&mut self, values: &[usize]) {
        for &value in values {
            self.word(value as u32)
        }
    }
    fn floats(&mut self, values: &[f32]) {
        for value in values {
            self.word(value.to_bits())
        }
    }
    fn text(&mut self, text: &str) {
        self.word(text.len() as u32);
        self.0.extend_from_slice(text.as_bytes())
    }
    fn map(&mut self, map: Tilemap) {
        self.words(&[
            map.width,
            map.height,
            map.tile_width,
            map.tile_height,
            map.tilesets.len(),
        ]);
        for set in map.tilesets {
            self.word(set.first_gid);
            self.text(&set.image);
            self.words(&[
                set.image_width,
                set.image_height,
                set.tile_width,
                set.tile_height,
                set.columns,
                set.tile_count,
                set.margin,
                set.spacing,
                set.tiles.len(),
            ]);
            for (id, info) in set.tiles {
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
        self.word(map.layers.len() as u32);
        for layer in map.layers {
            self.text(&layer.name);
            self.words(&[
                layer.width,
                layer.height,
                layer.visible as usize,
                layer.collides as usize,
            ]);
            self.floats(&[
                layer.opacity,
                layer.offset[0],
                layer.offset[1],
                layer.parallax[0],
                layer.parallax[1],
            ]);
            self.word(layer.gids.len() as u32);
            self.0
                .extend(layer.gids.iter().flat_map(|gid| gid.to_le_bytes()));
        }
        self.word(map.objects.len() as u32);
        for object in map.objects {
            self.word(object.id as u32);
            self.text(&object.name);
            self.text(&object.kind);
            self.floats(&[object.x, object.y, object.width, object.height]);
            self.word(object.properties.len() as u32);
            for (name, value) in object.properties {
                self.text(&name);
                self.text(&value)
            }
        }
    }
}

fn take<'a>(input: &mut &'a [u8]) -> Option<&'a [u8]> {
    let (length, rest) = input.split_first_chunk()?;
    let length = usize::try_from(u64::from_le_bytes(*length)).ok()?;
    let (taken, rest) = rest.split_at_checked(length)?;
    *input = rest;
    Some(taken)
}

fn text<'a>(input: &mut &'a [u8]) -> Option<&'a str> {
    std::str::from_utf8(take(input)?).ok()
}

fn answer(map: &[u8], mut resources: &[u8]) -> Option<Vec<u8>> {
    let result = if resources.is_empty() {
        parse(map)
    } else {
        let map_path = text(&mut resources)?;
        let mut tilesets = HashMap::new();
        while !resources.is_empty() {
            let path = text(&mut resources)?.to_owned();
            tilesets.insert(path, take(&mut resources)?);
        }
        parse_with_resources(map, map_path, &tilesets)
    };
    let mut reply = Reply(Vec::new());
    match result {
        Ok(map) => {
            reply.0.push(READ);
            reply.map(map)
        }
        Err(message) => {
            reply.0.push(REFUSED);
            reply.text(&message)
        }
    }
    Some(reply.0)
}

pub(crate) fn read(map: Option<&[u8]>, resources: Option<&[u8]>) -> LoomBridgeAnswer {
    bytes(|| answer(map?, resources?))
}

#[cfg(test)]
mod tests {
    use super::*;

    const MAP: &[u8] = br#"{"width":2,"height":1,"tilewidth":8,"tileheight":8,"tilesets":[{"firstgid":1,"source":"a.tsj"}],"layers":[{"type":"tilelayer","data":[1,4294967295]}]}"#;

    fn resources(entries: &[&[u8]]) -> Vec<u8> {
        entries
            .iter()
            .flat_map(|entry| {
                (entry.len() as u64)
                    .to_le_bytes()
                    .into_iter()
                    .chain(entry.iter().copied())
            })
            .collect()
    }

    #[test]
    fn a_map_comes_back_with_its_cells() {
        let files = resources(&[b"level.tmj", b"a.tsj", br#"{"tilewidth":8,"tileheight":8}"#]);
        let out = answer(MAP, &files).unwrap();
        assert_eq!(out[0], READ);
        assert_eq!(out[1..5], 2u32.to_le_bytes());
        assert!(
            out.windows(8)
                .any(|w| w == [1, 0, 0, 0, 255, 255, 255, 255])
        );
    }

    #[test]
    fn a_refusal_carries_its_message() {
        let out = answer(MAP, &[]).unwrap();
        assert_eq!(out[0], REFUSED);
        assert_eq!(out[5..], *b"external tileset a.tsj; embed it in the map");
    }

    #[test]
    fn a_request_that_is_cut_is_refused_at_the_border() {
        let files = resources(&[b"level.tmj", b"a.tsj", b"{}"]);
        for length in [1, 8, 16, files.len() - 1] {
            assert!(answer(MAP, &files[..length]).is_none(), "{length}");
        }
        assert!(answer(MAP, &resources(&[&[0xff]])).is_none());
    }
}
