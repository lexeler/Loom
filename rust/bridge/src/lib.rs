#![deny(unsafe_code)]

extern crate loom_physics_ffi as _;

mod border;
mod page;
pub use page::with_page_snapshot;
mod spelling;

use std::{
    any::Any,
    collections::HashMap,
    sync::{
        Arc, LazyLock, PoisonError, RwLock,
        atomic::{AtomicU64, Ordering},
    },
};

type Kept = HashMap<u64, Arc<dyn Any + Send + Sync>>;

static KEPT: LazyLock<RwLock<Kept>> = LazyLock::new(RwLock::default);
static LAST: AtomicU64 = AtomicU64::new(0);

const DONE: u32 = 0;
const REFUSED: u32 = 1;
const FAILED: u32 = 2;

const FAILED_ANSWER: LoomBridgeAnswer = LoomBridgeAnswer {
    id: 0,
    length: 0,
    state: FAILED,
};

#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct LoomBridgeAnswer {
    id: u64,
    length: usize,
    state: u32,
}

fn keep<T: Any + Send + Sync>(
    length: impl FnOnce(&T) -> usize,
    work: impl FnOnce() -> Option<T>,
) -> LoomBridgeAnswer {
    let Some(value) = work() else {
        return LoomBridgeAnswer {
            id: 0,
            length: 0,
            state: REFUSED,
        };
    };
    let length = length(&value);
    let id = LAST.fetch_add(1, Ordering::Relaxed) + 1;
    let mut kept = KEPT.write().unwrap_or_else(PoisonError::into_inner);
    kept.insert(id, Arc::new(value));
    LoomBridgeAnswer {
        id,
        length,
        state: DONE,
    }
}

fn bytes(work: impl FnOnce() -> Option<Vec<u8>>) -> LoomBridgeAnswer {
    keep(Vec::len, work)
}

fn find<T: Any + Send + Sync>(id: u64) -> Option<Arc<T>> {
    let kept = KEPT.read().unwrap_or_else(PoisonError::into_inner);
    kept.get(&id).cloned()?.downcast().ok()
}

fn read(bytes: &[u8], buffer: &mut [u8]) -> bool {
    let is_whole = buffer.len() == bytes.len();
    if is_whole {
        buffer.copy_from_slice(bytes);
    }
    is_whole
}

fn free(id: u64) -> bool {
    let freed = KEPT
        .write()
        .unwrap_or_else(PoisonError::into_inner)
        .remove(&id);
    freed.is_some()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_number_is_never_given_twice() {
        let made = bytes(|| Some(vec![1, 2, 3]));
        assert_eq!((made.length, made.state), (3, DONE));
        assert!(free(made.id));
        assert!(!free(made.id));
        assert_ne!(bytes(|| Some(vec![])).id, made.id);
    }

    #[test]
    fn a_refusal_keeps_nothing() {
        let refused = bytes(|| None);
        assert_eq!((refused.id, refused.length, refused.state), (0, 0, REFUSED));
        assert!(!free(0));
    }

    #[test]
    fn an_object_is_found_by_its_own_type_until_it_is_freed() {
        let made = keep(|_| 0, || Some(String::from("kept")));
        let held = find::<String>(made.id).unwrap();
        assert!(find::<Vec<u8>>(made.id).is_none());
        assert!(free(made.id));
        assert!(find::<String>(made.id).is_none());
        assert_eq!(*held, "kept");
    }
}
