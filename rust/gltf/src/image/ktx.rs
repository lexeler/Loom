use super::*;
const MODES: [[usize; 8]; 19] = [
    [4, 15, 3, 1, 1, 4, 6, 3],
    [6, 15, 3, 1, 1, 2, 8, 1],
    [5, 15, 3, 2, 1, 3, 4, 1],
    [5, 15, 3, 3, 1, 2, 2, 3],
    [5, 15, 3, 2, 1, 2, 3, 5],
    [5, 15, 3, 1, 1, 3, 8, 1],
    [5, 15, 3, 1, 2, 2, 5, 5],
    [5, 15, 3, 2, 1, 2, 3, 5],
    [5, 0, 4, 1, 1, 1, 8, 1],
    [5, 23, 4, 2, 1, 2, 4, 1],
    [3, 17, 4, 1, 1, 4, 4, 3],
    [2, 17, 4, 1, 2, 2, 4, 3],
    [3, 17, 4, 1, 1, 3, 6, 3],
    [5, 23, 4, 1, 2, 1, 8, 1],
    [5, 23, 4, 1, 1, 2, 8, 1],
    [7, 23, 2, 1, 1, 4, 8, 1],
    [6, 23, 2, 2, 1, 2, 8, 1],
    [6, 23, 2, 1, 2, 2, 8, 1],
    [4, 15, 3, 1, 1, 5, 5, 1],
];
const CODES: [usize; 19] = [
    1, 53, 29, 3, 19, 11, 27, 7, 23, 15, 2, 0, 6, 31, 13, 5, 21, 37, 9,
];
const PATTERNS: [u32; 61] = [
    0x0, 0x50505050, 0x40404040, 0x1010101, 0x54505040, 0x5151555, 0x55545450, 0x10515, 0x1051555,
    0x50400000, 0x105, 0x55544000, 0x1155555, 0x115, 0x5555, 0x55555500, 0x555555, 0x55551501,
    0x40545555, 0x405054, 0x4050, 0x15050100, 0x50545555, 0x15050501, 0x404050, 0x50545455,
    0x14141414, 0x55000055, 0x11111111, 0x550055, 0x5145041, 0x5500, 0x10101010, 0x10505,
    0x50504000, 0x55005555, 0x4040404, 0x55555040, 0x50505054, 0x5500005, 0x5454, 0x15150000,
    0x5000005, 0x5054, 0x55554000, 0x14555555, 0x1050505, 0x1015555, 0x1051450, 0x5455, 0xa5a50000,
    0xaa005555, 0xaa000055, 0xaa55, 0x25252525, 0x94949494, 0x58585858, 0x56560202, 0x92929292,
    0x55aa0055, 0xa05050a0,
];
const WEIGHTS: [u8; 64] = [
    0, 64, 0, 64, 0, 21, 43, 64, 0, 9, 18, 27, 37, 46, 55, 64, 0, 4, 8, 12, 17, 21, 25, 29, 35, 39,
    43, 47, 52, 56, 60, 64, 0, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30, 34, 36, 38,
    40, 42, 44, 46, 48, 50, 52, 54, 56, 58, 60, 62, 64,
];
fn level(bits: usize, base: usize, value: usize, digit: usize) -> u16 {
    if base == 1 {
        return match bits {
            4 => value * 17,
            5 => (value << 3) | (value >> 2),
            _ => value,
        } as u16;
    }
    let h = value >> 1;
    let mask = if value & 1 == 1 { 511 } else { 0 };
    let (factor, spread) = match bits {
        2 => (93, h << 8 | h << 4 | h << 2 | h << 1),
        3 => (26, h << 7 | h << 1 | h >> 1),
        4 => (22, h << 6 | h),
        5 => (6, h << 5 | h >> 3),
        _ => (5, h << 4 | h >> 4),
    };
    ((mask & 128) | (((digit * factor + spread) ^ mask) >> 2)) as u16
}
fn uastc(data: &[u8; 16]) -> Option<Block> {
    let mut bits = u128::from_le_bytes(*data);
    let mode = CODES
        .iter()
        .enumerate()
        .position(|(k, &v)| data[0] as usize & ((1 << MODES[k][0]) - 1) == v)?;
    if mode == 8 {
        return Some([((bits >> 5) as u32).to_le_bytes(); 16]);
    }
    let [header, hint, channels, sets, planes, width, size, base] = MODES[mode];
    bits >>= header + hint;
    let mut take = |n: usize| {
        let v = bits & ((1 << n) - 1);
        bits >>= n;
        v as usize
    };
    let (from, to, place) = match sets {
        1 => (0, 1, 0),
        3 => (50, 61, take(4)),
        _ if mode == 7 => (31, 50, take(5)),
        _ => (1, 31, take(5)),
    };
    let pattern = *PATTERNS[from..to].get(place)?;
    let second = if planes == 1 {
        4
    } else if channels == 2 {
        3
    } else {
        take(2)
    };
    let mut digits = [0; 18];
    let count = sets * channels * 2;
    if base != 1 {
        let (group, field, partial) = if base == 3 {
            (5, 8, [0, 2, 4, 5, 7])
        } else {
            (3, 7, [0, 3, 5, 0, 0])
        };
        for chunk in digits[..count].chunks_mut(group) {
            let mut packed = take(if chunk.len() == group {
                field
            } else {
                partial[chunk.len()]
            });
            for d in chunk {
                *d = packed % base;
                packed /= base
            }
        }
    }
    let mut ends = [[[255u16; 2]; 4]; 3];
    let mut i = 0;
    for set in &mut ends[..sets] {
        for ch in &mut set[..channels] {
            for x in ch {
                *x = level(size, base, take(size), digits[i]);
                i += 1
            }
        }
        if channels == 2 {
            *set = [set[0], set[0], set[0], set[1]]
        }
    }
    let offset = if width == 1 { 0 } else { 1 << width };
    let mut seen = 0;
    Some(std::array::from_fn(|i| {
        let set = (pattern >> (i * 2) & 3) as usize;
        let n = width - usize::from(seen & (1 << set) == 0);
        seen |= 1 << set;
        let w = WEIGHTS[offset + take(n)];
        let other = if planes == 2 {
            WEIGHTS[offset + take(n)]
        } else {
            w
        };
        std::array::from_fn(|channel| {
            let f = u16::from(if channel == second { other } else { w });
            let [x, y] = ends[set][channel];
            let sum = x * (64 - f) + y * f;
            ((sum + ((sum + 32) >> 8)) >> 6) as u8
        })
    }))
}
pub(super) const MAGIC: &[u8] = b"\xabKTX 20\xbb\r\n\x1a\n";
fn range(src: &[u8], at: usize) -> Option<&[u8]> {
    if word(src, at + 4)? != 0 || word(src, at + 12)? != 0 {
        return None;
    }
    src.get(word(src, at)?..)?.get(..word(src, at + 8)?)
}
pub(super) fn decode(src: &[u8], options: Options, alpha: bool) -> Option<Image> {
    let get = |n| word(src, n);
    let mut w = get(20)?;
    let mut h = get(24)?;
    let count = get(40)?.max(1);
    if get(12)? != 0
        || !(1..=16384).contains(&w)
        || !(1..=16384).contains(&h)
        || get(28)? != 0
        || get(32)? > 1
        || get(36)? != 1
        || count > w.max(h).ilog2() as usize + 1
        || src.len() < 80 + count * 24
    {
        return None;
    }
    let desc = src.get(get(48)?..)?.get(..get(52)?)?.get(4..)?;
    let size = u16::from_le_bytes(*desc.get(6..)?.first_chunk()?) as usize;
    if word(desc, 0)? != 0 || size < 40 || size > desc.len() {
        return None;
    }
    let channels = (size - 24) / 16;
    let mut chosen = 0;
    let max = options.limits.texture_dimension;
    while chosen + 1 < count && w.max(h) / 2 >= max {
        chosen += 1;
        w = (w / 2).max(1);
        h = (h / 2).max(1)
    }
    if w * h > options.source_pixels {
        return None;
    }
    let entry = 80 + chosen * 24;
    let packed = range(src, entry)?;
    if get(entry + 20)? != 0 {
        return None;
    }
    match (desc[8], get(44)?) {
        (163, 1) if channels <= 2 => {
            let mut slices = etc::Decoder::new(
                range(src, 64)?,
                packed,
                chosen,
                count,
                channels == 2,
                w.div_ceil(4),
            )?;
            let swap = channels == 2 && desc[27] & 15 == 3 && desc[43] & 15 == 4;
            blocks(w, h, max, alpha, swap, || slices.next())
        }
        (166, scheme @ (0 | 2)) => {
            let length = w.div_ceil(4) * h.div_ceil(4) * 16;
            if get(entry + 16)? != length {
                return None;
            }
            let raw;
            let data = if scheme == 0 {
                packed
            } else {
                raw = loom_wire_bytes::decode_zstandard(packed, length)?;
                &raw
            };
            if data.len() != length {
                return None;
            }
            let mut rows = data.as_chunks::<16>().0.iter();
            blocks(
                w,
                h,
                max,
                alpha,
                channels == 1 && desc[27] & 15 == 5,
                || uastc(rows.next()?),
            )
        }
        _ => None,
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn mip_levels_match_khronos() {
        let fixtures = include_str!("../../tests/fixtures/ktx2.txt");
        let mut count = 0;
        for line in fixtures.lines().filter(|s| s.contains("Sample(name: \"")) {
            let encoded = line
                .split_once("ktx: \"")
                .unwrap()
                .1
                .split('"')
                .next()
                .unwrap();
            let bytes = loom_wire_bytes::decode_base64(encoded.as_bytes()).unwrap();
            let checksums = line
                .split_once("checksums: [")
                .unwrap()
                .1
                .split(']')
                .next()
                .unwrap();
            let side = word(&bytes, 20).unwrap().max(word(&bytes, 24).unwrap());
            for (level, hex) in checksums.split(", ").enumerate() {
                let expected = u32::from_str_radix(hex.trim_start_matches("0x"), 16).unwrap();
                let mut options = Options::from(loom_model_payload::Limits::UNTRUSTED);
                options.limits.texture_dimension = (side >> level).max(1);
                let mut img = decode(&bytes, options, true).unwrap();
                assert_eq!(img.width, (word(&bytes, 20).unwrap() >> level).max(1));
                assert_eq!(img.height, (word(&bytes, 24).unwrap() >> level).max(1));
                if line.contains("name: \"gray\"") {
                    for p in img.pixels.chunks_exact_mut(4) {
                        assert_eq!(&p[1..], &[p[0], p[0], 255]);
                        p[1] = 0;
                        p[2] = 0;
                    }
                }
                assert_eq!(loom_wire_bytes::crc32(&img.pixels), expected);
                count += 1
            }
        }
        assert!(count >= 5)
    }
}
