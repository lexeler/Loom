use super::*;
use gpu::GpuTexture;
use std::hash::{BuildHasherDefault, Hasher};

/// A multiply-rotate hash over 8-byte words. Keys are display list bytes the
/// app produced, so collision attacks do not apply, and SipHash dominated
/// frames whose keys span whole subtrees.
#[derive(Default)]
pub(in crate::v2) struct Fast(u64);

fn mix(h: u64, word: u64) -> u64 {
    (h.rotate_left(5) ^ word).wrapping_mul(0x517c_c1b7_2722_0a95)
}

impl Hasher for Fast {
    fn write(&mut self, bytes: &[u8]) {
        let mut h = self.0;
        let (blocks, rest) = bytes.as_chunks::<32>();
        if !blocks.is_empty() {
            let mut lanes = [h; 4];
            for block in blocks {
                for (lane, word) in lanes.iter_mut().zip(block.as_chunks::<8>().0) {
                    *lane = mix(*lane, u64::from_le_bytes(*word));
                }
            }
            h = lanes.into_iter().fold(h, mix);
        }
        let (words, tail) = rest.as_chunks::<8>();
        for word in words {
            h = mix(h, u64::from_le_bytes(*word));
        }
        let mut last = [0; 8];
        last[..tail.len()].copy_from_slice(tail);
        self.0 = mix(h, u64::from_le_bytes(last) ^ (bytes.len() as u64) << 56);
    }

    fn write_u64(&mut self, n: u64) {
        self.0 = mix(self.0, n);
    }

    fn finish(&self) -> u64 {
        self.0 ^ (self.0 >> 32)
    }
}

pub(in crate::v2) type Map<K, V> = HashMap<K, V, BuildHasherDefault<Fast>>;

#[cfg(has_paths)]
type Stroke = (Rc<[u8]>, crate::paths::Outline, bool);

#[cfg(has_paths)]
type Shape = ([f32; 6], Vec<u8>, Rc<[u8]>, Option<gpui::Path>);

struct FrameUse {
    used: bool,
    has_gradient: bool,
    created: bool,
}

impl FrameUse {
    fn new(has_gradient: bool) -> Self {
        Self {
            used: true,
            has_gradient,
            created: true,
        }
    }

    fn begin(&mut self) {
        self.used = false;
        self.created = false;
    }

    fn draw(&mut self, bounds: [f32; 4], isolated: bool, damage: &mut Vec<[f32; 4]>) {
        self.used = true;
        if self.has_gradient && (self.created || isolated) {
            damage.push(bounds);
        }
    }
}

// Offscreen layers are kept while they are drawn every frame, and evicted
// targets are recycled by size so steady animation allocates no textures.
pub(super) struct Layer {
    pub content: GpuTexture,
    pub mask: Option<GpuTexture>,
    pub size: (u32, u32),
    rounded: bool,
    first: u64,
    order: u32,
    usage: FrameUse,
}

struct SizedTarget {
    exact: (u32, u32),
    target: (u32, u32),
    uses: u32,
    last: u64,
    changed: bool,
}

impl SizedTarget {
    fn used_within(&self, frames: u64, now: u64) -> bool {
        now.saturating_sub(self.last) <= frames
    }
}

pub(super) const PAGE: u32 = crate::budget::PAGE;
pub(super) const GUTTER: u32 = crate::budget::GUTTER;

pub(super) struct Page {
    pub level: u32,
    height: u32,
    pub tall: bool,
    long: bool,
    length: u32,
    owner: Option<usize>,
    pub texture: Option<GpuTexture>,
    pub written: bool,
    pub scene: Scene,
    shelf: crate::budget::ScratchShelf,
}

fn page_size(length: u32, height: u32, tall: bool) -> (u32, u32) {
    if tall { (height, length) } else { (length, height) }
}

fn is_scratch_page(size: (u32, u32), lengths: [u32; 4]) -> bool {
    (0..4).any(|kind| {
        let (length, breadth) = if kind % 2 == 1 { (size.1, size.0) } else { size };
        length == lengths[kind] && breadth == crate::budget::scratch_page_height(breadth)
    })
}

fn page_kind(tall: bool, long: bool) -> usize {
    tall as usize + 2 * long as usize
}

impl Page {
    pub fn size(&self) -> (u32, u32) {
        page_size(self.length, self.height, self.tall)
    }

    fn alloc(&mut self, w: u32, h: u32) -> Option<(u32, u32)> {
        self.shelf.alloc(self.height, w, h)
    }
}

#[derive(Default)]
pub(in crate::v2) struct Cache {
    pub(super) pages: Vec<Page>,
    levels: Vec<[crate::budget::ScratchLevel; 4]>,
    pub(super) spare_scenes: Vec<Scene>,
    recycled: Vec<((u32, u32), GpuTexture, bool)>,
    pub(super) lookup_key: Vec<u8>,
    // Uncached layers by the frame they first appeared in and their last.
    layer_seen: Map<(u64, u64), (u64, u64)>,
    layers: Map<Vec<u8>, Layer>,
    layer_bytes: usize,
    lookups: u32,
    layer_budget: usize,
    pool: Map<(u32, u32), Vec<(Option<GpuTexture>, u64)>>,
    large_sizes: Map<(u32, u32), (u64, u64)>,
    sized: Vec<SizedTarget>,
    pool_bytes: usize,
    pool_budget: usize,
    viewport: (u32, u32),
    resized: Option<u64>,
    skipped_paints: u64,
    // Uncached targets drawn this frame return to the pool when it ends.
    transient: Vec<Layer>,
    #[cfg(has_effects)]
    gradient_key: Vec<u8>,
    pub(super) uniforms: Vec<f32>,
    // Uncached gradients by the frame they first appeared in and their last.
    fresh: Map<(u64, u64), (u64, u64)>,
    gradient_damage: Vec<[f32; 4]>,
    frame: u64,
    raster_budget: usize,
    /// Offscreen renders since creation, for tests.
    pub(in crate::v2) rasters: usize,
    pub(in crate::v2) blurs: usize,
    pub(in crate::v2) targets: usize,
    tiles: Map<Vec<u8>, (Rc<Texture>, usize, FrameUse)>,
    tile_bytes: usize,
    // Built paths by their commands, style, transform and clip. Entries own
    // their commands, so the address in a key cannot be reused while cached.
    #[cfg(has_paths)]
    paths: Map<Vec<u8>, (Rc<[u8]>, Option<gpui::PaintedPath>, bool)>,
    #[cfg(has_paths)]
    path_key: Vec<u8>,
    // Outlines of whole strokes before their transform, by commands, scale
    // and style without color. Entries own their commands as well.
    #[cfg(has_paths)]
    strokes: Map<Vec<u8>, Stroke>,
    #[cfg(has_paths)]
    last_shape: Option<Shape>,
    #[cfg(has_paths)]
    trimmed: crate::paths::Trimmed,
    outlines: Map<Vec<u8>, (Rc<slice::Outline>, bool)>,
    outline_key: Vec<u8>,
    pub(super) retained_texts: Vec<Text>,
}

// Pixels of new gradient bitmaps per frame, and the largest one cached.
const RASTER_BUDGET: usize = 256 * 1024;
const MAX_GRADIENT_PIXELS: usize = 256 * 256;
const POOL_IDLE_FRAMES: u64 = 2;
const SIZED_IDLE_FRAMES: u64 = 6;
const SETTLED_USES: u32 = 3;
const STILL_FRAMES: u64 = 30;
pub(super) const SPARE_SCENE_LIMIT: usize = 4;
const TILE_LIMIT: usize = 256;
const TILE_BYTE_LIMIT: usize = 8 * 1024 * 1024;
#[cfg(has_paths)]
const PATH_LIMIT: usize = 1024;
const OUTLINE_LIMIT: usize = 1024;
const RECYCLED_CAPACITY_LIMIT: usize = 256;
const LOOKUP_KEY_CAPACITY_LIMIT: usize = 64 * 1024;

