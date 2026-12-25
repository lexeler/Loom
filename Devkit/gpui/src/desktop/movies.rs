use super::audio::lock;
use loom_media::{VideoFormat, VideoTime, VideoWriter};
use safer_ffi::prelude::*;
use std::{
    collections::HashMap,
    path::Path,
    sync::{
        Arc, LazyLock, Mutex,
        atomic::{AtomicU32, Ordering},
    },
};

static LAST: AtomicU32 = AtomicU32::new(0);
static MOVIES: LazyLock<Mutex<HashMap<u32, Arc<VideoWriter>>>> = LazyLock::new(Mutex::default);

fn movie(id: u32) -> Option<Arc<VideoWriter>> {
    lock(&MOVIES).get(&id).cloned()
}

#[ffi_export]
pub fn loom_movie_open(path: char_p::Ref<'_>, width: u32, height: u32, bit_rate: u32, key_interval: u32, hevc: bool) -> u32 {
    let format = VideoFormat { width, height, bit_rate, key_interval, hevc };
    let Some(movie) = VideoWriter::open(Path::new(path.to_str()), format) else { return 0 };
    let id = LAST.fetch_add(1, Ordering::Relaxed).wrapping_add(1).max(1);
    lock(&MOVIES).insert(id, movie.into());
    id
}

#[ffi_export]
pub fn loom_movie_add(id: u32, rgba: c_slice::Ref<'_, u8>, ticks: i64, scale: i32) -> bool {
    movie(id).is_some_and(|movie| movie.add(rgba.to_vec(), VideoTime { ticks, scale }))
}

#[ffi_export]
pub fn loom_movie_finish(id: u32, ticks: i64, scale: i32) -> bool {
    movie(id).is_some_and(|movie| movie.finish(VideoTime { ticks, scale }))
}

#[ffi_export]
pub fn loom_movie_close(id: u32) {
    let movie = lock(&MOVIES).remove(&id);
    if let Some(movie) = movie {
        movie.cancel();
    }
}
