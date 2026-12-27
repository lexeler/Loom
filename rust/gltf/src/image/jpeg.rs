use super::*;

const ZIG: [usize; 64] = [
    0, 1, 8, 16, 9, 2, 3, 10, 17, 24, 32, 25, 18, 11, 4, 5, 12, 19, 26, 33, 40, 48, 41, 34, 27, 20,
    13, 6, 7, 14, 21, 28, 35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23, 30, 37, 44, 51, 58, 59,
    52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55, 62, 63,
];
fn half(bytes: &[u8]) -> Option<usize> {
    Some(u16::from_be_bytes(*bytes.first_chunk()?) as usize)
}
fn marker(data: &[u8], cursor: &mut usize) -> Option<u8> {
    while let Some(&[a, b]) = data.get(*cursor..)?.first_chunk() {
        *cursor += 1;
        if a == 255 && b != 0 && b != 255 {
            *cursor += 1;
            return Some(b);
        }
    }
    None
}
struct Code<'a> {
    quick: Vec<u16>,
    limits: [usize; 17],
    offsets: [isize; 17],
    symbols: &'a [u8],
}
impl<'a> Code<'a> {
    fn new(counts: &[u8], symbols: &'a [u8]) -> Option<Self> {
        if symbols.len() > 256 {
            return None;
        }
        let mut out = Self {
            quick: vec![0; 512],
            limits: [0; 17],
            offsets: [0; 17],
            symbols,
        };
        let mut code = 0;
        let mut index = 0;
        for (i, &c) in counts.iter().enumerate() {
            let n = i + 1;
            let count = c as usize;
            if code + count > 1 << n {
                return None;
            }
            out.offsets[n] = index as isize - code as isize;
            if n <= 9 {
                for j in 0..count {
                    let start = (code + j) << (9 - n);
                    out.quick[start..start + (1 << (9 - n))]
                        .fill((n as u16) << 8 | u16::from(symbols[index + j]))
                }
            }
            code += count;
            index += count;
            out.limits[n] = code << (16 - n);
            code <<= 1
        }
        Some(out)
    }
}
struct Reader<'a> {
    data: &'a [u8],
    pos: usize,
    buffer: u64,
    available: usize,
    padding: usize,
}
impl<'a> Reader<'a> {
    fn new(data: &'a [u8], pos: usize) -> Self {
        Self {
            data,
            pos,
            buffer: 0,
            available: 0,
            padding: 0,
        }
    }
    fn fill(&mut self) {
        while self.available <= 48 {
            let byte = match self.data.get(self.pos..) {
                Some([255, 0, ..]) => {
                    self.pos += 2;
                    255
                }
                Some([b, ..]) if *b != 255 => {
                    self.pos += 1;
                    *b
                }
                _ => {
                    self.padding += 8;
                    0
                }
            };
            self.buffer = self.buffer << 8 | u64::from(byte);
            self.available += 8;
        }
    }
    fn bits(&mut self, n: usize) -> usize {
        if self.available < n {
            self.fill()
        }
        self.available -= n;
        self.buffer as usize >> self.available & ((1 << n) - 1)
    }
    fn signed(&mut self, n: usize) -> i32 {
        if n == 0 {
            return 0;
        }
        let v = self.bits(n) as i32;
        if v < 1 << (n - 1) {
            v + 1 - (1 << n)
        } else {
            v
        }
    }
    fn symbol(&mut self, table: &Code<'_>) -> Option<usize> {
        if self.available < 16 {
            self.fill()
        }
        let v = (self.buffer >> (self.available - 16)) as u16 as usize;
        let entry = table.quick[v >> 7] as usize;
        if entry != 0 {
            self.available -= entry >> 8;
            return Some(entry & 255);
        }
        for n in 10..=16 {
            if v < table.limits[n] {
                self.available -= n;
                let index = table.offsets[n] + (v >> (16 - n)) as isize;
                return Some(*table.symbols.get(index as usize)? as usize);
            }
        }
        None
    }
    fn dc(&mut self, code: &Code<'_>, last: &mut i16) -> Option<i16> {
        let size = self.symbol(code)?;
        if size > 15 {
            return None;
        }
        *last = last.wrapping_add(self.signed(size) as i16);
        Some(*last)
    }
    fn ac(
        &mut self,
        code: &Code<'_>,
        scan: Scan,
        eob: &mut usize,
        values: &mut [i16; 64],
    ) -> Option<()> {
        let mut i = scan.first.max(1);
        let step = 1i16 << scan.low;
        let refine = |r: &mut Self, v: &mut i16| {
            if *v != 0 && r.bits(1) == 1 && *v & step == 0 {
                *v = v.wrapping_add(if *v > 0 { step } else { -step })
            }
        };
        if *eob == 0 {
            while i <= scan.last {
                let symbol = self.symbol(code)?;
                let mut run = symbol >> 4;
                let size = symbol & 15;
                if size == 0 && run < 15 {
                    if scan.first > 0 {
                        *eob = (1 << run) + self.bits(run)
                    }
                    break;
                }
                if scan.high == 0 {
                    if size == 0 {
                        i += 16;
                        continue;
                    }
                    i += run;
                    if i > scan.last {
                        return None;
                    }
                    values[ZIG[i]] = (self.signed(size) << scan.low) as i16;
                    i += 1;
                } else {
                    let new = match size {
                        0 => 0,
                        1 => {
                            if self.bits(1) != 0 {
                                step
                            } else {
                                -step
                            }
                        }
                        _ => return None,
                    };
                    while i <= scan.last {
                        let v = &mut values[ZIG[i]];
                        i += 1;
                        if *v != 0 {
                            refine(self, v)
                        } else if run == 0 {
                            *v = new;
                            break;
                        } else {
                            run -= 1
                        }
                    }
                }
            }
        }
        if *eob > 0 {
            if scan.high > 0 {
                while i <= scan.last {
                    refine(self, &mut values[ZIG[i]]);
                    i += 1
                }
            }
            *eob -= 1
        }
        Some(())
    }
}
#[derive(Copy, Clone)]
struct Scan {
    first: usize,
    last: usize,
    high: u8,
    low: u8,
}
struct Plane {
    name: u8,
    h: usize,
    v: usize,
    table_id: usize,
    table: Option<[i64; 64]>,
    w: usize,
    height: usize,
    cols: usize,
    rows: usize,
    precision: [u8; 64],
    coeff: Vec<[i16; 64]>,
    samples: Vec<u8>,
}
fn turn([a, b, c, d, e, f, g, h]: [i64; 8], shift: usize) -> [i64; 8] {
    let x = (a + e) * 8192;
    let y = (a - e) * 8192;
    let z = c * 4433 - g * 10704;
    let w = c * 10703 + g * 4433;
    let near = (h + d) * (-6436) + (f + b) * 9633;
    let far = (h + d) * 9633 + (f + b) * 6437;
    let p = near - 4927 * h - 7373 * b;
    let q = far - 4176 * f - 20995 * d;
    let r = near + 4177 * d - 20995 * f;
    let s = far + 4926 * b - 7373 * h;
    [
        x + w + s,
        y + z + r,
        y - z + q,
        x - w + p,
        x - w - p,
        y - z - q,
        y + z - r,
        x + w - s,
    ]
    .map(|v| (v + (1 << (shift - 1))) >> shift)
}
impl Plane {
    fn draw(&mut self, values: &[i16; 64], block: usize) -> Option<()> {
        let q = self.table.as_ref()?;
        let start = (block / self.cols) * 64 * self.cols + block % self.cols * 8;
        let stride = self.cols * 8;
        let clip = |v: i64| (128 + v).clamp(0, 255) as u8;
        if values[1..].iter().all(|&n| n == 0) {
            let dc = clip((i64::from(values[0]) * q[0] + 4) >> 3);
            for y in 0..8 {
                let i = start + y * stride;
                self.samples[i..i + 8].fill(dc)
            }
            return Some(());
        }
        let cols: [_; 8] = std::array::from_fn(|x| {
            turn(
                std::array::from_fn(|y| {
                    let i = y * 8 + x;
                    i64::from(values[i]) * q[i]
                }),
                11,
            )
        });
        for y in 0..8 {
            let row = turn(std::array::from_fn(|x| cols[x][y]), 18);
            let i = start + y * stride;
            self.samples[i..i + 8].copy_from_slice(&row.map(clip))
        }
        Some(())
    }
    fn sample(&self, x: usize, y: usize, across: usize, down: usize) -> i32 {
        let ix = x / across;
        let iy = y / down;
        let near = iy * self.cols * 8;
        let other = if y % 2 == 0 {
            iy.saturating_sub(1)
        } else {
            (iy + 1).min(self.height - 1)
        } * self.cols
            * 8;
        let value = |i: usize| {
            let v = i32::from(self.samples[near + i]);
            if down == 2 {
                3 * v + i32::from(self.samples[other + i])
            } else {
                v
            }
        };
        if across == 2 && down <= 2 && self.w > 2 {
            let odd = x % 2 != 0;
            let next = if odd {
                (ix + 1).min(self.w - 1)
            } else {
                ix.saturating_sub(1)
            };
            let v = 3 * value(ix) + value(next);
            if down == 1 {
                (v + 1 + i32::from(odd)) >> 2
            } else {
                (v + 8 - i32::from(odd)) >> 4
            }
        } else if across == 1 && down == 2 {
            (value(ix) + 1 + (y % 2) as i32) >> 2
        } else {
            i32::from(self.samples[near + ix])
        }
    }
}
struct Decoder<'a> {
    data: &'a [u8],
    pos: usize,
    w: usize,
    h: usize,
    mh: usize,
    mv: usize,
    progressive: bool,
    planes: Vec<Plane>,
    interval: usize,
    tables: [Option<[i64; 64]>; 4],
    codes: [[Option<Code<'a>>; 4]; 2],
    jfif: bool,
    adobe: Option<u8>,
}
impl<'a> Decoder<'a> {
    fn frame(&mut self, body: &[u8], limit: usize) -> Option<()> {
        if !self.planes.is_empty() || body.len() < 6 || body[0] != 8 {
            return None;
        }
        self.h = half(&body[1..])?;
        self.w = half(&body[3..])?;
        let count = body[5] as usize;
        if !(1..=16384).contains(&self.w)
            || !(1..=16384).contains(&self.h)
            || self.w * self.h > limit
            || !matches!(count, 1 | 3)
            || body.len() != 6 + 3 * count
        {
            return None;
        }
        for d in body[6..].chunks_exact(3) {
            let h = (d[1] >> 4) as usize;
            let v = (d[1] & 15) as usize;
            if !(1..=4).contains(&h)
                || !(1..=4).contains(&v)
                || d[2] >= 4
                || self.planes.iter().any(|p| p.name == d[0])
            {
                return None;
            }
            self.mh = self.mh.max(h);
            self.mv = self.mv.max(v);
            self.planes.push(Plane {
                name: d[0],
                h,
                v,
                table_id: d[2] as usize,
                table: None,
                w: 0,
                height: 0,
                cols: 0,
                rows: 0,
                precision: [255; 64],
                coeff: Vec::new(),
                samples: Vec::new(),
            });
        }
        let mut work = 0;
        for p in &mut self.planes {
            if self.mh % p.h != 0 || self.mv % p.v != 0 {
                return None;
            }
            p.w = (self.w * p.h).div_ceil(self.mh);
            p.height = (self.h * p.v).div_ceil(self.mv);
            p.cols = self.w.div_ceil(self.mh * 8) * p.h;
            p.rows = self.h.div_ceil(self.mv * 8) * p.v;
            work += p.w.div_ceil(8) * p.height.div_ceil(8)
        }
        if work > self.data.len().saturating_mul(8) {
            return None;
        }
        for p in &mut self.planes {
            if self.progressive {
                p.coeff.resize(p.cols * p.rows, [0; 64])
            } else {
                p.samples.resize(p.cols * p.rows * 64, 128)
            }
        }
        Some(())
    }
    fn scan(&mut self, body: &[u8]) -> Option<()> {
        let n = *body.first()? as usize;
        if n == 0 || n > self.planes.len() || body.len() != 4 + n * 2 {
            return None;
        }
        let tail = &body[1 + 2 * n..];
        let scan = if self.progressive {
            let first = tail[0] as usize;
            let last = tail[1] as usize;
            let high = tail[2] >> 4;
            let low = tail[2] & 15;
            if (first == 0 && last != 0)
                || (first != 0 && (n != 1 || last < first || last > 63))
                || low > 13
                || high != 0 && high != low + 1
            {
                return None;
            }
            Scan {
                first,
                last,
                high,
                low,
            }
        } else {
            Scan {
                first: 0,
                last: 63,
                high: 0,
                low: 0,
            }
        };
        let mut ids = Vec::with_capacity(n);
        for pair in body[1..1 + 2 * n].chunks_exact(2) {
            let i = self.planes.iter().position(|p| p.name == pair[0])?;
            let dc = (pair[1] >> 4) as usize;
            let ac = (pair[1] & 15) as usize;
            if dc >= 4 || ac >= 4 || ids.iter().any(|&(k, _, _)| k == i) {
                return None;
            }
            let p = &mut self.planes[i];
            if p.table.is_none() {
                p.table = Some(self.tables[p.table_id]?)
            }
            for v in &mut p.precision[scan.first..=scan.last] {
                if *v != if scan.high == 0 { 255 } else { scan.high } {
                    return None;
                }
                *v = scan.low
            }
            ids.push((i, dc, ac));
        }
        let p = &self.planes[ids[0].0];
        let cols = if n > 1 {
            self.w.div_ceil(self.mh * 8)
        } else {
            p.w.div_ceil(8)
        };
        let rows = if n > 1 {
            self.h.div_ceil(self.mv * 8)
        } else {
            p.height.div_ceil(8)
        };
        let mut reader = Reader::new(self.data, self.pos);
        let mut end = 0;
        let mut predictors = [0; 3];
        let mut restart = 0;
        for unit in 0..cols * rows {
            if self.interval != 0 && unit > 0 && unit % self.interval == 0 {
                if marker(self.data, &mut reader.pos)? != 0xd0 + restart {
                    return None;
                }
                restart = (restart + 1) % 8;
                reader = Reader::new(self.data, reader.pos);
                end = 0;
                predictors.fill(0)
            }
            for &(k, dc, ac) in &ids {
                let p = &mut self.planes[k];
                let (h, v) = if n > 1 { (p.h, p.v) } else { (1, 1) };
                for y in 0..v {
                    for x in 0..h {
                        let block = (unit / cols * v + y) * p.cols + unit % cols * h + x;
                        let mut scratch = [0; 64];
                        let values = if self.progressive {
                            &mut p.coeff[block]
                        } else {
                            &mut scratch
                        };
                        if scan.first == 0 {
                            if scan.high == 0 {
                                values[0] = reader
                                    .dc(self.codes[0][dc].as_ref()?, &mut predictors[k])?
                                    << scan.low
                            } else if reader.bits(1) == 1 {
                                values[0] |= 1 << scan.low
                            }
                        }
                        if scan.last != 0 {
                            reader.ac(self.codes[1][ac].as_ref()?, scan, &mut end, values)?
                        }
                        if reader.available < reader.padding {
                            return None;
                        }
                        if !self.progressive {
                            p.draw(&scratch, block)?
                        }
                    }
                }
            }
        }
        self.pos = reader.pos;
        Some(())
    }
}
pub(super) fn decode(data: &[u8], options: Options) -> Option<Image> {
    let mut d = Decoder {
        data,
        pos: 2,
        w: 0,
        h: 0,
        mh: 1,
        mv: 1,
        progressive: false,
        planes: Vec::new(),
        interval: 0,
        tables: [None; 4],
        codes: Default::default(),
        jfif: false,
        adobe: None,
    };
    while let Some(tag) = marker(data, &mut d.pos) {
        if tag == 0xd9 {
            break;
        }
        if tag == 1 || (0xd0..=0xd7).contains(&tag) {
            continue;
        }
        let n = half(&data[d.pos..])?;
        let mut body = data.get(d.pos + 2..d.pos + n)?;
        d.pos += n;
        match tag {
            0xc0..=0xc2 => {
                d.progressive = tag == 0xc2;
                d.frame(body, options.source_pixels)?
            }
            0xc4 => {
                while let Some((&key, rest)) = body.split_first() {
                    let (counts, rest) = rest.split_at_checked(16)?;
                    let len = counts.iter().map(|&v| v as usize).sum();
                    let (symbols, tail) = rest.split_at_checked(len)?;
                    *d.codes
                        .get_mut((key >> 4) as usize)?
                        .get_mut((key & 15) as usize)? = Some(Code::new(counts, symbols)?);
                    body = tail;
                }
            }
            0xdb => {
                while let Some((&key, rest)) = body.split_first() {
                    let size = 1 + (key >> 4) as usize;
                    if size > 2 {
                        return None;
                    }
                    let (bytes, tail) = rest.split_at_checked(64 * size)?;
                    let mut q = [0; 64];
                    for (entry, i) in bytes.chunks_exact(size).zip(ZIG) {
                        q[i] = if size == 1 {
                            i64::from(entry[0])
                        } else {
                            half(entry)? as i64
                        }
                    }
                    *d.tables.get_mut((key & 15) as usize)? = Some(q);
                    body = tail
                }
            }
            0xda => d.scan(body)?,
            0xdd if n == 4 => d.interval = half(body)?,
            0xe0 => d.jfif |= body.starts_with(b"JFIF\0"),
            0xee if body.len() >= 12 && body.starts_with(b"Adobe") => d.adobe = Some(body[11]),
            0xe1..=0xef | 0xfe => {}
            _ => return None,
        }
    }
    if d.planes.is_empty() || d.planes.iter().any(|p| p.precision[0] == 255) {
        return None;
    }
    if d.progressive {
        for p in &mut d.planes {
            p.samples.resize(p.cols * p.rows * 64, 0);
            for (i, values) in std::mem::take(&mut p.coeff).iter().enumerate() {
                p.draw(values, i)?
            }
        }
    }
    let rgb = !d.jfif
        && d.adobe
            .map_or_else(|| d.planes.iter().map(|p| p.name).eq(*b"RGB"), |v| v == 0);
    Some(Image::render(
        d.w,
        d.h,
        options.limits.texture_dimension,
        |y, row| {
            let rounded = |v: i32| (v + 32768) >> 16;
            for (x, p) in row.as_chunks_mut::<4>().0.iter_mut().enumerate() {
                let read = |plane: &Plane| plane.sample(x, y, d.mh / plane.h, d.mv / plane.v);
                let level = read(&d.planes[0]);
                let channels = if d.planes.len() == 1 {
                    [level; 3]
                } else {
                    let blue = read(&d.planes[1]);
                    let red = read(&d.planes[2]);
                    if rgb {
                        [level, blue, red]
                    } else {
                        let b = blue - 128;
                        let r = red - 128;
                        [
                            level + r + rounded(r * 26345),
                            level - r + rounded(r * 18734 - b * 22554),
                            level + 2 * b - rounded(b * 14942 - 1),
                        ]
                    }
                };
                let [r, g, b] = channels.map(|v| v.clamp(0, 255) as u8);
                *p = [r, g, b, 255]
            }
        },
    ))
}

#[cfg(test)]
mod tests {
    use super::*;
    const FIXTURES: &[(&[u8], usize, usize, u32)] = &[
        (
            include_bytes!("../../../../Tests/Fixtures/gltf/jpeg/gray.jpg"),
            30,
            30,
            0x5918d56d,
        ),
        (
            include_bytes!("../../../../Tests/Fixtures/gltf/jpeg/half-color.jpg"),
            27,
            11,
            0x0076513a,
        ),
        (
            include_bytes!("../../../../Tests/Fixtures/gltf/jpeg/progressive.jpg"),
            33,
            15,
            0x705ee076,
        ),
        (
            include_bytes!("../../../../Tests/Fixtures/gltf/jpeg/restarts.jpg"),
            27,
            11,
            0x8165c12d,
        ),
        (
            include_bytes!("../../../../Tests/Fixtures/gltf/jpeg/progressive-restarts.jpg"),
            32,
            16,
            0xa2073186,
        ),
        (
            include_bytes!("../../../../Tests/Fixtures/gltf/jpeg/plain-r-g-b.jpg"),
            12,
            16,
            0xbbe8fda8,
        ),
    ];

    fn marker(data: &[u8], code: u8) -> usize {
        data.windows(2).position(|b| b == [0xff, code]).unwrap()
    }

    #[test]
    fn jpeg_reference_pixels_and_bounds() {
        for &(data, width, height, expected) in FIXTURES {
            let mut options = Options::from(loom_model_payload::Limits::UNTRUSTED);
            options.source_pixels = width * height;
            options.limits.texture_dimension = width.max(height);
            let image = decode(data, options).unwrap();
            assert_eq!((image.width, image.height), (width, height));
            assert_eq!(loom_wire_bytes::crc32(&image.pixels), expected);
            for limit in [1, 3, 7, 32, 64] {
                options.limits.texture_dimension = limit;
                let fitted = Image::render(width, height, limit, |y, row| {
                    row.copy_from_slice(&image.pixels[y * width * 4..(y + 1) * width * 4]);
                });
                let texture = super::super::decode(data, options, true).unwrap();
                assert_eq!(
                    (texture.width, texture.height),
                    (fitted.width, fitted.height)
                );
                assert_eq!(texture.pixels, fitted.pixels);
            }
            for n in 0..marker(data, 0xda) + 12 {
                assert!(decode(&data[..n], options).is_none());
            }
            let without_end = decode(&data[..data.len() - 2], options).unwrap();
            assert_eq!(image.pixels, without_end.pixels);
            options.source_pixels -= 1;
            assert!(decode(data, options).is_none());
            options.limits.texture_dimension = 1;
            assert!(decode(data, options).is_none());
        }
    }

    #[test]
    fn repeated_scans_and_unsupported_frames_are_refused() {
        let options = Options::from(loom_model_payload::Limits::UNTRUSTED);
        let gray = FIXTURES[0].0;
        let mut repeated = gray[..gray.len() - 2].to_vec();
        repeated.extend_from_slice(&gray[marker(gray, 0xda)..]);
        assert!(decode(&repeated, options).is_none());
        let mut large = gray.to_vec();
        let frame = marker(gray, 0xc0);
        large[frame + 5..frame + 9].copy_from_slice(&[0x20, 0, 0x20, 0]);
        assert!(decode(&large, options).is_none());
        let rgb = FIXTURES[1].0;
        let frame = marker(rgb, 0xc0);
        for (offset, byte) in [
            (1, 0xc3),
            (1, 0xc9),
            (4, 12),
            (9, 4),
            (11, 0),
            (11, 0x51),
            (11, 0x32),
        ] {
            let mut data = rgb.to_vec();
            data[frame + offset] = byte;
            assert!(
                decode(&data, options).is_none(),
                "offset {offset}, value {byte}"
            );
        }
    }

    fn wide(v: [i64; 8], shift: usize) -> [i64; 8] {
        let shared = (v[2] + v[6]) * 4433;
        let mix = (v[7] + v[3] + v[5] + v[1]) * 9633;
        let (even2, even3) = (shared - v[6] * 15137, shared + v[2] * 6270);
        let (even0, even1) = ((v[0] + v[4]) << 13, (v[0] - v[4]) << 13);
        let (z1, z2) = ((v[7] + v[1]) * -7373, (v[5] + v[3]) * -20995);
        let z3 = (v[7] + v[3]) * -16069 + mix;
        let z4 = (v[5] + v[1]) * -3196 + mix;
        let even = [even0 + even3, even1 + even2, even1 - even2, even0 - even3];
        let odd = [
            v[1] * 12299 + z1 + z4,
            v[3] * 25172 + z2 + z3,
            v[5] * 16819 + z2 + z4,
            v[7] * 2446 + z1 + z3,
        ];
        std::array::from_fn(|i| {
            let sum = if i < 4 {
                even[i] + odd[i]
            } else {
                even[7 - i] - odd[7 - i]
            };
            (sum + (1 << (shift - 1))) >> shift
        })
    }

    #[test]
    fn blocks_of_every_loudness_match_the_wide_transform() {
        let mut state = 88_172_645_463_325_252u64;
        let mut random = |loudest: i64| {
            state ^= state << 13;
            state ^= state >> 7;
            state ^= state << 17;
            (state % (2 * loudest as u64 + 1)) as i64 - loudest
        };
        for loudest in [
            0,
            1,
            40,
            64,
            300,
            900,
            16_000,
            32_767,
            40_000,
            2_000_000,
            32_767 * 65_535,
        ] {
            for filled in [1, 2, 6, 64] {
                let step = (loudest as u64).div_ceil(32_767).max(1) as i64;
                let mut values = [0i16; 64];
                for index in 0..filled {
                    let place = if filled == 2 && index == 1 { 63 } else { index };
                    let value = if index == 0 {
                        -loudest
                    } else {
                        random(loudest)
                    };
                    values[place] = (value / step) as i16;
                }
                let mut plane = Plane {
                    name: 0,
                    h: 1,
                    v: 1,
                    table_id: 0,
                    table: Some([step; 64]),
                    w: 24,
                    height: 24,
                    cols: 3,
                    rows: 3,
                    precision: [255; 64],
                    coeff: Vec::new(),
                    samples: vec![7; 24 * 24],
                };
                plane.draw(&values, 4).unwrap();
                let full = values.map(|v| i64::from(v) * step);
                let columns: [_; 8] =
                    std::array::from_fn(|x| wide(std::array::from_fn(|y| full[y * 8 + x]), 11));
                let rows: [_; 8] =
                    std::array::from_fn(|y| wide(std::array::from_fn(|x| columns[x][y]), 18));
                for y in 0..24 {
                    for x in 0..24 {
                        let expected = if y / 8 == 1 && x / 8 == 1 {
                            (rows[y - 8][x - 8] + 128).clamp(0, 255)
                        } else {
                            7
                        };
                        assert_eq!(
                            i64::from(plane.samples[y * 24 + x]),
                            expected,
                            "{loudest} {filled} at {x}, {y}"
                        );
                    }
                }
            }
        }
    }
}