fn texture_bytes((w, h): (u32, u32)) -> usize {
    w as usize * h as usize * 4
}

fn is_large(size: (u32, u32)) -> bool {
    texture_bytes(size) >= crate::budget::scratch_page_bytes(crate::budget::SHORT_PAGE_HEIGHT)
}

fn keep_exact(sized: &mut Vec<SizedTarget>, exact: (u32, u32), frame: u64) {
    sized.retain(|known| known.exact != exact);
    sized.push(SizedTarget {
        exact,
        target: exact,
        uses: 1,
        last: frame,
        changed: false,
    });
}

fn digest_key(bytes: &[u8]) -> (u64, u64) {
    let mut a = Fast(0);
    a.write(bytes);
    let mut b = Fast(0x9e37_79b9_7f4a_7c15);
    b.write(bytes);
    (a.finish(), b.finish())
}

impl Cache {
    #[cfg(test)]
    pub(in crate::v2) fn tile_count(&self) -> usize {
        self.tiles.len()
    }

    #[cfg(test)]
    pub(in crate::v2) fn layer_count(&self) -> usize {
        self.layers.len()
    }

    #[cfg(test)]
    pub(in crate::v2) fn pooled_pages(&self, height: u32) -> usize {
        self.pool.iter()
            .filter(|&(&(w, h), _)| h == height && (self.page_lengths().contains(&w) || self.page_lengths().contains(&h) && w == crate::budget::scratch_page_height(w)))
            .map(|(_, entries)| entries.len() - crate::budget::deferred_count(entries))
            .sum()
    }

    pub(in crate::v2) fn target_bytes(&self) -> (usize, usize) {
        let deferred: usize = self.pool.iter()
            .map(|(&size, entries)| crate::budget::deferred_count(entries) * texture_bytes(size))
            .sum();
        (self.layer_bytes, self.pool_bytes - deferred)
    }

    fn layer_budget(&self) -> usize {
        if self.layer_budget == 0 {
            crate::budget::MAX_LAYER_BUDGET
        } else {
            self.layer_budget
        }
    }

    fn pool_budget(&self) -> usize {
        if self.pool_budget == 0 {
            crate::budget::MAX_POOL_BUDGET
        } else {
            self.pool_budget
        }
    }

    pub(in crate::v2) fn set_viewport(&mut self, width: u32, height: u32) {
        self.layer_budget = crate::budget::layer_budget(width, height);
        self.pool_budget = crate::budget::pool_budget(width, height);
        if self.viewport != (0, 0) && self.viewport != (width, height) {
            self.resized = Some(self.frame);
        }
        let old = self.page_lengths();
        self.viewport = (width, height);
        self.drop_pages_of_other_lengths(old);
        self.make_room(0, self.frame);
    }

    fn make_room(&mut self, bytes: usize, before: u64) {
        let budget = self.pool_budget();
        while self.pool_bytes + bytes > budget {
            let Some(size) = self
                .pool
                .iter()
                .filter_map(|(&size, textures)| {
                    let (_, returned) = textures.first()?;
                    (*returned < before)
                        .then_some((*returned, std::cmp::Reverse(texture_bytes(size)), size))
                })
                .min()
                .map(|(_, _, size)| size)
            else {
                break;
            };
            if let Some(textures) = self.pool.get_mut(&size) {
                textures.remove(0);
                if textures.is_empty() {
                    self.pool.remove(&size);
                }
            }
            self.pool_bytes = self.pool_bytes.saturating_sub(texture_bytes(size));
        }
    }

    pub(in crate::v2) fn begin(&mut self, reset: bool) {
        self.pages.clear();
        for level in self.levels.iter_mut().flatten() {
            level.clear();
        }
        self.retained_texts.clear();
        if reset {
            self.tiles.clear();
            self.tile_bytes = 0;
            self.fresh.clear();
            for (_, layer) in std::mem::take(&mut self.layers) {
                self.recycle(layer);
            }
            self.layer_bytes = 0;
            self.layer_seen.clear();
        }
        for layer in self.layers.values_mut() {
            layer.usage.begin();
        }
        for (_, _, usage) in self.tiles.values_mut() {
            usage.begin();
        }
        self.frame += 1;
        self.lookups = 0;
        self.raster_budget = RASTER_BUDGET;
        self.gradient_damage.clear();
    }

    fn page_lengths(&self) -> [u32; 4] {
        let (width, height) = self.viewport;
        let length = crate::budget::scratch_page_length;
        [length(width), length(height), PAGE, PAGE]
    }

    fn drop_pages_of_other_lengths(&mut self, old: [u32; 4]) {
        let new = self.page_lengths();
        let mut freed = 0usize;
        self.pool.retain(|size, textures| {
            let keep = !is_scratch_page(*size, old) || is_scratch_page(*size, new) || self.sized.iter().any(|known| known.target == *size);
            if !keep {
                freed += textures.len() * texture_bytes(*size);
            }
            keep
        });
        self.pool_bytes = self.pool_bytes.saturating_sub(freed);
    }

    fn drop_unused_scratch_pages(&mut self, keep: [u32; 4]) {
        if keep == [0; 4] {
            return;
        }
        let mut freed = 0usize;
        let lengths = self.page_lengths();
        self.pool.retain(|size, textures| {
            let mut limits = (0..4).filter_map(|kind| {
                let (length, breadth) = if kind % 2 == 1 { (size.1, size.0) } else { *size };
                let is_page = length == lengths[kind] && breadth == crate::budget::scratch_page_height(breadth);
                is_page.then_some(breadth > keep[kind])
            });
            let unused = limits.next().is_some_and(|first| first && limits.all(|other| other));
            if unused
                && !self.sized.iter().any(|known| known.target == *size)
            {
                freed += textures.len() * texture_bytes(*size);
                false
            } else {
                true
            }
        });
        self.pool_bytes = self.pool_bytes.saturating_sub(freed);
    }

    pub(super) fn project_gradient_damage(&mut self, start: usize, bounds: [f32; 4]) {
        if self.gradient_damage.len() > start {
            self.gradient_damage.truncate(start);
            self.gradient_damage.push(bounds);
        }
    }

    pub(in crate::v2) fn gradient_damage(&self) -> &[[f32; 4]] {
        &self.gradient_damage
    }

    #[cfg(has_effects)]
    pub(in crate::v2) fn clear_gradient_damage(&mut self) {
        self.gradient_damage.clear();
    }

