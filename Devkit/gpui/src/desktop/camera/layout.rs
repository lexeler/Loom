#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Packing {
    I420,
    Nv12,
    Yuyv,
}

#[derive(Clone, Copy, Debug)]
pub struct Layout {
    pub width: usize,
    pub height: usize,
    pub packing: Packing,
}

#[derive(Clone, Copy, Default)]
pub struct Plane<'a> {
    pub bytes: &'a [u8],
    pub pitch: usize,
}

impl<'a> Plane<'a> {
    fn after(self, rows: usize, pitch: usize) -> Option<Self> {
        Some(Self {
            bytes: self.bytes.get(self.pitch.checked_mul(rows)?..)?,
            pitch,
        })
    }

    fn checked(self, width: usize, height: usize) -> Option<Self> {
        ((width..=16384).contains(&self.pitch) && self.bytes.len() >= self.pitch * (height - 1) + width).then_some(self)
    }

    fn copy(self, output: &mut [u8], width: usize) {
        for (source, target) in self.bytes.chunks(self.pitch).zip(output.chunks_exact_mut(width)) {
            target.copy_from_slice(&source[..width]);
        }
    }
}

fn pairs(source: &[u8]) -> impl Iterator<Item = u16> {
    source.as_chunks().0.iter().map(|pair| u16::from_le_bytes(*pair))
}

fn evens(source: &[u8], output: &mut [u8]) {
    output.iter_mut().zip(pairs(source)).for_each(|(value, pair)| *value = pair as u8);
}

fn odds(source: &[u8], output: &mut [u8]) {
    output.iter_mut().zip(pairs(source)).for_each(|(value, pair)| *value = (pair >> 8) as u8);
}

enum Chroma<'a> {
    Packed,
    Interleaved(Plane<'a>),
    Separate(Plane<'a>, Plane<'a>),
}

impl Layout {
    fn valid(self) -> bool {
        [self.width, self.height]
            .into_iter()
            .all(|n| (2..=4096).contains(&n) && n.is_multiple_of(2))
    }

    pub fn required(self, pitch: usize) -> Option<usize> {
        let Self { width, height, packing } = self;
        if !self.valid() {
            return None;
        }
        let bytes = if packing == Packing::Yuyv { width * 2 } else { width };
        if pitch < bytes || pitch > 16384 {
            return None;
        }
        match packing {
            Packing::Yuyv => Some(pitch * (height - 1) + bytes),
            Packing::Nv12 => Some(pitch * (height + height / 2 - 1) + width),
            Packing::I420 if pitch.is_multiple_of(2) => Some(pitch * height + pitch / 2 * (height - 1) + width / 2),
            Packing::I420 => None,
        }
    }

