use loom_win32_shell::text;
use safer_ffi::prelude::*;

#[derive_ReprC]
#[repr(C)]
#[derive(Clone, Copy)]
pub struct LoomTextPlace {
    x: f32,
    y: f32,
    width: f32,
    height: f32,
}

#[derive_ReprC]
#[repr(C)]
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct LoomTextPage {
    angle: f64,
    read: bool,
}

#[ffi_export]
pub fn loom_text_languages(found: extern "C" fn(char_p::Raw)) {
    for language in text::languages().unwrap_or_default() {
        if let Ok(language) = char_p::Box::try_from(language) {
            found(language.as_ref().into());
        }
    }
}

#[ffi_export]
pub fn loom_text_side() -> u32 {
    text::maximum_side().unwrap_or_default()
}

#[ffi_export]
pub fn loom_text_read(
    id: u32,
    language: char_p::Ref<'_>,
    gray: c_slice::Ref<'_, u8>,
    width: u32,
    height: u32,
    word: extern "C" fn(u32, u32, LoomTextPlace, char_p::Raw),
) -> LoomTextPage {
    let Ok(page) = text::read(language.to_str(), &gray, width, height) else { return LoomTextPage::default() };
    for (line, words) in (0..).zip(page.lines) {
        for (text, text::Place { x, y, width, height }) in words {
            if let Ok(text) = char_p::Box::try_from(text) {
                word(id, line, LoomTextPlace { x, y, width, height }, text.as_ref().into());
            }
        }
    }
    LoomTextPage { angle: page.angle, read: true }
}
