use gpui::{EffectContents, EffectImage, EffectTexture};
use std::rc::Rc;

pub const MAX_ENTRIES: usize = 128;
pub const MAX_COST: u64 = 256 << 20;
pub const IDLE_COST: u64 = 32 << 20;
pub const IDLE_TICKS: u64 = 128;

pub struct Fresh {
    pub id: u64,
    pub definition: Box<[u8]>,
    pub dependencies: Box<[(usize, Rc<EffectImage>)]>,
    pub texture_bytes: u64,
    pub step_count: usize,
    pub cost: u64,
    pub image: Rc<EffectImage>,
}

pub struct CachedSteps {
    pub image: Rc<EffectImage>,
    pub definition_len: usize,
    pub texture_bytes: u64,
    pub step_count: usize,
}

struct Kept {
    fresh: Fresh,
    used: u64,
    next: u8,
}

#[derive(Default)]
pub struct Cache {
    entries: Vec<Kept>,
    heads: [u8; 32],
    cost: u64,
    tick: u64,
    decoded: Vec<Rc<EffectImage>>,
    ids: Vec<u64>,
    fresh: Vec<Fresh>,
}

impl Cache {
    pub(super) fn mix_id(id: u64) -> usize {
        let product = id.wrapping_mul(0x9e37_79b9_7f4a_7c15);
        (product ^ (product >> 32)) as usize
    }

    fn bucket(&self, id: u64) -> usize {
        Self::mix_id(id) & (self.heads.len() - 1)
    }

    fn index(&self, id: u64) -> Option<usize> {
        let mut link = self.heads[self.bucket(id)];
        while link != 0 {
            let index = usize::from(link - 1);
            let entry = &self.entries[index];
            if entry.fresh.id == id {
                return Some(index);
            }
            link = entry.next;
        }
        None
    }

    fn link(&mut self, index: usize) {
        let bucket = self.bucket(self.entries[index].fresh.id);
        self.entries[index].next = self.heads[bucket];
        self.heads[bucket] = (index + 1) as u8;
    }

    fn unlink(&mut self, index: usize) {
        let bucket = self.bucket(self.entries[index].fresh.id);
        let next = self.entries[index].next;
        let head = self.heads[bucket];
        if usize::from(head) == index + 1 {
            self.heads[bucket] = next;
        } else {
            let mut prev = usize::from(head - 1);
            while usize::from(self.entries[prev].next) != index + 1 {
                prev = usize::from(self.entries[prev].next - 1);
            }
            self.entries[prev].next = next;
        }
    }

    fn remove(&mut self, index: usize) {
        let last = self.entries.len() - 1;
        self.unlink(index);
        if index != last {
            self.unlink(last);
        }
        self.cost -= self.entries.swap_remove(index).fresh.cost;
        if index != last {
            self.link(index);
        }
    }

    pub fn find_pixels(
        &self,
        id: u64,
        texture: EffectTexture,
        pixels: &[u8],
        padding: &[u8],
    ) -> Option<Rc<EffectImage>> {
        let kept = &self.entries[self.index(id)?].fresh;
        let EffectContents::Pixels(bytes) = &kept.image.contents else {
            return None;
        };
        (kept.image.texture == texture && *kept.definition == *padding && bytes == pixels)
            .then(|| kept.image.clone())
    }

    pub fn find_cached_steps(
        &self,
        id: u64,
        remaining: &[u8],
        decoded: &[Rc<EffectImage>],
    ) -> Option<CachedSteps> {
        let kept = &self.entries[self.index(id)?].fresh;
        if !matches!(kept.image.contents, EffectContents::Steps { .. }) {
            return None;
        }
        if !remaining.starts_with(&kept.definition) {
            return None;
        }
        let same_deps = kept.dependencies.iter().all(|(slot, expected)| {
            decoded
                .get(*slot)
                .is_some_and(|actual| Rc::ptr_eq(actual, expected))
        });
        same_deps.then(|| CachedSteps {
            image: kept.image.clone(),
            definition_len: kept.definition.len(),
            texture_bytes: kept.texture_bytes,
            step_count: kept.step_count,
        })
    }

    pub fn take_scratch(&mut self) -> (Vec<Rc<EffectImage>>, Vec<u64>, Vec<Fresh>) {
        (
            std::mem::take(&mut self.decoded),
            std::mem::take(&mut self.ids),
            std::mem::take(&mut self.fresh),
        )
    }

    pub fn restore_scratch(
        &mut self,
        mut decoded: Vec<Rc<EffectImage>>,
        mut ids: Vec<u64>,
        mut fresh: Vec<Fresh>,
        max_len: usize,
    ) {
        decoded.clear();
        if decoded.capacity() > max_len {
            decoded.shrink_to(max_len);
        }
        ids.clear();
        if ids.capacity() > max_len {
            ids.shrink_to(max_len);
        }
        fresh.clear();
        if fresh.capacity() > max_len {
            fresh.shrink_to(max_len);
        }
        self.decoded = decoded;
        self.ids = ids;
        self.fresh = fresh;
    }