    pub(super) fn finish(&mut self) {
        let mut freed_bytes = 0usize;
        for (_, layer) in self.layers.extract_if(|_, layer| !layer.usage.used) {
            freed_bytes += Self::layer_size(&layer);
            let size = layer.size;
            let frame = self.frame;
            let in_use = |known: &SizedTarget| known.target == size && known.last == frame;
            if layer.rounded && !self.sized.iter().any(in_use) {
                continue;
            }
            for texture in [Some(layer.content), layer.mask].into_iter().flatten() {
                self.recycled.push((size, texture, layer.rounded));
            }
        }
        self.layer_bytes -= freed_bytes;
        let mut recycled = std::mem::take(&mut self.recycled);
        for (size, texture, drawn) in recycled.drain(..) {
            self.return_target(size, Some(texture), drawn);
        }
        if recycled.capacity() > RECYCLED_CAPACITY_LIMIT {
            recycled.shrink_to(RECYCLED_CAPACITY_LIMIT);
        }
        self.recycled = recycled;
        if self.lookup_key.capacity() > LOOKUP_KEY_CAPACITY_LIMIT {
            self.lookup_key.shrink_to(LOOKUP_KEY_CAPACITY_LIMIT);
        }
        if self.outline_key.capacity() > LOOKUP_KEY_CAPACITY_LIMIT {
            self.outline_key.clear();
            self.outline_key.shrink_to(LOOKUP_KEY_CAPACITY_LIMIT);
        }
        for layer in std::mem::take(&mut self.transient) {
            for texture in [Some(layer.content), layer.mask].into_iter().flatten() {
                self.return_target(layer.size, Some(texture), true);
            }
        }
        let mut tile_bytes = self.tile_bytes;
        self.tiles.retain(|_, (_, bytes, usage)| {
            if usage.used {
                true
            } else {
                tile_bytes = tile_bytes.saturating_sub(*bytes);
                false
            }
        });
        if self.tiles.len() > TILE_LIMIT || tile_bytes > TILE_BYTE_LIMIT {
            let mut excess = self.tiles.len().saturating_sub(TILE_LIMIT);
            self.tiles.retain(|_, (_, bytes, _)| {
                if excess > 0 || tile_bytes > TILE_BYTE_LIMIT {
                    excess = excess.saturating_sub(1);
                    tile_bytes = tile_bytes.saturating_sub(*bytes);
                    false
                } else {
                    true
                }
            });
        }
        self.tile_bytes = tile_bytes;
        #[cfg(has_paths)]
        {
            self.strokes.retain(|_, (_, _, used)| std::mem::take(used));
            self.last_shape = None;
            self.trimmed = None;
            self.paths.retain(|_, (_, _, used)| std::mem::take(used));
            if self.paths.len() > PATH_LIMIT {
                let mut excess = self.paths.len() - PATH_LIMIT;
                self.paths.retain(|_, _| {
                    if excess > 0 {
                        excess -= 1;
                        false
                    } else {
                        true
                    }
                });
            }
        }
        self.outlines.retain(|_, (_, used)| std::mem::take(used));
        let frame = self.frame;
        self.fresh.retain(|_, (_, last)| *last == frame);
        self.layer_seen.retain(|_, (_, last)| *last == frame);
        self.large_sizes
            .retain(|_, (_, last)| frame.saturating_sub(*last) <= POOL_IDLE_FRAMES + 1);
        self.sized
            .retain(|known| known.used_within(SIZED_IDLE_FRAMES, frame));
        let mut scratch_needed = [0u32; 4];
        for mut page in std::mem::take(&mut self.pages) {
            page.scene.clear();
            let size = page.size();
            self.spare_scenes.push(page.scene);
            let fit = crate::budget::scratch_page_height(page.shelf.needed);
            let needed = &mut scratch_needed[page_kind(page.tall, page.long)];
            *needed = (*needed).max(fit);
            if page.owner.is_none() {
                if page.height > fit {
                    continue;
                }
                self.return_target(size, page.texture, true);

            }
        }
        self.drop_unused_scratch_pages(scratch_needed);
        if self.spare_scenes.len() > SPARE_SCENE_LIMIT {
            self.spare_scenes.truncate(SPARE_SCENE_LIMIT);
        }
        self.skipped_paints = 0;
        self.trim_pool(POOL_IDLE_FRAMES);
        self.make_room(0, self.frame);
    }

    pub(in crate::v2) fn skip_paint(&mut self) {
        if self.skipped_paints < POOL_IDLE_FRAMES {
            self.skipped_paints += 1;
            if self.skipped_paints == POOL_IDLE_FRAMES {
                self.trim_pool(0);
                self.make_room(0, u64::MAX);
            }
        }
    }

    pub(in crate::v2) fn release_idle(&mut self) {
        self.pool.clear();
        self.pool_bytes = 0;
        self.layers.clear();
        self.layer_bytes = 0;
        self.layer_seen.clear();
        self.large_sizes.clear();
        self.sized.clear();
        self.transient.clear();
        self.recycled.clear();
        if self.recycled.capacity() > RECYCLED_CAPACITY_LIMIT {
            self.recycled.shrink_to(RECYCLED_CAPACITY_LIMIT);
        }
        self.spare_scenes.clear();
        self.tiles.clear();
        self.tile_bytes = 0;
        self.fresh.clear();
        self.outlines.clear();
        self.retained_texts.clear();
        #[cfg(has_paths)]
        {
            self.paths.clear();
            self.strokes.clear();
            self.last_shape = None;
            self.trimmed = None;
        }
        self.skipped_paints = POOL_IDLE_FRAMES;
    }

    fn trim_pool(&mut self, max_idle: u64) {
        let frame = self.frame;
        let mut freed = 0usize;
        self.pool.retain(|size, textures| {
            let bytes = texture_bytes(*size);
            let before = textures.len();
            let once = self.large_sizes.get(size).is_some_and(|(first, last)| first == last);
            let idle = if once { 0 } else { max_idle };
            textures.retain(|(_, returned)| frame.saturating_sub(*returned) <= idle);
            freed += (before - textures.len()) * bytes;
            !textures.is_empty()
        });
        self.pool_bytes = self.pool_bytes.saturating_sub(freed);
    }

    fn layer_size(layer: &Layer) -> usize {
        texture_bytes(layer.size) * (1 + layer.mask.is_some() as usize)
    }

    fn recycle(&mut self, layer: Layer) {
        self.layer_bytes -= Self::layer_size(&layer);
        for texture in [Some(layer.content), layer.mask].into_iter().flatten() {
            self.give(layer.size, texture);
        }
    }

    /// Returns a render target to the pool once nothing draws it any more.
    pub(super) fn give(&mut self, size: (u32, u32), texture: GpuTexture) {
        self.return_target(size, Some(texture), false);
    }

    fn return_target(&mut self, size: (u32, u32), texture: Option<GpuTexture>, drawn: bool) {
        let bytes = texture_bytes(size);
        let mut budget = self.pool_budget();
        if drawn {
            self.make_room(bytes, self.frame);
            budget *= 2;
        }
        if self.pool_bytes + bytes <= budget {
            self.pool_bytes += bytes;
            crate::budget::return_target(self.pool.entry(size).or_default(), texture, self.frame);
        }
    }

    fn steady_window(&self) -> (u32, u32) {
        let (width, height) = self.viewport;
        let whole = (crate::budget::padded(width), crate::budget::padded(height));
        let resizes = self
            .resized
            .is_some_and(|resized| self.frame.saturating_sub(resized) <= STILL_FRAMES);
        if resizes || 2 * texture_bytes(whole) > self.pool_budget() {
            (0, 0)
        } else {
            self.viewport
        }
    }

    pub(super) fn target_size(&mut self, exact: (u32, u32)) -> (u32, u32) {
        let frame = self.frame;
        if let Some(known) = self.sized.iter_mut().find(|known| known.exact == exact) {
            known.uses += (known.last < frame) as u32;
            known.last = frame;
            let target = known.target;
            if known.uses <= SETTLED_USES {
                return target;
            }
            known.target = exact;
            known.changed = false;
            let in_use = |known: &SizedTarget| {
                known.target == target && known.used_within(POOL_IDLE_FRAMES, frame)
            };
            if !self.sized.iter().any(in_use) {
                self.drop_spares(target);
            }
            return exact;
        }
        let mut changed = false;
        let mut keeps_changing = false;
        for known in &self.sized {
            if known.last < frame
                && known.used_within(POOL_IDLE_FRAMES + 1, frame)
                && crate::budget::changed_slightly(known.exact, exact)
            {
                changed = true;
                keeps_changing |= known.changed;
            }
        }
        let window = self.steady_window();
        let shared = (
            crate::budget::changing_target_side(exact.0, window.0),
            crate::budget::changing_target_side(exact.1, window.1),
        );
        let target = if keeps_changing && dimensions(shared.0, shared.1).is_ok() {
            self.drop_left_targets(exact, shared);
            shared
        } else {
            exact
        };
        self.sized.push(SizedTarget {
            exact,
            target,
            uses: 1,
            last: frame,
            changed,
        });
        target
    }

