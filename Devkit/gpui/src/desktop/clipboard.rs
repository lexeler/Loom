use clipboard_win::{formats, raw};
use safer_ffi::prelude::*;

fn format(kind: u32) -> Option<u32> {
    match kind {
        0 => Some(formats::CF_UNICODETEXT),
        1 => Some(raw::register_format("UniformResourceLocatorW")?.get()),
        2 => Some(formats::CF_HDROP),
        3 => Some(raw::register_format("PNG")?.get()),
        4 => Some(raw::register_format("TelegramTextPboardType")?.get()),
        5 => Some(raw::register_format("ExcludeClipboardContentFromMonitorProcessing")?.get()),
        6 => Some(formats::CF_DIB),
        _ => None,
    }
}

#[ffi_export]
pub fn loom_clipboard_size(kind: u32) -> usize {
    format(kind)
        .filter(|id| raw::is_format_avail(*id))
        .and_then(raw::size)
        .map_or(0, |n| n.get())
}

#[ffi_export]
pub fn loom_clipboard_read(kind: u32, mut bytes: c_slice::Mut<'_, u8>) -> bool {
    format(kind).is_some_and(|id| {
        !bytes.is_empty()
            && loom_clipboard_size(kind) == bytes.len()
            && raw::get(id, &mut bytes).ok() == Some(bytes.len())
    })
}

#[ffi_export]
pub fn loom_clipboard_write(kind: u32, bytes: c_slice::Ref<'_, u8>) -> bool {
    !bytes.is_empty() && format(kind).is_some_and(|id| raw::set_without_clear(id, &bytes).is_ok())
}