    pub fn commit(&mut self, used: &[u64], fresh: &mut Vec<Fresh>) {
        self.tick += 1;
        let mut pending = fresh.iter().peekable();
        for &id in used {
            if pending.next_if(|entry| entry.id == id).is_none()
                && let Some(index) = self.index(id)
            {
                self.entries[index].used = self.tick;
            }
        }
        for entry in fresh.drain(..) {
            let index = self.index(entry.id);
            if entry.cost > MAX_COST {
                if let Some(index) = index {
                    self.remove(index);
                }
                continue;
            }
            self.cost += entry.cost;
            if let Some(index) = index {
                let kept = &mut self.entries[index];
                self.cost -= kept.fresh.cost;
                kept.fresh = entry;
                kept.used = self.tick;
            } else {
                self.entries.push(Kept {
                    fresh: entry,
                    used: self.tick,
                    next: 0,
                });
                self.link(self.entries.len() - 1);
            }
        }
        let tick = self.tick;
        let mut index = 0;
        while index < self.entries.len() {
            if tick.saturating_sub(self.entries[index].used) > IDLE_TICKS {
                self.remove(index);
            } else {
                index += 1;
            }
        }
        while self.entries.len() > MAX_ENTRIES || self.cost > IDLE_COST {
            let (oldest, kept) = self
                .entries
                .iter()
                .enumerate()
                .min_by_key(|(_, kept)| kept.used)
                .unwrap();
            if kept.used == tick && self.entries.len() <= MAX_ENTRIES && self.cost <= MAX_COST {
                break;
            }
            self.remove(oldest);
        }
    }

    #[cfg(test)]
    pub fn scratch_capacities(&self) -> (usize, usize, usize) {
        (
            self.decoded.capacity(),
            self.ids.capacity(),
            self.fresh.capacity(),
        )
    }

    #[cfg(test)]
    pub fn definition_bytes(&self, id: u64) -> usize {
        self.entries[self.index(id).unwrap()].fresh.definition.len()
    }

    #[cfg(test)]
    pub fn totals(&self) -> (usize, u64) {
        (self.entries.len(), self.cost)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use gpui::{EffectFormat, EffectTexture};

    fn entry(id: u64, cost: u64) -> (Fresh, std::rc::Weak<EffectImage>) {
        let image = Rc::new(EffectImage {
            texture: EffectTexture {
                size: [4, 4],
                format: EffectFormat::Rgba8Unorm,
                mip_levels: 1,
            },
            contents: EffectContents::Pixels(vec![0; 64]),
        });
        let weak = Rc::downgrade(&image);
        (
            Fresh {
                id,
                definition: Box::new([]),
                dependencies: Box::new([]),
                texture_bytes: 64,
                step_count: 1,
                cost,
                image,
            },
            weak,
        )
    }

    #[test]
    fn evicts_idle_entries_and_releases_image_rc() {
        let mut cache = Cache::default();
        let (active, active_weak) = entry(1, 1024);
        let (stale, stale_weak) = entry(2, 1024);
        let mut fresh = vec![active, stale];
        cache.commit(&[1, 2], &mut fresh);
        assert_eq!(cache.totals(), (2, 2048));
        for _ in 0..=IDLE_TICKS {
            cache.commit(&[1], &mut fresh);
        }
        assert_eq!(cache.totals(), (1, 1024));
        assert!(active_weak.upgrade().is_some());
        assert!(stale_weak.upgrade().is_none());
    }

    #[test]
    fn idle_entries_leave_at_their_limit_and_a_frame_keeps_what_it_uses() {
        let mut cache = Cache::default();
        let chunk = 20 << 20;
        let (first, first_weak) = entry(1, chunk);
        let mut fresh = vec![first];
        cache.commit(&[1], &mut fresh);
        let (second, second_weak) = entry(2, chunk);
        fresh.push(second);
        cache.commit(&[2], &mut fresh);
        assert_eq!(cache.totals(), (1, chunk));
        assert!(first_weak.upgrade().is_none());
        assert!(second_weak.upgrade().is_some());
        assert!(IDLE_COST < 2 * chunk);
        let (third, third_weak) = entry(3, chunk);
        fresh.push(third);
        for _ in 0..3 {
            cache.commit(&[2, 3], &mut fresh);
            assert_eq!(cache.totals(), (2, 2 * chunk));
        }
        cache.commit(&[3], &mut fresh);
        assert!(second_weak.upgrade().is_none());
        assert!(third_weak.upgrade().is_some());
    }
}
