use super::{
    shade::{Content, Shade},
    shader,
    shader_code::{Frame, Grid, Program},
    stage::soft::round_channel,
    text::finite,
};
use safer_ffi::prelude::*;
use std::{cell::RefCell, collections::HashMap, rc::Rc};

const MAX_PROGRAMS: usize = 256;
const MAX_WORK: u64 = 40_000_000;
const MOVING_WORK: u64 = 2_000_000;
const STILL_WORK: u64 = 6_000_000;

#[derive(Default)]
struct Store {
    programs: HashMap<u32, Rc<Program>>,
    last: u32,
}

thread_local! {
    static STORE: RefCell<Store> = RefCell::default();
}

fn program(id: u32) -> Option<Rc<Program>> {
    STORE.with_borrow(|s| s.programs.get(&id).cloned())
}

fn draw(program: &Program, frame: &Frame, grid: &Grid, content: Option<&Content<'_>>, each: impl Fn([f32; 4]) -> [f32; 4] + Sync, swaps: bool) -> Option<Vec<u8>> {
    (program.work(grid.columns, grid.rows) <= MAX_WORK).then(|| {
        program.draw(frame, grid, content, |color| {
            let [r, g, b, a] = each(color).map(|v| round_channel(v.clamp(0., 1.) * 255.));
            if swaps { [b, g, r, a] } else { [r, g, b, a] }
        })
    })
}

pub fn finest(id: u32, size: [f32; 2], moves: bool) -> f32 {
    let work = if moves { MOVING_WORK } else { STILL_WORK };
    program(id).map_or(f32::INFINITY, |program| (work as f32 / program.work_per_pixel() / (size[0] * size[1])).sqrt())
}

pub fn effect(id: u32, shade: &Shade<'_>, content: &Content<'_>) -> Option<Vec<u8>> {
    let program = program(id)?;
    let frame = Frame { size: shade.size, time: shade.time, arguments: shade.arguments };
    let grid = Grid { columns: content.columns, rows: content.rows, origin: content.origin, density: content.density };
    let moves = program.moves_pixels();
    draw(&program, &frame, &grid, Some(content), |color| if moves { content.sample([color[0], color[1]]) } else { color }, false)
}

#[ffi_export]
pub fn loom_program_open(words: c_slice::Ref<'_, u32>) -> u32 {
    STORE.with_borrow_mut(|s| {
        if s.programs.len() >= MAX_PROGRAMS {
            return 0;
        }
        let Some(program) = Program::new(&words) else { return 0 };
        s.last = s.last.checked_add(1).unwrap_or(1);
        s.programs.insert(s.last, Rc::new(program));
        s.last
    })
}

#[ffi_export]
pub fn loom_program_close(program: u32) {
    STORE.with_borrow_mut(|s| s.programs.remove(&program));
}

#[ffi_export]
pub fn loom_program_cost(id: u32) -> f32 {
    program(id).map_or(f32::INFINITY, |program| program.work_per_pixel())
}

#[ffi_export]
pub fn loom_program_picture(id: u32, time: f32, across: f32, down: f32, columns: u32, mut bgra: c_slice::Mut<'_, u8>) -> bool {
    let (size, arguments) = ([across, down].map(finite), shader::arguments());
    let columns = columns as usize;
    let rows = bgra.len() / 4 / columns.max(1);
    if columns == 0 || rows == 0 || bgra.len() != columns * rows * 4 || !size.iter().all(|v| *v > 0.) {
        return false;
    }
    let grid = Grid { columns, rows, origin: [0.; 2], density: [columns as f32 / size[0], rows as f32 / size[1]] };
    let frame = Frame { size, time: finite(time), arguments };
    let Some(pixels) = program(id).and_then(|program| draw(&program, &frame, &grid, None, |color| color, true)) else { return false };
    bgra.copy_from_slice(&pixels);
    true
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::desktop::shade::Kind;

    const STILL: [u32; 30] = [1, 48, 44, 4, 1, 0x10000, 44, 0x3f80_0000, 0, 0, 0x10000, 45, 0, 0, 0, 0x10000, 46, 0, 0, 0, 0x10000, 47, 0x3f80_0000, 0, 0, 13, 0x10001, 44, 44, 0];

    fn red() -> Vec<u32> {
        [STILL.as_slice(), &[0, 13]].concat()
    }

    fn endless() -> Vec<u32> {
        let mut words = STILL.to_vec();
        words[1] = 49;
        words.extend([0].into_iter().chain([8, 48, 0, 1024, 1].repeat(4)).chain([13; 5]));
        words
    }

    fn picture(words: &[u32], columns: u32, length: usize, size: f32) -> Option<Vec<u8>> {
        let id = loom_program_open(words.into());
        assert!(id > 0);
        let mut out = vec![7; length];
        let drawn = loom_program_picture(id, 0., size, size, columns, out.as_mut_slice().into());
        loom_program_close(id);
        assert!(!loom_program_picture(id, 0., size, size, columns, out.as_mut_slice().into()));
        drawn.then_some(out)
    }

    #[test]
    fn a_fill_is_written_as_blue_green_red_alpha() {
        assert_eq!(picture(&red(), 3, 24, 5.), Some([0, 0, 255, 255].repeat(6)));
    }

    fn light() -> Vec<u32> {
        let mut words = red();
        for (at, value) in [(7, 0.6_f32), (12, 0.4), (17, 0.2), (22, 0.2)] {
            words[at] = value.to_bits();
        }
        words
    }

    #[test]
    fn a_colour_above_its_alpha_keeps_its_light() {
        assert_eq!(picture(&light(), 3, 24, 5.), Some([51, 102, 153, 51].repeat(6)));
    }

    #[test]
    fn unusable_pictures_and_endless_programs_are_refused() {
        for (columns, length, size) in [(0, 24, 5.), (3, 23, 5.), (3, 0, 5.), (7, 24, 5.), (3, 24, 0.), (3, 24, f32::NAN)] {
            assert!(picture(&red(), columns, length, size).is_none(), "{columns} {length} {size}");
        }
        assert!(picture(&endless(), 2, 16, 5.).is_none());
        assert_eq!(loom_program_cost(0), f32::INFINITY);
        assert_eq!(loom_program_open([1_u32, 2].as_slice().into()), 0);
    }

    #[test]
    fn an_effect_that_never_ends_leaves_the_content() {
        let pixels = [[9, 9, 9, 255]; 16];
        let content = Content { pixels: &pixels, columns: 4, rows: 4, origin: [0.; 2], density: [1.; 2] };
        let draw = |words: &[u32]| {
            let id = loom_program_open(words.into());
            let kind = Kind::new((1 << 16) + id).unwrap();
            let shown = Shade { kind, time: 0., size: [4.; 2], arguments: [[0.; 4]; 8], starts: &[], columns: 0, passes: &[] }.draw(&content);
            loom_program_close(id);
            shown
        };
        assert_eq!(draw(&red()), Some([255, 0, 0, 255].repeat(16)));
        assert!(draw(&endless()).is_none());
    }
}
