use safer_ffi::prelude::*;
use std::cell::RefCell;

#[derive_ReprC]
#[repr(C)]
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct LoomPointerMove {
    dx: f32,
    dy: f32,
}

type Spot = (i32, i32);

#[derive(Clone, Copy, Debug, PartialEq)]
struct Area {
    left: i32,
    top: i32,
    right: i32,
    bottom: i32,
}

impl Area {
    fn center(self) -> Spot {
        ((self.left + self.right) / 2, (self.top + self.bottom) / 2)
    }
}

struct Lock {
    home: Spot,
    area: Area,
}

impl Lock {
    fn step(&mut self, pointer: Spot, area: Area) -> (bool, LoomPointerMove) {
        if area != self.area {
            self.area = area;
            return (true, LoomPointerMove::default());
        }
        let center = area.center();
        let (dx, dy) = (pointer.0 - center.0, pointer.1 - center.1);
        (dx != 0 || dy != 0, LoomPointerMove { dx: dx as f32, dy: dy as f32 })
    }
}

thread_local! {
    static LOCK: RefCell<Option<Lock>> = RefCell::default();
}

#[cfg(target_os = "linux")]
mod x11;
#[cfg(target_os = "linux")]
use x11 as desk;
#[cfg(target_os = "linux")]
pub use x11::pressed;

#[cfg(target_os = "windows")]
mod desk {
    use super::{Area, Spot};
    use winsafe::{ClipCursor, GetCursorPos, HWND, RECT, SetCursorPos, ShowCursor};

    pub fn area() -> Option<Area> {
        let window = HWND::GetActiveWindow()?;
        let area = window.ClientToScreenRc(window.GetClientRect().ok()?).ok()?;
        (area.right - area.left > 2 && area.bottom - area.top > 2)
            .then_some(Area { left: area.left, top: area.top, right: area.right, bottom: area.bottom })
    }

    pub fn pointer() -> Option<Spot> {
        GetCursorPos().ok().map(|spot| (spot.x, spot.y))
    }

    pub fn hold(area: Area) -> bool {
        let Area { left, top, right, bottom } = area;
        ClipCursor(Some(&RECT { left, top, right, bottom })).is_ok() && place(area.center())
    }

    pub fn place(spot: Spot) -> bool {
        SetCursorPos(spot.0, spot.1).is_ok()
    }

    pub fn free() {
        _ = ClipCursor(None);
    }

    pub fn show(visible: bool) {
        ShowCursor(visible);
    }
}

#[cfg(not(any(target_os = "linux", target_os = "windows")))]
mod desk {
    use super::{Area, Spot};

    pub fn area() -> Option<Area> {
        None
    }

    pub fn pointer() -> Option<Spot> {
        None
    }

    pub fn hold(_: Area) -> bool {
        false
    }

    pub fn place(_: Spot) -> bool {
        false
    }

    pub fn free() {}

    pub fn show(_: bool) {}
}

#[ffi_export]
pub fn loom_pointer_lock() -> bool {
    if loom_pointer_locked() {
        return false;
    }
    let Some((area, home)) = desk::area().zip(desk::pointer()) else { return false };
    if !desk::hold(area) {
        desk::free();
        return false;
    }
    desk::show(false);
    LOCK.set(Some(Lock { home, area }));
    true
}

#[ffi_export]
pub fn loom_pointer_locked() -> bool {
    LOCK.with_borrow(Option::is_some)
}

#[ffi_export]
pub fn loom_pointer_move() -> LoomPointerMove {
    if !loom_pointer_locked() {
        return LoomPointerMove::default();
    }
    let seen = desk::area().zip(desk::pointer());
    let step = LOCK.with_borrow_mut(|lock| {
        let (lock, (area, pointer)) = lock.as_mut().zip(seen)?;
        Some((lock.step(pointer, area), area))
    });
    let Some(((moved, step), area)) = step else {
        loom_pointer_unlock();
        return LoomPointerMove::default();
    };
    if moved && !desk::hold(area) {
        loom_pointer_unlock();
    }
    step
}

#[ffi_export]
pub fn loom_pointer_unlock() {
    if let Some(lock) = LOCK.take() {
        desk::free();
        desk::place(lock.home);
        desk::show(true);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const AREA: Area = Area { left: 100, top: 50, right: 501, bottom: 350 };

    #[test]
    fn a_move_is_the_way_from_the_middle_of_the_window() {
        let mut lock = Lock { home: (120, 60), area: AREA };
        assert_eq!(AREA.center(), (300, 200));
        assert_eq!(lock.step((300, 200), AREA), (false, LoomPointerMove::default()));
        assert_eq!(lock.step((312, 193), AREA), (true, LoomPointerMove { dx: 12., dy: -7. }));
        assert_eq!(lock.step((100, 349), AREA), (true, LoomPointerMove { dx: -200., dy: 149. }));
        assert_eq!(lock.home, (120, 60));
    }

    #[test]
    fn a_window_that_moved_takes_the_pointer_along_without_a_step() {
        let mut lock = Lock { home: (120, 60), area: AREA };
        let moved = Area { left: -400, top: 50, right: 1, bottom: 350 };
        assert_eq!(lock.step((300, 200), moved), (true, LoomPointerMove::default()));
        assert_eq!(lock.step(moved.center(), moved), (false, LoomPointerMove::default()));
        assert_eq!(lock.step((-201, 200), moved), (true, LoomPointerMove { dx: -2., dy: 0. }));
    }

    #[test]
    fn nothing_moves_without_a_lock() {
        assert!(!loom_pointer_locked());
        assert_eq!(loom_pointer_move(), LoomPointerMove::default());
        loom_pointer_unlock();
        assert!(!loom_pointer_locked());
    }
}
