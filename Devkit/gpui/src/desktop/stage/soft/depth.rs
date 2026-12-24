use crate::desktop::turn::Place;
use tiny_skia::{Mask, Pixmap, PixmapRef, PremultipliedColorU8};

const MAX_STEPS: f32 = 8.;

struct Source<'a> {
    pixels: &'a [PremultipliedColorU8],
    size: [i32; 2],
}

fn channels(pixel: PremultipliedColorU8) -> [f32; 4] {
    [pixel.red(), pixel.green(), pixel.blue(), pixel.alpha()].map(f32::from)
}

impl Source<'_> {
    fn texel(&self, x: i32, y: i32) -> PremultipliedColorU8 {
        let [width, height] = self.size;
        self.pixels[(y.clamp(0, height - 1) * width + x.clamp(0, width - 1)) as usize]
    }

    fn sample(&self, [x, y]: [f32; 2]) -> [f32; 4] {
        let [width, height] = self.size.map(|side| side as f32);
        if !(0. ..=width).contains(&x) || !(0. ..=height).contains(&y) {
            return [0.; 4];
        }
        let ([x, y], [left, top]) = ([x - 0.5, y - 0.5], [(x - 0.5).floor(), (y - 0.5).floor()]);
        let ([across, down], [left, top]) = ([x - left, y - top], [left as i32, top as i32]);
        let around = [(0, 0), (1, 0), (0, 1), (1, 1)].map(|(right, below)| self.texel(left + right, top + below));
        if around[1..].iter().all(|pixel| *pixel == around[0]) {
            return channels(around[0]);
        }
        let [a, b, c, d] = around.map(channels);
        std::array::from_fn(|i| {
            let upper = a[i] + (b[i] - a[i]) * across;
            let lower = c[i] + (d[i] - c[i]) * across;
            upper + (lower - upper) * down
        })
    }
}

fn color(source: &Source, back: &Place, [x, y]: [f32; 2]) -> [f32; 4] {
    let middle = [x + 0.5, y + 0.5];
    let seen = back.point(middle);
    let [across, down] = back.steps(middle, seen.unwrap_or([0.; 2])).map(|step| (step + 0.5).clamp(1., MAX_STEPS) as u32);
    if across * down == 1 {
        return seen.map_or([0.; 4], |from| source.sample(from));
    }
    let mut sum = [0.; 4];
    for row in 0..down {
        for column in 0..across {
            let at = [x + (column as f32 + 0.5) / across as f32, y + (row as f32 + 0.5) / down as f32];
            let Some(from) = back.point(at) else { continue };
            let taken = source.sample(from);
            sum = std::array::from_fn(|i| sum[i] + taken[i]);
        }
    }
    sum.map(|v| v / (across * down) as f32)
}

pub(super) fn project(map: &mut Pixmap, picture: PixmapRef, place: Place, opacity: f32, mask: Option<&Mask>) {
    let (width, height) = (map.width(), map.height());
    let size = [picture.width(), picture.height()];
    let Some(back) = place.invert() else { return };
    let Some([left, top, right, bottom]) = place.area([0., 0., size[0] as f32, size[1] as f32]) else { return };
    let span = |low: f32, high: f32, most: u32| low.floor().max(0.) as usize..high.ceil().clamp(0., most as f32) as usize;
    let (columns, rows) = (span(left, right, width), span(top, bottom, height));
    if columns.is_empty() {
        return;
    }
    let source = Source { pixels: picture.pixels(), size: size.map(|side| side as i32) };
    for y in rows {
        let start = y * width as usize;
        for x in columns.clone() {
            let kept = mask.map_or(1., |mask| f32::from(mask.data()[start + x]) / 255.) * opacity;
            if kept == 0. {
                continue;
            }
            let shown = color(&source, &back, [x as f32, y as f32]).map(|v| v * kept);
            if shown[3] == 0. {
                continue;
            }
            let under = &mut map.pixels_mut()[start + x];
            let left = 1. - shown[3] / 255.;
            let old = channels(*under);
            let [r, g, b, a]: [u8; 4] = std::array::from_fn(|i| (shown[i] + old[i] * left + 0.5) as u8);
            if let Some(mixed) = PremultipliedColorU8::from_rgba(r.min(a), g.min(a), b.min(a), a) {
                *under = mixed;
            }
        }
    }
}
