use image::ImageDecoder;
use moxcms::{
    ColorProfile, DataColorSpace, Layout, ToneReprCurve, Transform8BitExecutor, TransformOptions,
    Xyzd,
};
use std::{
    panic::{AssertUnwindSafe, catch_unwind},
    sync::{Arc, LazyLock, Mutex},
};

const MAX_PROFILE: usize = 4 << 20;
const MAX_CACHED_PROFILE: usize = 64 << 10;
const MAX_CACHED_PROFILES: usize = 8;
const RUN: usize = 4096;

#[derive(Clone)]
pub(super) enum Colors {
    Table(Arc<[u8; 256]>),
    Transform(Arc<Transform8BitExecutor>),
}

type CachedProfile = ((usize, bool, Vec<u8>), Option<Colors>);

static PROFILE_CACHE: LazyLock<Mutex<Vec<CachedProfile>>> = LazyLock::new(|| Mutex::new(Vec::new()));

impl Colors {
    pub(super) fn of<const N: usize>(decoder: &mut impl ImageDecoder) -> Option<Self> {
        let is_gray = !decoder.color_type().has_color();
        Self::profile::<N>(&decoder.icc_profile().ok()??, is_gray)
    }

    pub(super) fn profile<const N: usize>(profile: &[u8], is_gray: bool) -> Option<Self> {
        if profile.len() > MAX_PROFILE {
            return None;
        }
        Self::cached::<N>(profile, is_gray)
    }

    fn cached<const N: usize>(profile: &[u8], is_gray: bool) -> Option<Self> {
        if profile.len() <= MAX_CACHED_PROFILE
            && let Ok(cache) = PROFILE_CACHE.lock()
            && let Some((_, colors)) = cache.iter().find(|((n, gray, bytes), _)| *n == N && *gray == is_gray && bytes.as_slice() == profile)
        {
            return colors.clone();
        }
        let built = catch_unwind(AssertUnwindSafe(|| Self::new::<N>(profile, is_gray))).ok()?;
        if profile.len() <= MAX_CACHED_PROFILE
            && let Ok(mut cache) = PROFILE_CACHE.lock()
        {
            if let Some((_, colors)) = cache.iter().find(|((n, gray, bytes), _)| *n == N && *gray == is_gray && bytes.as_slice() == profile) {
                return colors.clone();
            }
            if cache.len() >= MAX_CACHED_PROFILES {
                cache.remove(0);
            }
            cache.push(((N, is_gray, profile.to_vec()), built.clone()));
        }
        built
    }

    fn new<const N: usize>(profile: &[u8], is_gray: bool) -> Option<Self> {
        let source = ColorProfile::new_from_slice(profile).ok()?;
        let (space, layout) = match (is_gray, N) {
            (true, _) => (DataColorSpace::Gray, Layout::Gray),
            (_, 3) => (DataColorSpace::Rgb, Layout::Rgb),
            _ => (DataColorSpace::Rgb, Layout::Rgba),
        };
        let srgb = ColorProfile::new_srgb();
        if source.color_space != space || !is_gray && is_srgb(&source, &srgb) {
            return None;
        }
        let target = if is_gray { Layout::Rgb } else { layout };
        let transform = source
            .create_transform_8bit(layout, &srgb, target, TransformOptions::default())
            .ok()?;
        if is_gray {
            let levels: [u8; 256] = std::array::from_fn(|level| level as u8);
            let mut shown = [0; 768];
            transform.transform(&levels, &mut shown).ok()?;
            let table = Arc::new(std::array::from_fn(|level| shown[level * 3]));
            return (!alike(&levels, &*table)).then_some(Self::Table(table));
        }
        let steps = [0, 32, 64, 128, 192, 255];
        let cube: Vec<u8> = steps
            .iter()
            .flat_map(|&red| steps.iter().map(move |&green| (red, green)))
            .flat_map(|(red, green)| steps.map(|blue| [red, green, blue, 255]))
            .flat_map(|color| color.into_iter().take(N))
            .collect();
        let mut shown = vec![0; cube.len()];
        transform.transform(&cube, &mut shown).ok()?;
        (!alike(&cube, &shown)).then_some(Self::Transform(transform))
    }