    fn drop_left_targets(&mut self, exact: (u32, u32), target: (u32, u32)) {
        let frame = self.frame;
        let recent = |last: u64| last + 1 >= frame;
        let beside = self.large_sizes.get(&target).is_some_and(|(_, last)| recent(*last));
        for index in 0..self.sized.len() {
            let known = &self.sized[index];
            let left = known.target != target
                && known.last < frame
                && crate::budget::changed_slightly(known.exact, exact)
                && self
                    .large_sizes
                    .get(&known.target)
                    .is_some_and(|(_, last)| !beside || !recent(*last));
            if left {
                self.drop_spares(known.target);
            }
        }
    }

    fn drop_spares(&mut self, size: (u32, u32)) {
        if let Some(spares) = self.pool.remove(&size) {
            let freed = spares.len() * texture_bytes(size);
            self.pool_bytes = self.pool_bytes.saturating_sub(freed);
        }
    }

    pub(super) fn take(&mut self, size: (u32, u32)) -> Option<GpuTexture> {
        self.take_target(size, false).flatten()
    }

    pub(super) fn next_lookup(&mut self) -> u32 {
        self.lookups += 1;
        self.lookups
    }

    pub(super) fn take_replaced(&mut self, size: (u32, u32), order: u32) -> Option<GpuTexture> {
        if order == 0 || !is_large(size) {
            return None;
        }
        let (_, layer) = self
            .layers
            .extract_if(|_, layer| {
                layer.order == order && layer.size == size && layer.mask.is_none() && !layer.usage.used
            })
            .next()?;
        self.layer_bytes -= Self::layer_size(&layer);
        self.drop_spares(size);
        Some(layer.content)
    }

    pub(super) fn make_way(&mut self, size: (u32, u32)) {
        let needed = if is_large(size) { texture_bytes(size) } else { 0 };
        let lengths = self.page_lengths();
        let mut freed = 0;
        while freed < needed {
            let largest = self
                .pool
                .keys()
                .copied()
                .filter(|page| is_scratch_page(*page, lengths) && texture_bytes(*page) >= crate::budget::scratch_page_bytes(PAGE / 2))
                .max_by_key(|page| texture_bytes(*page));
            let Some(page) = largest else { return };
            let spares = self.pool.get_mut(&page).map_or(0, |spares| {
                spares.pop();
                spares.len()
            });
            if spares == 0 {
                self.pool.remove(&page);
            }
            freed += texture_bytes(page);
            self.pool_bytes = self.pool_bytes.saturating_sub(texture_bytes(page));
        }
    }

    fn take_target(&mut self, size: (u32, u32), defer: bool) -> Option<Option<GpuTexture>> {
        if size.0.max(size.1) > PAGE {
            self.large_sizes.entry(size).or_insert((self.frame, self.frame)).1 = self.frame;
        }
        let texture = crate::budget::take_target(self.pool.get_mut(&size)?, defer)?;
        self.pool_bytes -= texture_bytes(size);
        Some(texture)
    }

    /// Whether an uncached layer was also drawn in the previous frame, in
    /// which case it is worth a texture of its own.
    pub(super) fn lookup_layer_stable(&mut self) -> bool {
        let frame = self.frame;
        let digest = digest_key(self.lookup_key.as_slice());
        if let Some((first, last)) = self.layer_seen.get_mut(&digest) {
            *last = frame;
            return *first < frame;
        }
        self.layer_seen.insert(digest, (frame, frame));
        false
    }

    /// Reserves a rectangle in this frame's scratch pages, or None if it is
    /// larger than a page.
    pub(super) fn slot(
        &mut self,
        renderer: &mut MetalRenderer,
        level: u32,
        w: u32,
        h: u32,
    ) -> Result<Option<(usize, u32, u32)>> {
        let tall = crate::budget::is_tall(crate::budget::padded(w), crate::budget::padded(h));
        let (w, h) = if tall { (h, w) } else { (w, h) };
        let padded_height = crate::budget::padded(h);
        if crate::budget::padded(w) > PAGE || padded_height > PAGE {
            return Ok(None);
        }
        let window_length = self.page_lengths()[tall as usize];
        let long = crate::budget::padded(w) > window_length;
        let length = if long { PAGE } else { window_length };
        let kind = page_kind(tall, long);
        let depth = level as usize;
        if depth >= self.levels.len() {
            self.levels.resize_with(depth + 1, Default::default);
        }
        for index in self.levels[depth][kind].recent.into_iter().flatten() {
            let page = &mut self.pages[index];
            let Some((x, y)) = page.alloc(w, h) else {
                continue;
            };
            if !page.written {
                return self.place(renderer, index, (x, y), w, h).map(Some);
            }
            if let Some(owner) = page.owner {
                let needed = page.shelf.needed;
                self.pages[owner].shelf.needed = self.pages[owner].shelf.needed.max(needed);
            }
            return Ok(Some((index, x, y)));
        }
        let needed = crate::budget::scratch_page_height(padded_height);
        let owner = depth
            .checked_sub(2)
            .and_then(|source| self.levels[source][kind].take(needed))
            .map(|index| self.pages[index].owner.unwrap_or(index));
        let (height, texture) = if let Some(index) = owner {
            let page = &self.pages[index];
            (page.height, page.texture.clone())
        } else {
            let defer = self.levels[depth][kind].has_gap(w, h);
            crate::budget::scratch_reuse_heights(needed)
                .find_map(|height| Some((height, self.take_target(page_size(length, height, tall), defer)?)))
                .unwrap_or((needed, None))
        };
        let mut page = Page {
            written: false,
            level,
            tall,
            long,
            length,
            height,
            owner,
            texture,
            scene: self.spare_scenes.pop().unwrap_or_default(),
            shelf: crate::budget::ScratchShelf::new(length),
        };
        let at = page.alloc(w, h).context("scratch page overflow")?;
        let shelves = &mut self.levels[depth][kind];
        if let Some(index) = shelves.recent[1] {
            let older = &self.pages[index];
            if older.written
                && crate::budget::scratch_page_height(older.shelf.needed) == older.height
            {
                shelves.remember(index, older.height, &older.shelf);
            }
        }
        let index = self.pages.len();
        shelves.add(index, height);
        self.pages.push(page);
        self.place(renderer, index, at, w, h).map(Some)
    }

    fn place(
        &mut self,
        renderer: &mut MetalRenderer,
        index: usize,
        (x, y): (u32, u32),
        w: u32,
        h: u32,
    ) -> Result<(usize, u32, u32)> {
        let page = &self.pages[index];
        let depth = page.level as usize;
        let kind = page_kind(page.tall, page.long);
        let owner = page.owner.unwrap_or(index);
        if owner != index {
            let needed = page.shelf.needed;
            self.pages[owner].shelf.needed = self.pages[owner].shelf.needed.max(needed);
        }
        if self.pages[index].texture.is_some() {
            self.pages[index].written = true;
            return Ok((index, x, y));
        }
        if self.pages[owner].texture.is_none() {
            let level = &mut self.levels[depth][kind];
            if let Some(older) = level.take_gap(w, h) {
                let page = &mut self.pages[older];
                let (left, top) = page.alloc(w, h).context("scratch gap overflow")?;
                level.remember(older, page.height, &page.shelf);
                return Ok((older, left, top));
            }
            let page = &mut self.pages[owner];
            self.targets += 1;
            let (width, height) = page.size();
            page.texture = Some(renderer.new_scene_texture(dimensions(width, height)?)?);
        }
        if owner != index {
            self.pages[index].texture = self.pages[owner].texture.clone();
        }
        self.pages[index].written = true;
        Ok((index, x, y))
    }

