use super::{huffman::Bits, *};
pub(super) fn rgb([r, g, b]: [u8; 3], a: u8) -> [u8; 4] {
    if a == 255 {
        return [r, g, b, 255];
    }
    let scale = |x: u8| ((u16::from(x) * u16::from(a) + 127) / 255) as u8;
    [scale(r), scale(g), scale(b), a]
}
pub(super) fn decode(data: &[u8], options: Options, alpha: bool) -> Option<Image> {
    if data.get(8..12)? != b"WEBP" {
        return None;
    }
    let end = word(data, 4)?.checked_add(8)?;
    let data = data.get(..end)?;
    let mut start = 12;
    let mut canvas = None;
    let mut plane = None;
    while start + 8 <= end {
        let body = start + 8;
        let count = word(data, start + 4)?;
        let bytes = data[body..].get(..count)?;
        match &data[start..start + 4] {
            b"VP8X" => {
                if start != 12 || bytes.len() < 10 || bytes[0] & 2 != 0 {
                    return None;
                }
                canvas = Some(((word(bytes, 4)? & 0xffffff) + 1, (word(bytes, 6)? >> 8) + 1))
            }
            b"ALPH" if canvas.is_some() => {
                plane.get_or_insert(bytes);
            }
            b"VP8 " => return vp8::decode(bytes, canvas, plane, options, alpha),
            b"VP8L" => {
                let r = &mut Bits::new(bytes);
                if r.bits(8)? != 47 {
                    return None;
                }
                let w = r.bits(14)? + 1;
                let h = r.bits(14)? + 1;
                if r.bits(4)? & 14 != 0
                    || w * h > options.source_pixels
                    || canvas.is_some_and(|c| c != (w, h))
                {
                    return None;
                }
                let pixels = lossless::pixels(r, w, h)?;
                return Some(Image::render(
                    w,
                    h,
                    options.limits.texture_dimension,
                    |y, row| {
                        for (dst, p) in row.as_chunks_mut::<4>().0.iter_mut().zip(&pixels[y * w..])
                        {
                            let [b, g, r, a] = p.to_le_bytes();
                            *dst = rgb([r, g, b], if alpha { a } else { 255 })
                        }
                    },
                ));
            }
            _ if canvas.is_none() => return None,
            _ => {}
        }
        start = body + count + count % 2
    }
    None
}
pub(super) fn opacity(src: &[u8], w: usize, h: usize) -> Option<Vec<u8>> {
    let (&header, body) = src.split_first()?;
    if body.is_empty() || header >> 4 & 3 > 1 {
        return None;
    }
    let mut plane = match header & 3 {
        0 => body.get(..w * h)?.to_vec(),
        1 => lossless::pixels(&mut Bits::new(body), w, h)?
            .into_iter()
            .map(|v| (v >> 8) as u8)
            .collect(),
        _ => return None,
    };
    let filter = header >> 2 & 3;
    if filter > 0 {
        for i in 1..plane.len() {
            let guess = if i < w {
                plane[i - 1]
            } else if i % w == 0 {
                plane[i - w]
            } else {
                let a = plane[i - 1];
                let b = plane[i - w];
                match filter {
                    1 => a,
                    2 => b,
                    _ => (i32::from(a) + i32::from(b) - i32::from(plane[i - w - 1])).clamp(0, 255)
                        as u8,
                }
            };
            plane[i] = plane[i].wrapping_add(guess)
        }
    }
    Some(plane)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn webp_reference_pixels_and_bounds() {
        let fixtures = include_str!("../../tests/fixtures/webp.txt");
        let mut count = 0;
        for line in fixtures.lines().filter(|s| s.contains("Sample(name: \"")) {
            let field = |key: &str| {
                line.split_once(key)
                    .unwrap()
                    .1
                    .split([',', '"'])
                    .next()
                    .unwrap()
            };
            let data = loom_wire_bytes::decode_base64(field("webp: \"").as_bytes()).unwrap();
            let expected = u32::from_str_radix(field("checksum: 0x"), 16).unwrap();
            let w = field("width: ").parse::<usize>().unwrap();
            let h = field("height: ").parse::<usize>().unwrap();
            let mut options = Options::from(loom_model_payload::Limits::UNTRUSTED);
            options.source_pixels = w * h;
            options.limits.texture_dimension = w.max(h);
            let image = decode(&data, options, true).unwrap();
            assert_eq!((image.width, image.height), (w, h));
            assert_eq!(
                loom_wire_bytes::crc32(&image.pixels),
                expected,
                "{}",
                field("name: \"")
            );
            for i in 0..data.len() {
                assert!(decode(&data[..i], options, true).is_none())
            }
            options.source_pixels -= 1;
            assert!(decode(&data, options, true).is_none());
            options.limits.texture_dimension = 1;
            assert!(decode(&data, options, true).is_none());
            count += 1
        }
        assert_eq!(count, 27)
    }
}