    pub(super) fn apply<const N: usize>(&self, pixels: &mut [u8]) {
        match self {
            Self::Table(table) => {
                for pixel in pixels.as_chunks_mut::<N>().0 {
                    for level in &mut pixel[..N.min(3)] {
                        *level = table[usize::from(*level)];
                    }
                }
            }
            Self::Transform(transform) => {
                let mut run = [0u8; RUN * 4];
                for pixels in pixels.chunks_mut(RUN * N) {
                    let run = &mut run[..pixels.len()];
                    run.copy_from_slice(pixels);
                    if transform.transform(run, pixels).is_err() {
                        pixels.copy_from_slice(run);
                    }
                }
            }
        }
    }
}

fn alike(left: &[u8], right: &[u8]) -> bool {
    left.iter()
        .zip(right)
        .all(|(&left, &right)| left.abs_diff(right) <= 1)
}

fn is_srgb(source: &ColorProfile, srgb: &ColorProfile) -> bool {
    let near = |left: Xyzd, right: Xyzd| {
        let apart = [left.x - right.x, left.y - right.y, left.z - right.z];
        apart.iter().all(|apart| apart.abs() < 0.0005)
    };
    let is_table = |curve: &Option<ToneReprCurve>| match curve {
        Some(ToneReprCurve::Lut(levels)) if levels.len() > 1 => {
            let last = (levels.len() - 1) as f64;
            levels.iter().enumerate().all(|(index, &level)| {
                let shown = index as f64 / last;
                let light = if shown <= 0.04045 {
                    shown / 12.92
                } else {
                    ((shown + 0.055) / 1.055).powf(2.4)
                };
                (f64::from(level) / 65535. - light).abs() < 0.0001
            })
        }
        Some(ToneReprCurve::Parametric(values)) => {
            let known = [2.4, 1. / 1.055, 0.055 / 1.055, 1. / 12.92, 0.04045];
            values.len() == known.len()
                && values
                    .iter()
                    .zip(known)
                    .all(|(value, known)| (value - known).abs() < 0.0001)
        }
        _ => false,
    };
    source.lut_a_to_b_perceptual.is_none()
        && source.lut_a_to_b_colorimetric.is_none()
        && near(source.red_colorant, srgb.red_colorant)
        && near(source.green_colorant, srgb.green_colorant)
        && near(source.blue_colorant, srgb.blue_colorant)
        && [&source.red_trc, &source.green_trc, &source.blue_trc]
            .into_iter()
            .all(is_table)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{Media, Source};
    use image::{
        DynamicImage, ImageEncoder, Rgb, RgbImage,
        codecs::{jpeg::JpegEncoder, png::PngEncoder, webp::WebPEncoder},
    };

    const SAMPLES: [([u8; 3], [u8; 3]); 4] = [
        ([230, 120, 60], [247, 112, 38]),
        ([40, 140, 70], [0, 142, 61]),
        ([224, 172, 140], [234, 169, 135]),
        ([128, 128, 128], [128, 128, 128]),
    ];

    fn picture() -> DynamicImage {
        RgbImage::from_fn(64, 16, |x, _| Rgb(SAMPLES[x as usize / 16].0)).into()
    }

    fn encoded(format: &str, image: &DynamicImage, profile: Option<Vec<u8>>) -> Vec<u8> {
        fn write(mut encoder: impl ImageEncoder, image: &DynamicImage, profile: Option<Vec<u8>>) {
            if let Some(profile) = profile {
                encoder.set_icc_profile(profile).unwrap();
            }
            image.write_with_encoder(encoder).unwrap();
        }
        let mut data = Vec::new();
        match format {
            "png" => write(PngEncoder::new(&mut data), image, profile),
            "webp" => write(WebPEncoder::new_lossless(&mut data), image, profile),
            _ => write(
                JpegEncoder::new_with_quality(&mut data, 100),
                image,
                profile,
            ),
        }
        data
    }

    fn shown(data: &[u8]) -> Vec<u8> {
        let media = Media::open(data).unwrap();
        assert!(!matches!(media.source, Source::Frames(_)));
        let mut pixels = vec![0; media.size.bytes];
        media.render(0., &mut pixels).unwrap();
        pixels
    }

    #[track_caller]
    fn assert_near(left: &[u8], right: &[u8], apart: u8) {
        assert_eq!(left.len(), right.len());
        let most = left.iter().zip(right).map(|(a, b)| a.abs_diff(*b)).max();
        assert!(most <= Some(apart), "{most:?}");
    }

    #[test]
    fn display_p3_photos_are_shown_in_srgb() {
        let profile = ColorProfile::new_display_p3().encode().unwrap();
        for format in ["png", "webp", "jpeg"] {
            let pixels = shown(&encoded(format, &picture(), Some(profile.clone())));
            for (index, (_, right)) in SAMPLES.iter().enumerate() {
                let at = (8 * 64 + index * 16 + 8) * 4;
                assert_near(
                    &pixels[at..at + 3],
                    right,
                    if format == "jpeg" { 3 } else { 1 },
                );
                assert_eq!(pixels[at + 3], 255);
            }
        }
    }

    #[test]
    fn repeated_icc_profiles_share_cached_transform_and_stay_bounded() {
        let profile = ColorProfile::new_display_p3().encode().unwrap();
        let first = Colors::cached::<3>(&profile, false).unwrap();
        let second = Colors::cached::<3>(&profile, false).unwrap();
        match (first, second) {
            (Colors::Transform(a), Colors::Transform(b)) => assert!(Arc::ptr_eq(&a, &b)),
            _ => panic!("expected cached transform"),
        }
        for i in 0..(MAX_CACHED_PROFILES + 4) {
            let dummy = vec![i as u8; 32];
            assert!(Colors::cached::<3>(&dummy, false).is_none());
        }
        assert!(PROFILE_CACHE.lock().unwrap().len() <= MAX_CACHED_PROFILES);
    }

    #[test]
    fn a_transparent_picture_is_converted_before_its_alpha_is_applied() {
        let profile = ColorProfile::new_display_p3().encode().unwrap();
        let mut image = picture().into_rgba8();
        image.pixels_mut().for_each(|pixel| pixel[3] = 128);
        let pixels = shown(&encoded("png", &image.into(), Some(profile)));
        for (index, (_, right)) in SAMPLES.iter().enumerate() {
            let half = right.map(|level| ((u16::from(level) * 128 + 127) / 255) as u8);
            let at = (index * 16 + 8) * 4;
            assert_near(&pixels[at..at + 3], &half, 1);
            assert_eq!(pixels[at + 3], 128);
        }
    }

    #[test]
    fn a_gray_profile_changes_gray_pictures_only() {
        let profile = ColorProfile::new_gray_with_gamma(1.).encode().unwrap();
        let gray = DynamicImage::ImageLuma8(picture().into_luma8());
        let plain = shown(&encoded("png", &gray, None));
        let bright = shown(&encoded("png", &gray, Some(profile.clone())));
        assert!(
            plain
                .iter()
                .zip(&bright)
                .all(|(plain, bright)| bright >= plain)
        );
        assert_ne!(plain, bright);
        let color = encoded("png", &picture(), Some(profile));
        assert_eq!(shown(&color), shown(&encoded("png", &picture(), None)));
    }

    #[test]
    fn srgb_and_unusable_profiles_change_nothing() {
        let good = ColorProfile::new_display_p3().encode().unwrap();
        let mut counted = good.clone();
        counted[128..132].fill(255);
        let mut empty = good.clone();
        empty[200..].fill(0);
        let mut large = good.clone();
        large.resize(16 << 20, 0);
        let profiles = [
            ColorProfile::new_srgb().encode().unwrap(),
            ColorProfile::new_lab().encode().unwrap_or_default(),
            good[..200].to_vec(),
            vec![7; 500],
            counted,
            empty,
            large,
        ];
        let plain = shown(&encoded("png", &picture(), None));
        for (index, profile) in profiles.into_iter().enumerate() {
            let pixels = shown(&encoded("png", &picture(), Some(profile)));
            assert_eq!(pixels, plain, "profile {index}");
        }
    }

    #[test]
    fn the_known_srgb_profile_needs_no_conversion() {
        let srgb = ColorProfile::new_srgb();
        assert!(is_srgb(
            &ColorProfile::new_from_slice(&srgb.encode().unwrap()).unwrap(),
            &srgb
        ));
        for other in [
            ColorProfile::new_display_p3(),
            ColorProfile::new_adobe_rgb(),
        ] {
            assert!(!is_srgb(&other, &srgb));
        }
    }
}
