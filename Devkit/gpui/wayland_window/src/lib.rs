#![cfg(target_os = "linux")]
use raw_window_handle::{DisplayHandle, RawDisplayHandle, RawWindowHandle, WindowHandle};
use wayland_client::{
    Connection, Proxy,
    backend::{Backend, ObjectId},
    protocol::wl_surface::WlSurface,
};

pub fn connection(display: DisplayHandle<'_>) -> Option<Connection> {
    let RawDisplayHandle::Wayland(handle) = display.as_raw() else { return None };
    Some(Connection::from_backend(unsafe { Backend::from_foreign_display(handle.display.as_ptr().cast()) }))
}

pub fn surface(connection: &Connection, window: WindowHandle<'_>) -> Option<WlSurface> {
    let RawWindowHandle::Wayland(handle) = window.as_raw() else { return None };
    let id = unsafe { ObjectId::from_ptr(WlSurface::interface(), handle.surface.as_ptr().cast()) }.ok()?;
    WlSurface::from_id(connection, id).ok()
}