    pub fn pack(self, planes: &[Plane<'_>], mut bytes: Vec<u8>) -> Option<Vec<u8>> {
        let Self { width, height, packing } = self;
        let (&first, rest) = planes.split_first()?;
        let pitch = first.pitch;
        if rest.is_empty() {
            if first.bytes.len() < self.required(pitch)? {
                return None;
            }
        } else {
            if !self.valid() {
                return None;
            }
            first.checked(width, height)?;
        }
        let half = height / 2;
        let chroma = match (packing, rest) {
            (Packing::Yuyv, []) => Chroma::Packed,
            (Packing::Nv12, []) => Chroma::Interleaved(first.after(height, pitch)?),
            (Packing::I420, []) => {
                let u = first.after(height, pitch / 2)?;
                Chroma::Separate(u, u.after(half, pitch / 2)?)
            }
            (Packing::Nv12, &[uv]) => Chroma::Interleaved(uv.checked(width, half)?),
            (Packing::I420, &[u, v]) => Chroma::Separate(u.checked(width / 2, half)?, v.checked(width / 2, half)?),
            _ => return None,
        };
        let plane = width * height;
        bytes.resize(plane / 2 * 3, 0);
        let (y, colors) = bytes.split_at_mut(plane);
        let (u, v) = colors.split_at_mut(plane / 4);
        let colors = u.chunks_exact_mut(width / 2).zip(v.chunks_exact_mut(width / 2));
        match chroma {
            Chroma::Packed => {
                let mut mixed = vec![0; width];
                let rows = first.bytes.chunks(2 * pitch).zip(y.chunks_exact_mut(2 * width));
                for ((rows, y), (u, v)) in rows.zip(colors) {
                    let (above, below) = rows.split_at(pitch);
                    let (above, below) = (&above[..2 * width], &below[..2 * width]);
                    let (top, bottom) = y.split_at_mut(width);
                    evens(above, top);
                    evens(below, bottom);
                    for ((mixed, above), below) in mixed.iter_mut().zip(pairs(above)).zip(pairs(below)) {
                        *mixed = (((above >> 8) + (below >> 8)) / 2) as u8;
                    }
                    evens(&mixed, u);
                    odds(&mixed, v);
                }
            }
            Chroma::Separate(a, b) => {
                first.copy(y, width);
                a.copy(u, width / 2);
                b.copy(v, width / 2);
            }
            Chroma::Interleaved(uv) => {
                first.copy(y, width);
                for (row, (u, v)) in uv.bytes.chunks(uv.pitch).zip(colors) {
                    evens(&row[..width], u);
                    odds(&row[..width], v);
                }
            }
        }
        Some(bytes)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn last_row_needs_pixels_but_no_padding() {
        for (packing, pitch, source) in [
            (
                Packing::I420,
                6,
                vec![1, 2, 3, 4, 0, 0, 5, 6, 7, 8, 0, 0, 9, 10, 0, 11, 12],
            ),
            (
                Packing::Nv12,
                6,
                vec![1, 2, 3, 4, 0, 0, 5, 6, 7, 8, 0, 0, 9, 11, 10, 12],
            ),
            (
                Packing::Yuyv,
                10,
                vec![1, 8, 2, 10, 3, 9, 4, 11, 0, 0, 5, 10, 6, 12, 7, 11, 8, 13],
            ),
        ] {
            let layout = Layout {
                width: 4,
                height: 2,
                packing,
            };
            assert_eq!(layout.required(pitch), Some(source.len()));
            for n in 0..source.len() {
                assert!(
                    layout
                        .pack(
                            &[Plane {
                                bytes: &source[..n],
                                pitch
                            }],
                            Vec::new()
                        )
                        .is_none()
                );
            }
            assert_eq!(
                layout.pack(&[Plane { bytes: &source, pitch }], vec![7; 99]),
                Some((1..=12).collect())
            );
        }
    }

    #[test]
    fn separate_planes_use_independent_pitches() {
        let planar = Layout {
            width: 4,
            height: 4,
            packing: Packing::I420,
        };
        let nv12 = Layout {
            packing: Packing::Nv12,
            ..planar
        };
        let y = Plane {
            bytes: &[1, 2, 3, 4, 0, 5, 6, 7, 8, 0, 9, 10, 11, 12, 0, 13, 14, 15, 16],
            pitch: 5,
        };
        let u = Plane {
            bytes: &[17, 18, 0, 19, 20],
            pitch: 3,
        };
        let v = Plane {
            bytes: &[21, 22, 0, 0, 23, 24],
            pitch: 4,
        };
        let uv = Plane {
            bytes: &[17, 21, 18, 22, 0, 19, 23, 20, 24],
            pitch: 5,
        };
        assert_eq!(planar.pack(&[y, u, v], vec![7; 5]), Some((1..=24).collect()));
        assert_eq!(nv12.pack(&[y, uv], vec![7; 99]), Some((1..=24).collect()));
        assert!(planar.pack(&[y, u], Vec::new()).is_none());
        assert!(nv12.pack(&[y, u, v], Vec::new()).is_none());
        assert!(
            nv12.pack(
                &[
                    y,
                    Plane {
                        pitch: usize::MAX,
                        ..uv
                    }
                ],
                Vec::new()
            )
            .is_none()
        );
        for mut input in [vec![y, u, v], vec![y, uv]] {
            let layout = if input.len() == 3 { planar } else { nv12 };
            for index in 0..input.len() {
                let bytes = input[index].bytes;
                for size in 0..bytes.len() {
                    input[index].bytes = &bytes[..size];
                    assert!(layout.pack(&input, Vec::new()).is_none());
                }
                input[index].bytes = bytes;
            }
        }
    }

    fn expected(layout: Layout, bytes: &[u8], pitch: usize) -> Vec<u8> {
        let Layout { width, height, packing } = layout;
        let (colors, half) = (bytes.get(pitch * height..).unwrap_or(&[]), height / 2);
        let mut parts = [Vec::new(), Vec::new(), Vec::new()];
        for y in 0..height {
            for x in 0..width {
                let step = if packing == Packing::Yuyv { 2 } else { 1 };
                parts[0].push(bytes[y * pitch + x * step]);
                if x % 2 > 0 || y % 2 > 0 {
                    continue;
                }
                for at in 0..2 {
                    let value = match packing {
                        Packing::Yuyv => {
                            let near = y * pitch + 2 * x + 2 * at + 1;
                            ((u16::from(bytes[near]) + u16::from(bytes[near + pitch])) / 2) as u8
                        }
                        Packing::Nv12 => colors[y / 2 * pitch + x + at],
                        Packing::I420 => colors[(at * half + y / 2) * (pitch / 2) + x / 2],
                    };
                    parts[at + 1].push(value);
                }
            }
        }
        parts.concat()
    }

    #[test]
    fn every_size_matches_a_plain_conversion_in_a_used_buffer() {
        let mut seed = 43_u32;
        let mut next = || {
            seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            (seed >> 24) as u8
        };
        let mut used = Vec::new();
        for packing in [Packing::I420, Packing::Nv12, Packing::Yuyv] {
            for width in (2..=70).step_by(2).chain([126, 128, 642]) {
                for (height, padding) in [(2, 0), (4, 6), (10, 2), (6, 64)] {
                    let layout = Layout { width, height, packing };
                    let pitch = width * if packing == Packing::Yuyv { 2 } else { 1 } + padding;
                    let source: Vec<u8> = (0..layout.required(pitch).unwrap()).map(|_| next()).collect();
                    let packed = layout.pack(&[Plane { bytes: &source, pitch }], used).unwrap();
                    assert_eq!(packed, expected(layout, &source, pitch), "{layout:?} {pitch}");
                    used = packed;
                }
            }
        }
    }

    #[test]
    fn refuse_unsupported_shapes_before_allocating() {
        for packing in [Packing::I420, Packing::Nv12, Packing::Yuyv] {
            let layout = Layout {
                width: 640,
                height: 480,
                packing,
            };
            for bad in [0, 1, 3, 4097, usize::MAX] {
                assert!(Layout { width: bad, ..layout }.required(1280).is_none());
                assert!(Layout { height: bad, ..layout }.required(1280).is_none());
            }
            for pitch in [639, 0, 16385, usize::MAX] {
                assert!(layout.required(pitch).is_none());
            }
        }
    }
}
