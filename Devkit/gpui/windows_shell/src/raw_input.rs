use std::{
    mem::offset_of,
    sync::{
        atomic::{AtomicBool, Ordering},
        mpsc,
    },
    thread,
    time::Duration,
};
use windows::{
    Win32::{
        Foundation::{HWND, LPARAM, WPARAM},
        System::Threading::GetCurrentThreadId,
        UI::{
            Input::{
                GetRawInputData, HRAWINPUT,
                KeyboardAndMouse::{
                    GetAsyncKeyState, VIRTUAL_KEY, VK_CONTROL, VK_LCONTROL, VK_LMENU, VK_LSHIFT,
                    VK_MENU, VK_NUMLOCK, VK_RCONTROL, VK_RMENU, VK_RSHIFT, VK_SHIFT,
                },
                RAWINPUT, RAWINPUTDEVICE, RAWINPUTDEVICE_FLAGS, RAWINPUTHEADER, RAWKEYBOARD,
                RAWMOUSE, RID_DEVICE_INFO_TYPE, RID_INPUT, RIDEV_INPUTSINK, RIDEV_REMOVE,
                RIM_TYPEKEYBOARD, RIM_TYPEMOUSE, RegisterRawInputDevices,
            },
            WindowsAndMessaging::{
                CreateWindowExW, DefWindowProcW, DestroyWindow, GetMessageW, HWND_MESSAGE,
                KBDLLHOOKSTRUCT_FLAGS, LLKHF_EXTENDED, LLKHF_UP, MSG, PostThreadMessageW,
                RI_KEY_BREAK, RI_KEY_E0, RI_KEY_E1, RI_MOUSE_BUTTON_3_DOWN, RI_MOUSE_BUTTON_3_UP,
                RI_MOUSE_BUTTON_4_DOWN, RI_MOUSE_BUTTON_4_UP, RI_MOUSE_BUTTON_5_DOWN,
                RI_MOUSE_BUTTON_5_UP, WINDOW_EX_STYLE, WINDOW_STYLE, WM_INPUT, WM_KEYUP,
                WM_MBUTTONDOWN, WM_MBUTTONUP, WM_QUIT, WM_SYSKEYUP, WM_XBUTTONDOWN, WM_XBUTTONUP,
                XBUTTON1, XBUTTON2,
            },
        },
    },
    core::{PCWSTR, Result, w},
};

const GENERIC_DESKTOP: u16 = 1;
const MOUSE: u16 = 2;
const KEYBOARD: u16 = 6;
const ALT: u16 = 0x38;
const NUMBER_PAD_7: u16 = 0x47;
const NUMBER_PAD_DOT: u16 = 0x53;
const PAUSE: u32 = 0x45;
const DELIVERY: Duration = Duration::from_millis(50);
const BUTTONS: [(u32, u32, u16); 6] = [
    (RI_MOUSE_BUTTON_3_DOWN, WM_MBUTTONDOWN, 0),
    (RI_MOUSE_BUTTON_3_UP, WM_MBUTTONUP, 0),
    (RI_MOUSE_BUTTON_4_DOWN, WM_XBUTTONDOWN, XBUTTON1),
    (RI_MOUSE_BUTTON_4_UP, WM_XBUTTONUP, XBUTTON1),
    (RI_MOUSE_BUTTON_5_DOWN, WM_XBUTTONDOWN, XBUTTON2),
    (RI_MOUSE_BUTTON_5_UP, WM_XBUTTONUP, XBUTTON2),
];

static SHIFT_IS_LIFTED: AtomicBool = AtomicBool::new(false);

#[derive(Debug, PartialEq)]
pub enum Event {
    Key {
        key: u32,
        scan_code: u32,
        flags: u32,
    },
    Button {
        message: u32,
        data: u32,
    },
}

fn bytes<const N: usize>(input: &[u8], at: usize) -> [u8; N] {
    input
        .get(at..at + N)
        .and_then(|bytes| bytes.try_into().ok())
        .unwrap_or([0; N])
}

fn key(key: u16, scan_code: u16, state: u32) -> Option<Event> {
    let extended = state & RI_KEY_E0 != 0;
    let key = match (VIRTUAL_KEY(key), scan_code, extended) {
        (VIRTUAL_KEY(0 | 0xFF..), ..) => return None,
        (VK_SHIFT, 0x2A, _) => VK_LSHIFT,
        (VK_SHIFT, 0x36, _) => VK_RSHIFT,
        (VK_CONTROL, ALT, _) | (VK_SHIFT, 1.., _) => return None,
        (VK_CONTROL, 0x1D, false) => VK_LCONTROL,
        (VK_CONTROL, _, true) => VK_RCONTROL,
        (VK_MENU, ALT, false) => VK_LMENU,
        (VK_MENU, _, true) => VK_RMENU,
        (key, ..) => key,
    };
    let paused = state & RI_KEY_E1 != 0;
    let mut flags = KBDLLHOOKSTRUCT_FLAGS::default();
    if extended || key == VK_NUMLOCK {
        flags |= LLKHF_EXTENDED;
    }
    if state & RI_KEY_BREAK != 0 {
        flags |= LLKHF_UP;
    }
    Some(Event::Key {
        key: key.0.into(),
        scan_code: if paused { PAUSE } else { scan_code.into() },
        flags: flags.0,
    })
}

