use super::{Media, Pixmap, STORE};
use safer_ffi::prelude::*;

const MAX_SIDE: f32 = 1024.;

#[derive_ReprC]
#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct SymbolImage {
    pub id: u32,
    pub w: f32,
    pub h: f32,
}

#[cfg(not(target_os = "macos"))]
fn raster(_: &str, _: f32, _: f32, _: f32, _: bool) -> Option<([f32; 2], Pixmap)> {
    None
}

#[cfg(target_os = "macos")]
fn raster(name: &str, points: f32, weight: f32, scale: f32, fills_pixels: bool) -> Option<([f32; 2], Pixmap)> {
    let symbol = gpui_platform::system_symbol(name, points, gpui::FontWeight(weight), scale, fills_pixels)?;
    Some(([symbol.size.width.into(), symbol.size.height.into()], Pixmap::from_image(symbol.image)))
}

#[ffi_export]
pub fn loom_image_symbol(name: char_p::Ref<'_>, points: f32, weight: f32, scale: f32, fills_pixels: bool) -> SymbolImage {
    if !(points > 0. && points <= MAX_SIDE && scale > 0. && scale <= 8.) {
        return SymbolImage::default();
    }
    let Some(([w, h], pixels)) = raster(name.to_str(), points, weight, scale, fills_pixels) else { return SymbolImage::default() };
    let id = STORE.with_borrow_mut(|s| s.place(Media { size: (pixels.width, pixels.height), pixels: Some(pixels), ..Media::default() }));
    SymbolImage { id: id + 1, w, h }
}

#[ffi_export]
pub fn loom_image_symbol_close(id: u32) {
    STORE.with_borrow_mut(|s| {
        let index = id.wrapping_sub(1);
        if s.items.get(index as usize).is_some_and(|media| media.handle == 0 && media.pixels.is_some()) {
            s.release(index);
        }
    });
}

#[cfg(all(test, target_os = "macos"))]
mod tests {
    use super::super::{reset, tests::exclusive};
    use super::*;

    fn symbol(name: &str, points: f32, weight: f32, scale: f32) -> SymbolImage {
        loom_image_symbol(std::ffi::CString::new(name).unwrap().as_c_str().into(), points, weight, scale, false)
    }

    fn covered(id: u32) -> u64 {
        STORE.with_borrow(|s| s.items[id as usize - 1].pixels.as_ref().unwrap().bytes().as_chunks::<4>().0.iter().map(|p| u64::from(p[3])).sum())
    }

    #[test]
    fn a_system_symbol_has_its_size_scale_and_weight() {
        let _guard = exclusive();
        reset();
        let (plain, sharp, heavy) = (symbol("lock.fill", 20., 400., 1.), symbol("lock.fill", 20., 400., 2.), symbol("lock.fill", 20., 900., 2.));
        assert!(plain.id > 0 && plain.w > 5. && plain.h > 10.);
        assert_eq!([plain.w, plain.h], [sharp.w, sharp.h]);
        STORE.with_borrow(|s| {
            let size = |image: SymbolImage| s.items[image.id as usize - 1].size;
            assert_eq!(size(plain), (plain.w.ceil() as u32, plain.h.ceil() as u32));
            assert_eq!(size(sharp), ((sharp.w * 2.).ceil() as u32, (sharp.h * 2.).ceil() as u32));
        });
        assert!(covered(sharp.id) > 3 * covered(plain.id) && covered(heavy.id) != covered(sharp.id));
        reset();
    }

    #[test]
    fn an_unknown_name_or_size_has_no_picture() {
        let _guard = exclusive();
        reset();
        for (name, points, scale) in [("no.such.symbol", 20., 1.), ("lock.fill", 0., 1.), ("lock.fill", 5000., 1.), ("lock.fill", 20., f32::NAN)] {
            assert_eq!(symbol(name, points, 400., scale).id, 0);
        }
        reset();
    }
}
