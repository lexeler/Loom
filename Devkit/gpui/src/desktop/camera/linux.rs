use super::{ACCESS, Camera, FAILED, LoomCameraFrame, REMOVED, layout, v4l};
use safer_ffi::prelude::*;
use std::{cell::RefCell, mem, time::Instant};

#[derive(Default)]
struct Pixels {
    bytes: Vec<u8>,
    ready: bool,
}

thread_local! {
    static PIXELS: RefCell<Pixels> = RefCell::default();
}

#[ffi_export]
pub fn loom_camera_read(mut bytes: c_slice::Mut<'_, u8>) -> bool {
    PIXELS.with_borrow_mut(|pixels| {
        let fits = mem::take(&mut pixels.ready) && pixels.bytes.len() == bytes.len();
        if fits {
            bytes.copy_from_slice(&pixels.bytes);
        }
        fits
    })
}

impl Camera {
    pub(super) fn present(
        self,
        layout: layout::Layout,
        pixels: &[layout::Plane<'_>],
        rotation: u32,
        bt601: bool,
        full: bool,
    ) -> bool {
        if !self.active() {
            return false;
        }
        let time = self.epoch.elapsed().as_nanos();
        let Ok(time) = i64::try_from(time) else { return false };
        let Some(bytes) = layout.pack(pixels, PIXELS.take().bytes) else {
            return false;
        };
        let info = LoomCameraFrame {
            width: layout.width as u32,
            height: layout.height as u32,
            rotation,
            bt601,
            full,
            time,
        };
        PIXELS.set(Pixels { bytes, ready: true });
        (self.frame)(self.id, info);
        PIXELS.with_borrow_mut(|pixels| pixels.ready = false);
        true
    }
}

#[ffi_export]
pub fn loom_camera_run(
    id: u32,
    node: u32,
    direct: bool,
    active: extern "C" fn(u32) -> bool,
    frame: extern "C" fn(u32, LoomCameraFrame),
) -> u32 {
    let camera = Camera {
        id,
        node,
        active,
        frame,
        epoch: Instant::now(),
    };
    if !camera.active() {
        return 0;
    }
    let result = if direct {
        v4l::run(camera).map_or_else(
            |error| match error.kind() {
                std::io::ErrorKind::PermissionDenied => ACCESS,
                std::io::ErrorKind::NotFound | std::io::ErrorKind::NotConnected => REMOVED,
                _ => FAILED,
            },
            |()| 0,
        )
    } else {
        run_portal(camera)
    };
    PIXELS.take();
    result
}

#[ffi_export]
pub fn loom_camera_pipewire() -> bool {
    cfg!(feature = "pipewire-camera")
}

#[cfg(feature = "pipewire-camera")]
fn run_portal(camera: Camera) -> u32 {
    let Some(remote) = super::super::portal::camera_remote() else {
        return ACCESS;
    };
    super::remote::stream(camera, remote).unwrap_or(FAILED)
}

#[cfg(not(feature = "pipewire-camera"))]
fn run_portal(_: Camera) -> u32 {
    FAILED
}

#[cfg(test)]
mod tests {
    use super::{layout::*, *};

    thread_local! {
        static SEEN: RefCell<Vec<(bool, Vec<u8>)>> = const { RefCell::new(Vec::new()) };
    }

    extern "C" fn active(id: u32) -> bool {
        id > 0
    }

    fn read(size: usize) -> (bool, Vec<u8>) {
        let mut bytes = vec![0; size];
        (loom_camera_read((&mut bytes[..]).into()), bytes)
    }

    extern "C" fn frame(_: u32, info: LoomCameraFrame) {
        let size = (info.width * info.height / 2 * 3) as usize;
        let reads = if info.full { vec![read(size + 1), read(size)] } else { vec![read(size), read(size)] };
        SEEN.with_borrow_mut(|seen| seen.extend(reads));
    }

    #[test]
    fn a_frame_is_read_once_and_only_while_it_is_shown() {
        let camera = |id| Camera { id, node: 0, active, frame, epoch: Instant::now() };
        let show = |id: u32, side: usize, first: u8, full: bool| {
            let bytes: Vec<u8> = (first..).take(side * side / 2 * 3).collect();
            let layout = Layout { width: side, height: side, packing: Packing::I420 };
            let shown = camera(id).present(layout, &[Plane { bytes: &bytes, pitch: side }], 0, true, full);
            assert_eq!(read(bytes.len()), (false, vec![0; bytes.len()]));
            (shown, bytes, SEEN.take())
        };
        for (side, first) in [(4, 1), (4, 50), (2, 90), (8, 120)] {
            let (shown, bytes, seen) = show(1, side, first, false);
            let empty = vec![0; bytes.len()];
            assert_eq!((shown, seen), (true, vec![(true, bytes), (false, empty)]));
        }
        let (shown, bytes, seen) = show(1, 4, 1, true);
        assert_eq!((shown, seen), (true, vec![(false, vec![0; bytes.len() + 1]), (false, vec![0; bytes.len()])]));
        assert_eq!(show(0, 4, 1, false).2, []);
        assert!(!camera(1).present(Layout { width: 3, height: 4, packing: Packing::Nv12 }, &[Plane::default()], 0, true, false));
        assert_eq!(SEEN.take(), []);
    }
}
