use super::file_name::without_variables;
use safer_ffi::prelude::*;
use std::{
    cell::Cell,
    collections::HashMap,
    env, panic,
    sync::{Mutex, MutexGuard, PoisonError},
    thread,
};
use winsafe::{
    CoCreateInstance, CoInitializeEx, EnumThreadWindows, EnumWindows, GetCurrentProcessId, GetCurrentThreadId, HWND, HrResult, IBindCtx,
    IFileOpenDialog, IFileSaveDialog, IShellItem, IUnknown, SHCreateItemFromParsingName, co, prelude::*,
};

const CANCEL_CHECK: u32 = 50;
const OPTIONS: [co::FOS; 8] = [
    co::FOS::OVERWRITEPROMPT,
    co::FOS::STRICTFILETYPES,
    co::FOS::NOCHANGEDIR,
    co::FOS::PICKFOLDERS,
    co::FOS::FORCEFILESYSTEM,
    co::FOS::ALLOWMULTISELECT,
    co::FOS::PATHMUSTEXIST,
    co::FOS::FILEMUSTEXIST,
];

type Event = extern "C" fn(u32, u32, char_p::Raw);

struct Request {
    save: bool,
    owner: u64,
    options: u32,
    title: String,
    button: String,
    folder: String,
    name: String,
    extension: String,
    filters: Vec<(String, String)>,
}

static CANCELLED: Mutex<Option<HashMap<u32, bool>>> = Mutex::new(None);

thread_local! {
    static SHOWN: Cell<u32> = const { Cell::new(0) };
}

fn lock() -> MutexGuard<'static, Option<HashMap<u32, bool>>> {
    CANCELLED.lock().unwrap_or_else(PoisonError::into_inner)
}

fn is_cancelled(id: u32) -> bool {
    lock().as_ref().and_then(|dialogs| dialogs.get(&id).copied()).unwrap_or(true)
}

pub(super) fn emit(event: Event, id: u32, kind: u32, text: &str) -> bool {
    char_p::Box::try_from(text.to_owned()).map(|text| event(id, kind, text.as_ref().into())).is_ok()
}

fn options(bits: u32) -> co::FOS {
    OPTIONS.into_iter().filter(|option| bits & option.raw() != 0).fold(co::FOS::default(), |all, option| all | option)
}

fn filters(lines: &str) -> Vec<(String, String)> {
    let lines: Vec<&str> = lines.lines().collect();
    lines.as_chunks().0.iter().map(|[name, pattern]| (name.to_string(), pattern.to_string())).collect()
}

fn owner(handle: u64) -> HrResult<HWND> {
    let mut found = None;
    let process = GetCurrentProcessId();
    EnumWindows(|window| {
        if window.ptr() as u64 == handle && window.GetWindowThreadProcessId().1 == process {
            found = Some(window);
        }
        found.is_none()
    })
    .ok();
    found.ok_or(co::HRESULT::E_INVALIDARG)
}

extern "system" fn close_when_cancelled(_: HWND, _: co::WM, _: usize, _: u32) {
    if !is_cancelled(SHOWN.get()) {
        return;
    }
    EnumThreadWindows(GetCurrentThreadId(), |window| {
        if window.IsWindowVisible() && window.IsWindowEnabled() {
            window.EndDialog(co::DLGID::CANCEL.raw() as isize).ok();
        }
        true
    })
    .ok();
}