    pub(super) fn layer_for_lookup(
        &mut self,
        exact: Option<(u32, u32)>,
        bounds: [f32; 4],
        isolated: bool,
        order: u32,
    ) -> Option<&Layer> {
        let layer = self.layers.get_mut(self.lookup_key.as_slice())?;
        if let Some(exact) = exact
            && layer.rounded
            && self.frame - layer.first > STILL_FRAMES
        {
            keep_exact(&mut self.sized, exact, self.frame);
            return None;
        }
        layer.order = order;
        layer
            .usage
            .draw(bounds, isolated, &mut self.gradient_damage);
        Some(layer)
    }

    pub(super) fn store_transient_layer(
        &mut self,
        size: (u32, u32),
        content: GpuTexture,
        mask: Option<GpuTexture>,
    ) {
        self.transient.push(Layer {
            content,
            mask,
            size,
            rounded: false,
            first: self.frame,
            order: 0,
            usage: FrameUse::new(false),
        });
    }

    /// Keeps a layer for later frames if it fits the budget, and otherwise
    /// until the end of this frame.
    pub(super) fn store_layer(
        &mut self,
        key: Vec<u8>,
        size: (u32, u32),
        rounded: bool,
        content: GpuTexture,
        mask: Option<GpuTexture>,
        has_gradient: bool,
        order: u32,
    ) {
        let layer = Layer {
            content,
            mask,
            size,
            rounded,
            first: self.frame,
            order,
            usage: FrameUse::new(has_gradient),
        };
        let bytes = Self::layer_size(&layer);
        if self.layer_bytes + bytes > self.layer_budget() {
            self.transient.push(layer);
            return;
        }
        self.layer_bytes += bytes;
        if let Some(old) = self.layers.insert(key, layer) {
            self.layer_bytes -= Self::layer_size(&old);
            if !old.rounded {
                self.transient.push(old);
            }
        }
    }

    /// Returns the outline of a path that casts a shadow, found again only when
    /// its commands, style, transform or blur change.
    pub(super) fn outline(
        &mut self,
        item: &Record,
        m: Transform,
        sigma: f32,
        find: impl FnOnce() -> slice::Outline,
    ) -> Rc<slice::Outline> {
        let key = &mut self.outline_key;
        key.clear();
        for v in [m.sx, m.ky, m.kx, m.sy, m.tx, m.ty, sigma] {
            key.extend(v.to_le_bytes());
        }
        key.extend_from_slice(&item.p[16..]);
        key.extend_from_slice(item.path.map_or(&[], |commands| commands));
        if let Some((outline, used)) = self.outlines.get_mut(key.as_slice()) {
            *used = true;
            return outline.clone();
        }
        let outline = Rc::new(find());
        if self.outlines.len() < OUTLINE_LIMIT {
            self.outlines.insert(key.clone(), (outline.clone(), true));
        }
        outline
    }

    /// Returns the tiles of a path, built again only when its commands,
    /// style, transform or clip change.
    #[cfg(has_paths)]
    pub(super) fn path(&mut self, item: &Record, state: State) -> Result<Option<gpui::PaintedPath>> {
        let commands = item.path.unwrap();
        let m = state.matrix;
        let affine = [m.sx, m.ky, m.kx, m.sy, m.tx, m.ty];
        let mask = state.mask();
        let key = &mut self.path_key;
        key.clear();
        key.extend((Rc::as_ptr(commands) as *const u8 as usize).to_le_bytes());
        key.extend((commands.len() as u64).to_le_bytes());
        let clip = mask.bounds;
        for v in affine.into_iter().chain([
            clip.origin.x.0,
            clip.origin.y.0,
            clip.size.width.0,
            clip.size.height.0,
        ]) {
            key.extend(v.to_le_bytes());
        }
        key.extend_from_slice(&item.p[16..]);
        if let Some((_, path, used)) = self.paths.get_mut(key.as_slice()) {
            *used = true;
            return Ok(path.clone());
        }
        let key = key.clone();
        let style = &item.p[16..];
        let path = self
            .shape(commands, style, affine)?
            .map(|shape| crate::paths::paint(shape, word(style, 4), mask));
        self.paths
            .insert(key, (commands.clone(), path.clone(), true));
        Ok(path)
    }

    #[cfg(has_paths)]
    fn shape(
        &mut self,
        commands: &Rc<[u8]>,
        style: &[u8],
        affine: [f32; 6],
    ) -> Result<Option<gpui::Path>> {
        if let Some((last_affine, last_style, last_commands, shape)) = &self.last_shape
            && last_affine.map(f32::to_bits) == affine.map(f32::to_bits)
            && (&last_style[..4], &last_style[8..]) == (&style[..4], &style[8..])
            && **last_commands == **commands
        {
            return Ok(shape.clone());
        }
        let (_, mut last_style, _, _) = self.last_shape.take().unwrap_or_default();
        last_style.clear();
        last_style.extend_from_slice(style);
        // The cut of a trimmed stroke usually changes in every frame.
        let whole = (word(style, 28), word(style, 32)) == (0, 1f32.to_bits());
        let outline = if word(style, 0) == 1 && whole {
            self.stroke(commands, style, affine)
        } else {
            crate::paths::outline(commands, style, affine, &mut self.trimmed)
        };
        let shape = outline
            .and_then(|outline| match outline {
                Some(outline) => crate::paths::shape(outline, affine).map(Some),
                None => Some(None),
            })
            .context("path paint failed")?;
        self.last_shape = Some((affine, last_style, commands.clone(), shape.clone()));
        Ok(shape)
    }

    /// Returns the outline of a stroke, made again only when its commands,
    /// style or scale change. Moving, clipping or coloring a stroke keeps it.
    #[cfg(has_paths)]
    fn stroke(
        &mut self,
        commands: &Rc<[u8]>,
        style: &[u8],
        affine: [f32; 6],
    ) -> Option<Option<crate::paths::Outline>> {
        let key = &mut self.path_key;
        key.clear();
        key.extend((Rc::as_ptr(commands) as *const u8 as usize).to_le_bytes());
        key.extend((commands.len() as u64).to_le_bytes());
        key.extend(crate::paths::stroke_scale(affine).to_le_bytes());
        key.extend_from_slice(&style[8..]);
        if let Some((_, outline, used)) = self.strokes.get_mut(key.as_slice()) {
            *used = true;
            return Some(Some(outline.clone()));
        }
        let outline = crate::paths::outline(commands, style, affine, &mut self.trimmed)?;
        if let Some(outline) = &outline
            && self.strokes.len() < PATH_LIMIT
        {
            self.strokes
                .insert(key.clone(), (commands.clone(), outline.clone(), true));
        }
        Some(outline)
    }

