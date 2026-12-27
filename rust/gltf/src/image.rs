use super::Options;

#[derive(PartialEq)]
pub(super) struct Image {
    pub width: usize,
    pub height: usize,
    pub pixels: Vec<u8>,
}
fn shares(source: usize, target: usize) -> (Vec<usize>, Vec<(usize, f32)>) {
    let step = source as f64 / target as f64;
    let mut offsets = Vec::with_capacity(target + 1);
    let mut weights = Vec::with_capacity(source + target);
    for index in 0..target {
        offsets.push(weights.len());
        let start = index as f64 * step;
        let end = ((index + 1) as f64 * step).min(source as f64);
        let first = start as usize;
        let last = (end.ceil() as usize).min(source).max(first + 1);
        for i in first..last {
            let span = end.min((i + 1) as f64) - start.max(i as f64);
            weights.push((i, (span / step) as f32))
        }
    }
    offsets.push(weights.len());
    (offsets, weights)
}
impl Image {
    fn render(w: usize, h: usize, max: usize, mut draw: impl FnMut(usize, &mut [u8])) -> Self {
        if w.max(h) <= max {
            let mut pixels = vec![0; w * h * 4];
            for (y, row) in pixels.chunks_exact_mut(w * 4).enumerate() {
                draw(y, row)
            }
            return Image {
                width: w,
                height: h,
                pixels,
            };
        }
        let scale = max as f64 / w.max(h) as f64;
        let [width, height] = [w, h].map(|n| ((n as f64 * scale).round() as usize).max(1));
        let (cx, cols) = shares(w, width);
        let (cy, rows) = shares(h, height);
        let mut raw = vec![0; w * 4];
        let mut prev = None;
        let mut pixels = Vec::with_capacity(width * height * 4);
        let mut line = vec![[0f32; 4]; width];
        for y in 0..height {
            line.fill([0.; 4]);
            for &(row, weight) in &rows[cy[y]..cy[y + 1]] {
                if prev != Some(row) {
                    draw(row, &mut raw);
                    prev = Some(row)
                }
                let source = raw.as_chunks::<4>().0;
                for (x, pixel) in line.iter_mut().enumerate() {
                    let mut sum = [0f32; 4];
                    for &(col, portion) in &cols[cx[x]..cx[x + 1]] {
                        for (v, byte) in sum.iter_mut().zip(source[col]) {
                            *v += byte as f32 * portion
                        }
                    }
                    for (v, n) in pixel.iter_mut().zip(sum) {
                        *v += n * weight
                    }
                }
            }
            for rgba in &line {
                pixels.extend(rgba.map(|v| v.round() as u8))
            }
        }
        Image {
            width,
            height,
            pixels,
        }
    }
}
pub(super) fn decode(data: &[u8], options: Options, alpha: bool) -> Option<Image> {
    if options.limits.texture_dimension == 0 {
        return None;
    }
    if data.starts_with(&[255, 216, 255]) {
        return jpeg::decode(data, options);
    }
    if data.starts_with(b"RIFF") {
        return webp::decode(data, options, alpha);
    }
    if data.starts_with(ktx::MAGIC) {
        return ktx::decode(data, options, alpha);
    }
    if data.starts_with(b"DDS ") {
        return dds::decode(data, options, alpha);
    }
    png(data, options, alpha)
}
fn number(data: &[u8]) -> Option<usize> {
    Some(u32::from_be_bytes(*data.first_chunk()?) as usize)
}
fn paeth(left: u8, up: u8, corner: u8) -> u8 {
    let (l, u, c) = (i32::from(left), i32::from(up), i32::from(corner));
    let a = (u - c).abs();
    let b = (l - c).abs();
    let d = (l + u - 2 * c).abs();
    if a <= b && a <= d {
        left
    } else if b <= d {
        up
    } else {
        corner
    }
}
fn unfilter(raw: &mut [u8], stride: usize, step: usize) -> Option<()> {
    let mut previous: &[u8] = &[];
    for row in raw.chunks_exact_mut(stride) {
        let (&mut mode, row) = row.split_first_mut()?;
        if mode > 4 {
            return None;
        }
        if mode != 0 {
            for i in 0..row.len() {
                let l = if i < step { 0 } else { row[i - step] };
                let u = previous.get(i).copied().unwrap_or(0);
                let delta = match mode {
                    1 => l,
                    2 => u,
                    3 => ((l as u16 + u as u16) / 2) as u8,
                    _ => paeth(
                        l,
                        u,
                        if i < step {
                            0
                        } else {
                            previous.get(i - step).copied().unwrap_or(0)
                        },
                    ),
                };
                row[i] = row[i].wrapping_add(delta);
            }
        }
        previous = row;
    }
    Some(())
}
fn png(data: &[u8], options: Options, alpha: bool) -> Option<Image> {
    let mut chunks = data.strip_prefix(b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR")?;
    let width = number(chunks)?;
    let height = number(chunks.get(4..)?)?;
    if !(1..=16384).contains(&width)
        || !(1..=16384).contains(&height)
        || width * height > options.source_pixels
    {
        return None;
    }
    let &[depth, kind, 0, 0, interlace @ 0..=1] = chunks.get(8..13)? else {
        return None;
    };
    let channels = match (kind, depth) {
        (0, 1 | 2 | 4 | 8 | 16) | (3, 1 | 2 | 4 | 8) => 1,
        (2, 8 | 16) => 3,
        (4, 8 | 16) => 2,
        (6, 8 | 16) => 4,
        _ => return None,
    };
    let depth = depth as usize;
    let bits = depth * channels;
    let mut palette = &[][..];
    let mut clear = &[][..];
    let mut packed = Vec::new();
    let mut first = true;
    chunks = &data[8..];
    loop {
        let len = number(chunks)?;
        let (chunk, next) = chunks.get(4..)?.split_at_checked(len.checked_add(4)?)?;
        let crc = number(next)?;
        chunks = next.get(4..)?;
        let (tag, body) = chunk.split_first_chunk::<4>()?;
        let optional = tag[0] & 32 != 0;
        if loom_wire_bytes::crc32(chunk) as usize != crc {
            if optional {
                continue;
            }
            return None;
        }
        match tag {
            b"IHDR" if first => {}
            b"PLTE" => {
                if len == 0 || len > 768 || len % 3 != 0 || !palette.is_empty() {
                    return None;
                }
                palette = body
            }
            b"tRNS" => clear = body,
            b"IDAT" => packed.extend_from_slice(body),
            b"IEND" => break,
            _ if optional => {}
            _ => return None,
        }
        first = false
    }
    if kind == 3 && palette.is_empty() {
        return None;
    }
    let pattern: &[(usize, usize, usize, usize)] = if interlace == 1 {
        &[
            (0, 0, 8, 8),
            (4, 0, 8, 8),
            (0, 4, 4, 8),
            (2, 0, 4, 4),
            (0, 2, 2, 4),
            (1, 0, 2, 2),
            (0, 1, 1, 2),
        ]
    } else {
        &[(0, 0, 1, 1)]
    };
    let mut size = 0usize;
    let mut passes = Vec::with_capacity(pattern.len());
    for &(x, y, dx, dy) in pattern {
        if width <= x || height <= y {
            continue;
        }
        let columns = (width - x).div_ceil(dx);
        let rows = (height - y).div_ceil(dy);
        let stride = (columns * bits).div_ceil(8) + 1;
        let end = size.checked_add(rows.checked_mul(stride)?)?;
        passes.push((x, y, dx, dy, columns, stride, size, end));
        size = end;
    }
    let mut raw = loom_wire_bytes::inflate_zlib(&packed, size)?;
    drop(packed);
    for &(_, _, _, _, _, stride, start, end) in &passes {
        unfilter(&mut raw[start..end], stride, (bits / 8).max(1))?
    }
    let max = (1u32 << depth) - 1;
    let scale = |n: u16| ((u32::from(n) * 255 + max / 2) / max) as u8;
    let rgba = |r: u8, g: u8, b: u8, a: u8| {
        if !alpha || a == 255 {
            return [r, g, b, 255];
        }
        let pre = |v: u8| ((u16::from(v) * u16::from(a) + 127) / 255) as u8;
        [pre(r), pre(g), pre(b), a]
    };
    let indexed = |i: usize| {
        if let Some(&[r, g, b]) = palette.get(i * 3..i * 3 + 3) {
            rgba(r, g, b, clear.get(i).copied().unwrap_or(255))
        } else {
            [0, 0, 0, 255]
        }
    };
    let mut table = [[0u8; 4]; 256];
    if kind == 3 {
        for (i, entry) in table.iter_mut().enumerate() {
            *entry = indexed(i)
        }
    }
    Some(Image::render(
        width,
        height,
        options.limits.texture_dimension,
        |row, out| {
            for &(x, y, dx, dy, cols, stride, start, _) in &passes {
                if row < y || (row - y) % dy != 0 {
                    continue;
                }
                let from = start + ((row - y) / dy) * stride + 1;
                let data = &raw[from..from + stride - 1];
                let pixels = out.as_chunks_mut::<4>().0;
                if depth == 8 && dx == 1 && (kind == 6 || kind == 2 && clear.is_empty()) {
                    if kind == 2 {
                        for (pixel, &[r, g, b]) in pixels.iter_mut().zip(data.as_chunks::<3>().0) {
                            *pixel = [r, g, b, 255];
                        }
                    } else if alpha {
                        for (pixel, &[r, g, b, a]) in pixels.iter_mut().zip(data.as_chunks::<4>().0)
                        {
                            *pixel = rgba(r, g, b, a);
                        }
                    } else {
                        for (pixel, &[r, g, b, _]) in pixels.iter_mut().zip(data.as_chunks::<4>().0)
                        {
                            *pixel = [r, g, b, 255];
                        }
                    }
                    continue;
                }
                let sample = |n: usize| -> u16 {
                    match depth {
                        8 => data[n] as u16,
                        16 => u16::from_be_bytes([data[n * 2], data[n * 2 + 1]]),
                        _ => {
                            ((data[n * depth / 8] >> (8 - depth - n * depth % 8)) & (max as u8))
                                as u16
                        }
                    }
                };
                for i in 0..cols {
                    let first = i * channels;
                    let a = sample(first);
                    pixels[x + i * dx] = match kind {
                        3 => table[a as usize],
                        0 | 4 => {
                            let gray = scale(a);
                            let opacity = if kind == 4 {
                                scale(sample(first + 1))
                            } else if clear == a.to_be_bytes() {
                                0
                            } else {
                                255
                            };
                            rgba(gray, gray, gray, opacity)
                        }
                        _ => {
                            let b = sample(first + 1);
                            let c = sample(first + 2);
                            let opacity = if kind == 6 {
                                scale(sample(first + 3))
                            } else if clear == [a, b, c].map(u16::to_be_bytes).as_flattened() {
                                0
                            } else {
                                255
                            };
                            rgba(scale(a), scale(b), scale(c), opacity)
                        }
                    };
                }
            }
        },
    ))
}

mod dds;
mod etc;
mod huffman;
mod jpeg;
mod ktx;
mod lossless;
mod vp8;
mod webp;
type Block = [[u8; 4]; 16];
fn word(src: &[u8], i: usize) -> Option<usize> {
    Some(u32::from_le_bytes(*src.get(i..)?.first_chunk()?) as usize)
}
fn blocks(
    w: usize,
    h: usize,
    max: usize,
    alpha: bool,
    swap: bool,
    mut next: impl FnMut() -> Option<Block>,
) -> Option<Image> {
    let mut strip = vec![[[0; 4]; 16]; w.div_ceil(4)];
    let mut drawn = None;
    let mut intact = true;
    let image = Image::render(w, h, max, |y, row| {
        if !intact {
            return;
        }
        if drawn != Some(y / 4) {
            for block in &mut strip {
                let Some(b) = next() else {
                    intact = false;
                    return;
                };
                *block = b;
            }
            drawn = Some(y / 4);
        }
        for (block, pixels) in strip.iter().zip(row.as_chunks_mut::<4>().0.chunks_mut(4)) {
            for (dst, &[r, g, b, a]) in pixels.iter_mut().zip(&block[(y % 4) * 4..]) {
                *dst = if swap {
                    [r, a, 0, 255]
                } else if alpha {
                    let mix = |n: u8| ((u16::from(n) * u16::from(a) + 127) / 255) as u8;
                    [mix(r), mix(g), mix(b), a]
                } else {
                    [r, g, b, 255]
                }
            }
        }
    });
    intact.then_some(image)
}

#[cfg(test)]
mod dds_tests;
#[cfg(test)]
mod ktx_tests;
#[cfg(test)]
mod png_tests;
#[cfg(test)]
mod webp_tests;
