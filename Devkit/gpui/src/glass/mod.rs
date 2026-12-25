mod cache;
mod decode;
#[cfg(target_os = "macos")]
mod encode;
mod table;
#[cfg(test)]
pub(crate) mod tests;

use gpui::BackdropEffect;
use std::cell::RefCell;

thread_local! {
    static CACHE: RefCell<cache::Cache> = RefCell::default();
}

pub fn decode(bytes: &[u8]) -> Option<BackdropEffect> {
    CACHE.with_borrow_mut(|cache| decode::decode(bytes, cache))
}

#[cfg(feature = "desktop")]
pub fn decode_transient(bytes: &[u8]) -> Option<BackdropEffect> {
    decode::decode(bytes, &mut cache::Cache::default())
}

#[cfg(any(feature = "desktop", target_os = "macos"))]
pub fn reset() {
    CACHE.with_borrow_mut(|cache| *cache = cache::Cache::default());
}

#[cfg(test)]
pub(crate) fn cached_totals() -> (usize, u64) {
    CACHE.with_borrow(cache::Cache::totals)
}

#[cfg(feature = "desktop")]
pub fn program(shader: u32, entry: u32) -> Option<(gpui::EffectShader, gpui::EffectEntryPoints)> {
    let points = match table::entry(shader, entry)?.kind {
        table::Kind::Compute(name) => gpui::EffectEntryPoints::Compute(name),
        table::Kind::Draw(vertex, fragment) => gpui::EffectEntryPoints::Draw { vertex, fragment },
    };
    Some((table::shader(shader)?, points))
}