    /// Returns a cached bitmap for a gradient that has kept its parameters
    /// since the previous frame, rasterizing it within this frame's budget.
    /// Changing gradients return None and are drawn by a shader instead.
    #[cfg(has_effects)]
    pub(super) fn gradient(
        &mut self,
        renderer: &MetalRenderer,
        item: &Record,
        (w, h): (u32, u32),
        force: bool,
        isolated: bool,
        bounds: [f32; 4],
    ) -> Result<Option<AtlasTile>> {
        // Only the output resolution and normalized gradient affect the bitmap.
        // Bounds and corner radii are applied by the sprite shader.
        let key = &mut self.gradient_key;
        key.clear();
        for value in [item.op, w, h] {
            key.extend(value.to_le_bytes());
        }
        key.extend_from_slice(&item.p[32..]);
        let pixels = w as usize * h as usize;
        if let Some((tex, _, usage)) = self.tiles.get_mut(key.as_slice()) {
            usage.draw(bounds, isolated, &mut self.gradient_damage);
            return Ok(Some(tex.tile));
        }
        let frame = self.frame;
        let digest = digest_key(key.as_slice());
        let stable = self
            .fresh
            .get(&digest)
            .is_some_and(|(first, _)| *first < frame);
        if !force && !(stable && pixels <= MAX_GRADIENT_PIXELS && pixels <= self.raster_budget) {
            if isolated && pixels <= MAX_GRADIENT_PIXELS {
                self.gradient_damage.push(bounds);
            }
            match self.fresh.get_mut(&digest) {
                Some((_, last)) => *last = frame,
                None => {
                    self.fresh.insert(digest, (frame, frame));
                }
            }
            return Ok(None);
        }
        if dimensions(w, h).is_err() || pixels > crate::effects::MAX_PIXELS {
            return Ok(None);
        }
        self.raster_budget = self.raster_budget.saturating_sub(pixels);
        self.fresh.remove(&digest);
        if stable {
            self.gradient_damage.push(bounds);
        }
        let data = crate::effects::gradient(item.op, item.p, w, h).context("gradient failed")?;
        let tex = Texture::bgra(renderer, w, h, w as usize * 4, &data)?;
        let tile = tex.tile;
        let bytes = texture_bytes((w, h));
        if let Some((_, old_bytes, _)) = self.tiles.insert(key.clone(), (tex, bytes, FrameUse::new(stable))) {
            self.tile_bytes = self.tile_bytes.saturating_sub(old_bytes);
        }
        self.tile_bytes += bytes;
        Ok(Some(tile))
    }
}

pub(super) fn write_key<'a>(
    out: &mut Vec<u8>,
    items: impl Iterator<Item = Record<'a>>,
    parameters: &[f32],
) {
    write_records_key(out, 0, items, parameters, true);
}

pub(super) fn write_source_key<'a>(
    out: &mut Vec<u8>,
    items: impl Iterator<Item = Record<'a>>,
    scale: f32,
    source: Rect,
) {
    write_records_key(
        out,
        0,
        items,
        &[
            scale,
            source.left().0,
            source.top().0,
            source.size.width.0,
            source.size.height.0,
        ],
        false,
    );
}

pub(super) fn write_shadow_key<'a>(
    out: &mut Vec<u8>,
    items: impl Iterator<Item = Record<'a>>,
    scale: f32,
    sigma: f32,
    source: Rect,
) {
    write_records_key(
        out,
        1,
        items,
        &[
            scale,
            source.left().0,
            source.top().0,
            source.size.width.0,
            source.size.height.0,
        ],
        false,
    );
    out.extend_from_slice(&sigma.to_le_bytes());
}

pub(super) fn write_slices_key(out: &mut Vec<u8>, path: &[u8], sigma: f32, area: Rect) {
    out.clear();
    out.push(2);
    for v in [
        sigma,
        area.left().0,
        area.top().0,
        area.size.width.0,
        area.size.height.0,
    ] {
        out.extend_from_slice(&v.to_le_bytes());
    }
    out.extend_from_slice(path);
}

fn write_records_key<'a>(
    out: &mut Vec<u8>,
    tag: u8,
    items: impl Iterator<Item = Record<'a>>,
    parameters: &[f32],
    skip_outer_alpha: bool,
) {
    out.clear();
    let needed = 1 + parameters.len() * 4 + items.size_hint().0 * 8;
    out.reserve(needed);
    out.push(tag);
    for v in parameters {
        out.extend_from_slice(&v.to_le_bytes());
    }
    for (i, item) in items.enumerate() {
        let op = item.op | (item.curve as u32) << 16;
        if skip_outer_alpha && i == 0 && matches!(item.op, 9 | 72) {
            out.extend_from_slice(&op.to_le_bytes());
            continue;
        }
        let header = u64::from(op) | (item.p.len() as u64) << 32;
        out.extend_from_slice(&header.to_le_bytes());
        out.extend_from_slice(item.p);
    }
}

#[cfg(test)]
pub(super) fn key(items: &[Record], parameters: &[f32]) -> Vec<u8> {
    let mut out = Vec::new();
    write_key(&mut out, items.iter().copied(), parameters);
    out
}

#[cfg(test)]
pub(super) fn source_key(items: &[Record], scale: f32, source: Rect) -> Vec<u8> {
    let mut out = Vec::new();
    write_source_key(&mut out, items.iter().copied(), scale, source);
    out
}

#[cfg(test)]
pub(super) fn shadow_key(items: &[Record], scale: f32, sigma: f32, source: Rect) -> Vec<u8> {
    let mut out = Vec::new();
    write_shadow_key(&mut out, items.iter().copied(), scale, sigma, source);
    out
}