fn kind(input: &[u8]) -> RID_DEVICE_INFO_TYPE {
    let kind = bytes(input, offset_of!(RAWINPUTHEADER, dwType));
    RID_DEVICE_INFO_TYPE(u32::from_ne_bytes(kind))
}

fn word(input: &[u8], at: usize) -> u16 {
    u16::from_ne_bytes(bytes(input, offset_of!(RAWINPUT, data) + at))
}

pub fn lifts_shift(input: &[u8]) -> Option<bool> {
    let key = VIRTUAL_KEY(word(input, offset_of!(RAWKEYBOARD, VKey)));
    let scan_code = word(input, offset_of!(RAWKEYBOARD, MakeCode));
    let message = word(input, offset_of!(RAWKEYBOARD, Message)).into();
    let is_number_pad = matches!(scan_code, NUMBER_PAD_7..=NUMBER_PAD_DOT);
    (kind(input) == RIM_TYPEKEYBOARD && key == VK_SHIFT)
        .then_some(is_number_pad && matches!(message, WM_KEYUP | WM_SYSKEYUP))
}

pub fn translate(input: &[u8]) -> Vec<Event> {
    let data = |at| word(input, at);
    match kind(input) {
        RIM_TYPEKEYBOARD => {
            let virtual_key = data(offset_of!(RAWKEYBOARD, VKey));
            let scan_code = data(offset_of!(RAWKEYBOARD, MakeCode));
            let state = data(offset_of!(RAWKEYBOARD, Flags)).into();
            key(virtual_key, scan_code, state).into_iter().collect()
        }
        RIM_TYPEMOUSE => {
            let changed = u32::from(data(offset_of!(RAWMOUSE, Anonymous)));
            let changes = BUTTONS.iter().filter(|(bit, ..)| changed & bit != 0);
            changes
                .map(|(_, message, button)| Event::Button {
                    message: *message,
                    data: u32::from(*button) << 16,
                })
                .collect()
        }
        _ => Vec::new(),
    }
}

#[repr(align(8))]
struct Buffer([u8; size_of::<RAWINPUT>()]);

fn read(input: LPARAM) -> Vec<Event> {
    let mut buffer = Buffer([0; size_of::<RAWINPUT>()]);
    let mut size = buffer.0.len() as u32;
    let copied = unsafe {
        GetRawInputData(
            HRAWINPUT(input.0 as _),
            RID_INPUT,
            Some(buffer.0.as_mut_ptr().cast()),
            &mut size,
            size_of::<RAWINPUTHEADER>() as u32,
        )
    };
    let input = buffer.0.get(..copied as usize).unwrap_or_default();
    if let Some(is_lifted) = lifts_shift(input) {
        SHIFT_IS_LIFTED.store(is_lifted, Ordering::Relaxed);
    }
    translate(input)
}

fn register(flags: RAWINPUTDEVICE_FLAGS, window: HWND) -> Result<()> {
    let devices = [KEYBOARD, MOUSE].map(|usage| RAWINPUTDEVICE {
        usUsagePage: GENERIC_DESKTOP,
        usUsage: usage,
        dwFlags: flags,
        hwndTarget: window,
    });
    unsafe { RegisterRawInputDevices(&devices, size_of::<RAWINPUTDEVICE>() as u32) }
}

pub struct RawInput {
    thread: u32,
}

impl RawInput {
    pub fn listen(heard: impl Fn(Event) + Send + 'static) -> Option<Self> {
        let (ready, started) = mpsc::channel();
        let listen = move || -> Result<()> {
            let window = unsafe {
                CreateWindowExW(
                    WINDOW_EX_STYLE::default(),
                    w!("STATIC"),
                    PCWSTR::null(),
                    WINDOW_STYLE::default(),
                    0,
                    0,
                    0,
                    0,
                    Some(HWND_MESSAGE),
                    None,
                    None,
                    None,
                )?
            };
            SHIFT_IS_LIFTED.store(false, Ordering::Relaxed);
            register(RIDEV_INPUTSINK, window)?;
            let _ = ready.send(unsafe { GetCurrentThreadId() });
            let mut message = MSG::default();
            while unsafe { GetMessageW(&mut message, None, 0, 0) }.0 > 0 {
                if message.message == WM_INPUT {
                    read(message.lParam).into_iter().for_each(&heard);
                }
                unsafe {
                    DefWindowProcW(
                        message.hwnd,
                        message.message,
                        message.wParam,
                        message.lParam,
                    )
                };
            }
            unsafe { DestroyWindow(window) }
        };
        thread::Builder::new()
            .name("loom-raw-input".into())
            .spawn(listen)
            .ok()?;
        started.recv().ok().map(|thread| Self { thread })
    }
}

impl Drop for RawInput {
    fn drop(&mut self) {
        let _ = register(RIDEV_REMOVE, HWND::default());
        let _ = unsafe { PostThreadMessageW(self.thread, WM_QUIT, WPARAM(0), LPARAM(0)) };
    }
}

pub fn is_down(key: u32) -> bool {
    let is_shift = [VK_SHIFT, VK_LSHIFT, VK_RSHIFT].contains(&VIRTUAL_KEY(key as u16));
    let is_down = || {
        is_shift && SHIFT_IS_LIFTED.load(Ordering::Relaxed)
            || unsafe { GetAsyncKeyState(key as i32) < 0 }
    };
    is_down() || {
        thread::sleep(DELIVERY);
        is_down()
    }
}