fn show(id: u32, dialog: &impl shell_IFileDialog, request: &Request) -> HrResult<bool> {
    dialog.SetOptions(options(request.options))?;
    if !request.filters.is_empty() {
        dialog.SetFileTypes(&request.filters)?;
    }
    if !request.extension.is_empty() {
        dialog.SetDefaultExtension(&request.extension)?;
    }
    if !request.title.is_empty() {
        dialog.SetTitle(&request.title)?;
    }
    if !request.button.is_empty() {
        dialog.SetOkButtonLabel(&request.button)?;
    }
    if !request.name.is_empty() {
        dialog.SetFileName(&without_variables(&request.name, |name| env::var_os(name).is_some()))?;
    }
    if !request.folder.is_empty()
        && let Ok(folder) = SHCreateItemFromParsingName::<IShellItem>(&request.folder, None::<&IBindCtx>)
    {
        dialog.SetFolder(&folder).ok();
    }
    let owner = if request.owner == 0 { HWND::NULL } else { owner(request.owner)? };
    SHOWN.set(id);
    let timer = HWND::NULL.SetTimer(0, CANCEL_CHECK, Some(close_when_cancelled)).map_err(|error| error.to_hresult())?;
    let chosen = if is_cancelled(id) { Ok(false) } else { dialog.Show(&owner) };
    HWND::NULL.KillTimer(timer).ok();
    if is_cancelled(id) { Ok(false) } else { chosen }
}

fn path(item: IShellItem) -> HrResult<String> {
    item.GetDisplayName(co::SIGDN::FILESYSPATH)
}

fn run(id: u32, request: &Request) -> HrResult<Option<Vec<String>>> {
    let _apartment = CoInitializeEx(co::COINIT::APARTMENTTHREADED | co::COINIT::DISABLE_OLE1DDE)?;
    let (outer, context) = (None::<&IUnknown>, co::CLSCTX::INPROC_SERVER);
    if request.save {
        let dialog = CoCreateInstance::<IFileSaveDialog>(&co::CLSID::FileSaveDialog, outer, context)?;
        return if show(id, &dialog, request)? { Ok(Some(vec![path(dialog.GetResult()?)?])) } else { Ok(None) };
    }
    let dialog = CoCreateInstance::<IFileOpenDialog>(&co::CLSID::FileOpenDialog, outer, context)?;
    if !show(id, &dialog, request)? {
        return Ok(None);
    }
    dialog.GetResults()?.iter()?.map(|item| path(item?)).collect::<HrResult<_>>().map(Some)
}

fn finish(id: u32, event: Event, paths: Option<Option<Vec<String>>>) {
    let kind = match paths {
        Some(Some(paths)) if paths.iter().all(|path| emit(event, id, 0, path)) => 1,
        Some(None) => 2,
        _ => 3,
    };
    emit(event, id, kind, "");
}

#[ffi_export]
pub fn loom_dialog_show(
    id: u32,
    save: bool,
    owner: u64,
    options: u32,
    title: char_p::Ref<'_>,
    button: char_p::Ref<'_>,
    folder: char_p::Ref<'_>,
    name: char_p::Ref<'_>,
    extension: char_p::Ref<'_>,
    filters: char_p::Ref<'_>,
    event: extern "C" fn(u32, u32, char_p::Raw),
) -> bool {
    let request = Request {
        save,
        owner,
        options,
        title: title.to_string(),
        button: button.to_string(),
        folder: folder.to_string(),
        name: name.to_string(),
        extension: extension.to_string(),
        filters: self::filters(filters.to_str()),
    };
    lock().get_or_insert_default().insert(id, false);
    let started = thread::Builder::new().name("loom-dialog".into()).spawn(move || {
        let paths = panic::catch_unwind(|| run(id, &request).ok()).ok().flatten();
        lock().as_mut().map(|dialogs| dialogs.remove(&id));
        finish(id, event, paths);
    });
    if started.is_err() {
        lock().as_mut().map(|dialogs| dialogs.remove(&id));
    }
    started.is_ok()
}

#[ffi_export]
pub fn loom_dialog_cancel(id: u32) {
    if let Some(cancelled) = lock().as_mut().and_then(|dialogs| dialogs.get_mut(&id)) {
        *cancelled = true;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_known_options_and_complete_filters_reach_the_dialog() {
        assert_eq!(options(u32::MAX).raw(), 0x1a6e);
        assert_eq!(filters("Text\n*.txt;*.md\nlost"), [("Text".to_owned(), "*.txt;*.md".to_owned())]);
    }
}