#[cfg(test)]
pub(super) fn slices_key(path: &[u8], sigma: f32, area: Rect) -> Vec<u8> {
    let mut out = Vec::new();
    write_slices_key(&mut out, path, sigma, area);
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::v2::list::Content;

    #[test]
    fn write_keys_match_owned_keys_and_reuse_buffer() {
        let alpha_params = 0.5f32.to_le_bytes();
        let quad_params = [1u8, 2, 3, 4, 5, 6, 7, 8];
        let items = [
            Record {
                curve: CornerCurve::Continuous,
                ..Record::leaf(9, &alpha_params)
            },
            Record::leaf(3, &quad_params),
        ];
        let blend_items = [
            Record::leaf(72, &alpha_params),
            Record::leaf(3, &quad_params),
        ];
        let params = [2.0, 1.0, -3.5, 40.0, 50.0];
        let area = rect(4.0, 8.0, 64.0, 32.0);
        let path_bytes = [9u8, 8, 7, 6, 5];

        let mut buf = vec![0xff; 128];
        write_key(&mut buf, items.iter().copied(), &params);
        assert_eq!(buf, key(&items, &params));
        assert_eq!(buf[0], 0);

        write_key(&mut buf, blend_items.iter().copied(), &params);
        assert_eq!(buf, key(&blend_items, &params));

        write_source_key(&mut buf, items.iter().copied(), 2.0, area);
        assert_eq!(buf, source_key(&items, 2.0, area));
        assert_ne!(buf, key(&items, &[2.0, 4.0, 8.0, 64.0, 32.0]));

        write_shadow_key(&mut buf, items.iter().copied(), 2.0, 3.25, area);
        assert_eq!(buf, shadow_key(&items, 2.0, 3.25, area));
        assert_eq!(buf[0], 1);

        write_slices_key(&mut buf, &path_bytes, 1.5, area);
        assert_eq!(buf, slices_key(&path_bytes, 1.5, area));
        assert_eq!(buf[0], 2);
    }

    #[test]
    fn an_outline_is_found_once_while_it_is_drawn() {
        let mut cache = Cache::default();
        let (style, faded) = ([7u8; 40], [8u8; 40]);
        let [commands, copied, longer]: [Rc<[u8]>; 3] = [56, 56, 84].map(|size| vec![1; size].into());
        let item = |p, path| Record {
            path: Some(path),
            ..Record::leaf(6, p)
        };
        let scale = Transform::from_scale;
        let mut found = 0;
        let mut look = |cache: &mut Cache, item: Record, m: Transform, sigma: f32| {
            cache.outline(&item, m, sigma, || {
                found += 1;
                slice::Outline {
                    bounds: rect(found as f32, 0., 1., 1.),
                    slices: None,
                }
            });
            found
        };
        assert_eq!(look(&mut cache, item(&style, &commands), scale(2., 2.), 8.), 1);
        assert_eq!(look(&mut cache, item(&style, &copied), scale(2., 2.), 8.), 1);
        assert_eq!(look(&mut cache, item(&style, &commands), scale(1., 1.), 8.), 2);
        assert_eq!(look(&mut cache, item(&style, &commands), scale(2., 2.), 9.), 3);
        assert_eq!(look(&mut cache, item(&faded, &commands), scale(2., 2.), 8.), 4);
        assert_eq!(look(&mut cache, item(&style, &longer), scale(2., 2.), 8.), 5);
        cache.finish();
        assert_eq!(look(&mut cache, item(&style, &commands), scale(2., 2.), 8.), 5);
        cache.finish();
        assert_eq!(cache.outlines.len(), 1);
        cache.finish();
        assert_eq!(look(&mut cache, item(&style, &commands), scale(2., 2.), 8.), 6);
    }

    #[test]
    #[cfg(has_paths)]
    fn a_stroke_is_outlined_once_while_it_moves() {
        let bars = |count: u32| -> Rc<[u8]> {
            let bar = |i: u32| {
                let (x, half) = (2. + i as f32 * 3.4, 1. + (i * 7 % 11) as f32);
                [(0u32, 12. - half), (1, 12. + half)]
                    .map(|(verb, y)| [verb, x.to_bits(), y.to_bits(), 0, 0, 0, 0])
            };
            (0..count)
                .flat_map(bar)
                .flatten()
                .flat_map(u32::to_le_bytes)
                .collect()
        };
        let draw = |cache: &mut Cache,
                    commands: &Rc<[u8]>,
                    [x, y, scale, right]: [f32; 4],
                    color: u32,
                    width: f32,
                    to: f32| {
            let mut style = [0; 60];
            for (at, value) in [
                (16, 1),
                (20, color),
                (24, width.to_bits()),
                (28, 1),
                (40, 10f32.to_bits()),
                (48, to.to_bits()),
            ] {
                style[at..at + 4].copy_from_slice(&value.to_le_bytes());
            }
            let item = Record {
                path: Some(commands),
                ..Record::leaf(6, &style)
            };
            let state = State {
                matrix: Transform::from_row(scale, 0., 0., scale, x, y),
                clip: rect(0., 0., right, 300.),
                alpha: 1.,
                rounded: None,
            };
            cache.path(&item, state).unwrap().unwrap()
        };
        let fresh = |commands: &Rc<[u8]>, place, color, width, to| {
            draw(&mut Cache::default(), commands, place, color, width, to)
        };
        let mut cache = Cache::default();
        let wave = bars(60);
        for step in 0..12 {
            let place = [
                10.3 + step as f32 * 0.37,
                90.1 - step as f32 * 7.25,
                2.,
                500.,
            ];
            let played = [place[0], place[1], 2., 40.5 + step as f32 * 9.];
            for (place, color) in [(place, 0xff0000ff), (played, 0x00ff0080)] {
                assert_eq!(
                    draw(&mut cache, &wave, place, color, 2., 1.),
                    fresh(&wave, place, color, 2., 1.)
                );
            }
            assert_eq!(cache.strokes.len(), 1);
            cache.finish();
        }

        // The kept outline is what a moved stroke paints.
        let place = [33.3, 44.4, 2., 500.];
        let mut wide = Cache::default();
        draw(&mut wide, &wave, place, 0xff0000ff, 4., 1.);
        cache.strokes.values_mut().next().unwrap().1 = wide.strokes.into_values().next().unwrap().1;
        assert_eq!(
            draw(&mut cache, &wave, place, 0xff0000ff, 2., 1.),
            fresh(&wave, place, 0xff0000ff, 4., 1.)
        );

        // Another width, scale or path has its own outline, and a cut has none.
        let larger = [33.3, 44.4, 2.5, 500.];
        let other = bars(59);
        for (commands, place, width, to, kept) in [
            (&wave, place, 3., 1., 2),
            (&wave, larger, 2., 1., 3),
            (&other, place, 2., 1., 4),
            (&wave, place, 2., 0.4, 4),
        ] {
            assert_eq!(
                draw(&mut cache, commands, place, 0xff0000ff, width, to),
                fresh(commands, place, 0xff0000ff, width, to)
            );
            assert_eq!(cache.strokes.len(), kept);
        }
        cache.finish();
        cache.finish();
        assert!(cache.strokes.is_empty() && cache.paths.is_empty());
    }

    #[test]
    #[cfg(has_paths)]
    fn a_copy_of_a_path_in_another_color_or_clip_shares_its_shape() {
        let bars = |count: u32| -> Rc<[u8]> {
            let bar = |i: u32| {
                let (x, half) = (2. + i as f32 * 3.4, 1. + (i * 7 % 11) as f32);
                [
                    (0u32, x, 12. - half),
                    (1, x + 1.5, 12. - half),
                    (1, x + 1.5, 12. + half),
                    (1, x, 12. + half),
                    (4, 0., 0.),
                ]
                .map(|(verb, x, y)| [verb, x.to_bits(), y.to_bits(), 0, 0, 0, 0])
            };
            (0..count)
                .flat_map(bar)
                .flatten()
                .flat_map(u32::to_le_bytes)
                .collect()
        };
        let draw = |cache: &mut Cache,
                    commands: &Rc<[u8]>,
                    [x, y, right]: [f32; 3],
                    [paint, color]: [u32; 2],
                    width: f32| {
            let mut style = [0; 60];
            for (at, value) in [
                (16, paint),
                (20, color),
                (24, width.to_bits()),
                (28, 1),
                (40, 10f32.to_bits()),
                (48, 1f32.to_bits()),
            ] {
                style[at..at + 4].copy_from_slice(&value.to_le_bytes());
            }
            let item = Record {
                path: Some(commands),
                ..Record::leaf(6, &style)
            };
            let state = State {
                matrix: Transform::from_row(2., 0., 0., 2., x, y),
                clip: rect(0., 0., right, 300.),
                alpha: 1.,
                rounded: None,
            };
            cache.path(&item, state).unwrap().unwrap()
        };
        let fresh = |commands: &Rc<[u8]>, place, paint, width| {
            draw(&mut Cache::default(), commands, place, paint, width)
        };
        let mut cache = Cache::default();
        let wave = bars(60);
        let copy: Rc<[u8]> = wave.to_vec().into();
        let (unplayed, played) = ([1, 0xff0000ff], [1, 0x00ff0080]);
        for step in 0..12 {
            let place = [10.3 + step as f32 * 0.37, 90.1 - step as f32 * 7.25, 500.];
            let cut = [place[0], place[1], 40.5 + step as f32 * 9.];
            let whole = draw(&mut cache, &wave, place, unplayed, 2.);
            let colored = draw(&mut cache, &copy, place, played, 2.);
            let clipped = draw(&mut cache, &copy, cut, played, 2.);
            assert_eq!(whole.tiles().as_ptr(), colored.tiles().as_ptr());
            assert_eq!(whole, fresh(&wave, place, unplayed, 2.));
            assert_eq!(colored, fresh(&copy, place, played, 2.));
            assert_eq!(clipped, fresh(&copy, cut, played, 2.));
            cache.finish();
            assert!(cache.last_shape.is_none());
        }

        let base = [33.3, 44.4, 500.];
        let other = bars(59);
        for (commands, place, paint, width) in [
            (&copy, [33.3, 44.9, 500.], unplayed, 2.),
            (&copy, base, unplayed, 3.),
            (&copy, base, [0, 0xff0000ff], 2.),
            (&other, base, unplayed, 2.),
        ] {
            let mut cache = Cache::default();
            draw(&mut cache, &wave, base, unplayed, 2.);
            assert_eq!(
                draw(&mut cache, commands, place, paint, width),
                fresh(commands, place, paint, width)
            );
        }
    }

    #[test]
    fn list_keys_use_local_offsets_and_match_inline_records() {
        let mut list = List::default();
        let opacity = 0.25f32.to_le_bytes();
        let mut quad = [0u8; 76];
        quad[72..].copy_from_slice(&1u32.to_le_bytes());
        list.push(9, &[0; 12], None, Content::Plain).unwrap();
        let mut alpha = [0u8; 12];
        alpha[8..].copy_from_slice(&opacity);
        list.push(9, &alpha, None, Content::Plain).unwrap();
        list.push(3, &quad, Some(CornerCurve::Continuous), Content::Plain).unwrap();
        list.push(10, &[0; 8], None, Content::Plain).unwrap();
        let items = Records::List(&list);
        let expected = [
            Record::leaf(9, &opacity),
            Record { curve: CornerCurve::Continuous, ..Record::leaf(3, &quad[8..72]) },
            Record::leaf(10, &[]),
        ];
        let source = rect(4., 8., 64., 32.);
        let mut out = Vec::new();
        write_key(&mut out, items.iter(1..4), &[2.]);
        assert_eq!(out, key(&expected, &[2.]));
        write_source_key(&mut out, items.iter(1..4), 2., source);
        assert_eq!(out, source_key(&expected, 2., source));
        write_shadow_key(&mut out, items.iter(1..4), 2., 1.5, source);
        assert_eq!(out, shadow_key(&expected, 2., 1.5, source));
    }

    #[test]
    fn lookup_key_stability_and_cloned_parent_isolation() {
        let mut cache = Cache::default();
        let parent = [Record::leaf(3, &[1, 2, 3, 4])];
        let child = [Record::leaf(3, &[5, 6, 7, 8])];
        let area = rect(0.0, 0.0, 20.0, 20.0);

        cache.frame = 1;
        write_source_key(&mut cache.lookup_key, parent.iter().copied(), 1.0, area);
        assert!(!cache.lookup_layer_stable());
        assert!(!cache.lookup_layer_stable());

        let owned_parent = cache.lookup_key.clone();
        write_source_key(&mut cache.lookup_key, child.iter().copied(), 1.0, area);
        assert_ne!(owned_parent, cache.lookup_key);
        assert_eq!(owned_parent, source_key(&parent, 1.0, area));
        assert!(!cache.lookup_layer_stable());

        cache.frame = 2;
        write_source_key(&mut cache.lookup_key, parent.iter().copied(), 1.0, area);
        assert!(cache.lookup_layer_stable());
    }

    #[test]
    fn digest_key_distinguishes_tags_lengths_and_bytes() {
        let base = b"\x00abcdefg";
        let same = b"\x00abcdefg";
        let diff_tag = b"\x01abcdefg";
        let diff_len = b"\x00abcdefgh";
        let diff_byte = b"\x00abcdeff";
        assert_eq!(digest_key(base), digest_key(same));
        assert_ne!(digest_key(base), digest_key(diff_tag));
        assert_ne!(digest_key(base), digest_key(diff_len));
        assert_ne!(digest_key(base), digest_key(diff_byte));
    }

    #[test]
    fn digest_key_sees_every_byte_of_a_long_key_and_the_order_of_its_words() {
        let key: Vec<u8> = (0..107).collect();
        let mut seen = std::collections::HashSet::from([digest_key(&key)]);
        for i in 0..key.len() {
            let mut changed = key.clone();
            changed[i] ^= 0x80;
            assert!(seen.insert(digest_key(&changed)), "byte {i}");
        }
        for i in (8..key.len() - 10).step_by(8) {
            let mut moved = key.clone();
            moved[..i + 8].rotate_right(8);
            assert!(seen.insert(digest_key(&moved)), "word {i}");
        }
    }

    #[test]
    fn lookup_layer_stable_tracks_multiple_keys_across_frames() {
        let mut cache = Cache::default();
        let k1 = [Record::leaf(3, &[1, 0, 0, 0])];
        let k2 = [Record::leaf(3, &[2, 0, 0, 0])];
        let k3 = [Record::leaf(3, &[3, 0, 0, 0])];
        let area = rect(0.0, 0.0, 16.0, 16.0);

        cache.frame = 1;
        write_source_key(&mut cache.lookup_key, k1.iter().copied(), 1.0, area);
        assert!(!cache.lookup_layer_stable());
        write_source_key(&mut cache.lookup_key, k2.iter().copied(), 1.0, area);
        assert!(!cache.lookup_layer_stable());
        cache.finish();

        cache.frame = 2;
        write_source_key(&mut cache.lookup_key, k1.iter().copied(), 1.0, area);
        assert!(cache.lookup_layer_stable());
        write_source_key(&mut cache.lookup_key, k3.iter().copied(), 1.0, area);
        assert!(!cache.lookup_layer_stable());
        write_source_key(&mut cache.lookup_key, k2.iter().copied(), 1.0, area);
        assert!(cache.lookup_layer_stable());
        cache.finish();

        cache.frame = 3;
        write_source_key(&mut cache.lookup_key, k3.iter().copied(), 1.0, area);
        assert!(cache.lookup_layer_stable());
    }

    #[test]
    fn viewport_sets_scaled_budgets_and_trims_pooled_targets() {
        let mut cache = Cache::default();
        assert_eq!(cache.layer_budget(), crate::budget::MAX_LAYER_BUDGET);
        assert_eq!(cache.pool_budget(), crate::budget::MAX_POOL_BUDGET);

        cache.set_viewport(5120, 2880);
        assert_eq!(cache.layer_budget(), crate::budget::layer_budget(5120, 2880));
        assert_eq!(cache.pool_budget(), crate::budget::pool_budget(5120, 2880));

        let full = (PAGE, PAGE);
        let short = (PAGE, crate::budget::SHORT_PAGE_HEIGHT);
        let full_bytes = texture_bytes(full);
        let short_bytes = texture_bytes(short);
        cache.frame = 1;
        cache.return_target(short, None, false);
        for frame in 2..=5 {
            cache.frame = frame;
            cache.return_target(full, None, false);
        }
        assert_eq!(cache.pool_bytes, short_bytes + 4 * full_bytes);

        cache.set_viewport(1520, 2720);
        assert_eq!(cache.layer_budget(), crate::budget::layer_budget(1520, 2720));
        assert_eq!(cache.pool_budget(), crate::budget::MIN_POOL_BUDGET);
        assert_eq!(cache.pool_bytes, 3 * full_bytes);
        assert!(!cache.pool.contains_key(&short));
        let remaining = cache.pool.get(&full).unwrap();
        assert_eq!(remaining.iter().map(|entry| entry.1).collect::<Vec<_>>(), [3, 4, 5]);
        assert_eq!(crate::budget::deferred_count(remaining), 3);
        assert_eq!(cache.target_bytes(), (0, 0));

        cache.set_viewport(0, 0);
        assert_eq!(cache.layer_budget(), crate::budget::MIN_LAYER_BUDGET);
        assert_eq!(cache.pool_budget(), crate::budget::MIN_POOL_BUDGET);
        assert_eq!(cache.pool_bytes, 3 * full_bytes);
    }
}
