#![allow(unsafe_code)]

use crate::{
    DONE, FAILED, FAILED_ANSWER, LoomBridgeAnswer, REFUSED, REFUSED_ANSWER, find, free, glass, read,
    spelling,
};
use loom_physics_ffi::{
    LONGEST_INPUT, LOOM_PHYSICS_ERR_BUFFER_TOO_SMALL, LOOM_PHYSICS_ERR_INVALID_ARGS,
    LOOM_PHYSICS_ERR_PANIC, LOOM_PHYSICS_OK, protocol,
};
use std::{
    mem::forget,
    panic::{AssertUnwindSafe, catch_unwind},
    ptr::{NonNull, null},
    slice,
};

trait Number: Copy {}

macro_rules! numbers {
    ($($number:ty)*) => { $(impl Number for $number {})* };
}

numbers!(u8 u16 u32 u64 i8 i16 i32 i64 f32 f64);

fn guard<R>(failed: R, work: impl FnOnce() -> R) -> R {
    catch_unwind(AssertUnwindSafe(work)).unwrap_or_else(|payload| {
        forget(payload);
        failed
    })
}

fn is_whole<T>(data: *const T, length: usize) -> bool {
    !data.is_null() && data.is_aligned() && length <= isize::MAX as usize / size_of::<T>()
}

fn lend<T: Number, R>(data: *const T, length: usize, work: impl FnOnce(Option<&[T]>) -> R) -> R {
    if length == 0 {
        work((!data.is_null()).then_some(&[]))
    } else {
        work(is_whole(data, length).then(|| unsafe { slice::from_raw_parts(data, length) }))
    }
}

fn lend_mut<T: Number, R>(
    data: *mut T,
    length: usize,
    work: impl FnOnce(Option<&mut [T]>) -> R,
) -> R {
    if length == 0 {
        work((!data.is_null()).then_some(&mut []))
    } else {
        work(is_whole(data, length).then(|| unsafe {
            data.write_bytes(0, length);
            slice::from_raw_parts_mut(data, length)
        }))
    }
}

fn overlaps<I, O>(input: *const I, count: usize, output: *mut O, length: usize) -> bool {
    let end = |start: usize, count: usize, size| start.saturating_add(count.saturating_mul(size));
    let ends =
        end(input.addr(), count, size_of::<I>()).min(end(output.addr(), length, size_of::<O>()));
    input.addr().max(output.addr()) < ends
}

fn fill<I: Number, O: Number>(
    input: *const I,
    count: usize,
    output: *mut O,
    length: usize,
    work: impl FnOnce(&[I], &mut [O]) -> bool,
) -> u32 {
    let none = NonNull::<u8>::dangling().as_ptr();
    fill_from_two(
        (input, count),
        (none, 0),
        (output, length),
        |input, _, output| work(input, output),
    )
}

fn fill_from_two<I: Number, J: Number, O: Number>(
    (first, count): (*const I, usize),
    (second, second_count): (*const J, usize),
    (output, length): (*mut O, usize),
    work: impl FnOnce(&[I], &[J], &mut [O]) -> bool,
) -> u32 {
    guard(FAILED, || {
        if overlaps(first, count, output, length) || overlaps(second, second_count, output, length)
        {
            return REFUSED;
        }
        lend(first, count, |first| {
            lend(second, second_count, |second| {
                let Some((first, second)) = first.zip(second) else {
                    return REFUSED;
                };
                lend_mut(output, length, |output| {
                    let is_done = output.is_some_and(|output| work(first, second, output));
                    if is_done { DONE } else { REFUSED }
                })
            })
        })
    })
}

type Place = (*mut u8, usize, *mut usize);

fn send<R>(
    (input, count): (*const u8, usize),
    (output, capacity, length): Place,
    work: impl FnOnce(Option<(&[u8], &dyn Fn(&[u8]) -> bool)>) -> R,
) -> R {
    let is_apart = !overlaps(input, count, output, capacity)
        && !overlaps(input, count, length, 1)
        && !overlaps(length, 1, output, capacity);
    if !is_apart || !is_whole(length, 1) || (capacity > 0 && !is_whole(output, capacity)) {
        return work(None);
    }
    let write = |answer: &[u8]| {
        let is_enough = answer.len() <= capacity;
        unsafe {
            length.write(answer.len());
            if is_enough && !answer.is_empty() {
                output.copy_from(answer.as_ptr(), answer.len());
            }
        }
        is_enough
    };
    lend_short(input, count, |input| {
        work(input.map(|input| (input, &write as &dyn Fn(&[u8]) -> bool)))
    })
}

fn lend_short<R>(data: *const u8, length: usize, work: impl FnOnce(Option<&[u8]>) -> R) -> R {
    match length {
        0 => work(Some(&[])),
        1..=LONGEST_INPUT => lend(data, length, work),
        _ => work(None),
    }
}

fn physics(
    input: (*const u8, usize),
    place: Place,
    work: impl FnOnce(&[u8], &dyn Fn(&[u8]) -> i32) -> i32,
) -> i32 {
    send(input, place, |lent| {
        let Some((input, write)) = lent else {
            return LOOM_PHYSICS_ERR_INVALID_ARGS;
        };
        work(input, &|answer| {
            if write(answer) {
                LOOM_PHYSICS_OK
            } else {
                LOOM_PHYSICS_ERR_BUFFER_TOO_SMALL
            }
        })
    })
}

#[macro_export]
macro_rules! border {
    ($(answer $name:ident = $work:expr;)*) => {
        $(#[unsafe(no_mangle)]
        extern "C" fn $name(id: u64, input: *const u8, count: usize) -> $crate::LoomBridgeAnswer {
            unsafe { $crate::answer(id, (input, count), $work) }
        })*
    };
    ($(fill $name:ident = $work:expr;)*) => {
        $(#[unsafe(no_mangle)]
        extern "C" fn $name(
            id: u64,
            input: *const u8,
            count: usize,
            output: *mut u8,
            length: usize,
        ) -> u32 {
            unsafe { $crate::answer_into(id, (input, count), (output, length), $work) }
        })*
    };
}

#[doc(hidden)]
pub unsafe fn answer(
    id: u64,
    (input, count): (*const u8, usize),
    work: impl FnOnce(u64, &[u8]) -> LoomBridgeAnswer,
) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        lend(input, count, |input| {
            input.map_or(REFUSED_ANSWER, |input| work(id, input))
        })
    })
}

#[doc(hidden)]
pub unsafe fn answer_into(
    id: u64,
    (input, count): (*const u8, usize),
    (output, length): (*mut u8, usize),
    work: impl FnOnce(u64, &[u8], &mut [u8]) -> bool,
) -> u32 {
    fill(input, count, output, length, |input, output| {
        work(id, input, output)
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_bridge_read(id: u64, buffer: *mut u8, length: usize) -> bool {
    guard(false, || {
        let Some(bytes) = find::<Vec<u8>>(id).filter(|bytes| bytes.len() == length) else {
            return false;
        };
        fill(bytes.as_ptr(), bytes.len(), buffer, length, read) == DONE
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_bridge_free(id: u64) -> bool {
    guard(false, || free(id))
}

#[unsafe(no_mangle)]
extern "C" fn loom_spelling_words(text: *const u16, length: usize) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || lend(text, length, spelling::words))
}

#[unsafe(no_mangle)]
extern "C" fn loom_glass_program(
    words: *const u64,
    count: usize,
    pixels: *const u8,
    length: usize,
) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        lend(words, count, |words| {
            lend(pixels, length, |pixels| glass::build(words, pixels))
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_page_schema(document: *const u8, length: usize, trust: u32) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        lend(document, length, |bytes| crate::page::schema(bytes, trust))
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_page_translations(data: *const u8, length: usize) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        lend(data, length, crate::page::translations)
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_page_open(
    document: *const u8,
    length: usize,
    trust: u32,
    config: *const u8,
    config_length: usize,
) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        lend(document, length, |doc| {
            lend(config, config_length, |settings| {
                crate::page::open(doc, trust, settings)
            })
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_page_requirements(
    document: *const u8,
    length: usize,
    trust: u32,
    config: *const u8,
    config_length: usize,
) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        lend(document, length, |doc| {
            lend(config, config_length, |settings| {
                crate::page::requirements(doc, trust, settings)
            })
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_page_vectors(id: u64) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || crate::page::vectors(id))
}

#[unsafe(no_mangle)]
extern "C" fn loom_page_accessibility_action(
    id: u64,
    revision: u64,
    row: u32,
    action: u32,
    data: *const u8,
    length: usize,
) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        lend(data, length, |input| {
            crate::page::interaction::accessibility_action(id, revision, row, action, input)
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_page_observe(id: u64, request: *const u8, length: usize) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        lend(request, length, |data| crate::page::observe(id, data))
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_page_accessibility(id: u64) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || crate::page::accessibility(id))
}

#[unsafe(no_mangle)]
extern "C" fn loom_page_frame(id: u64) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || crate::page::frame(id))
}

#[unsafe(no_mangle)]
extern "C" fn loom_page_refresh_environment(
    id: u64,
    config: *const u8,
    length: usize,
) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        lend(config, length, |data| {
            crate::page::refresh_environment(id, data)
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_page_input(id: u64, commands: *const u8, length: usize) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        lend(commands, length, |data| {
            crate::page::interaction::dispatch(id, data)
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_page_turn(id: u64, commands: *const u8, length: usize) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        if length == 0 {
            return crate::page::step(id, Some(&[]), crate::page::Output::Host);
        }
        lend(commands, length, |data| {
            crate::page::step(id, data, crate::page::Output::Host)
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_page_step(id: u64, commands: *const u8, length: usize) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        lend(commands, length, |data| {
            crate::page::step(id, data, crate::page::Output::Display)
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_page_advance(id: u64, commands: *const u8, length: usize) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        lend(commands, length, |data| {
            crate::page::step(id, data, crate::page::Output::Advance)
        })
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn loom_physics_world_create(input: *const u8, count: usize) -> u64 {
    guard(0, || {
        lend_short(input, count, |input| {
            input.map_or(0, |input| protocol::world_create(input).unwrap_or(0))
        })
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn loom_physics_world_destroy(id: u64) -> i32 {
    guard(LOOM_PHYSICS_ERR_PANIC, || protocol::world_destroy(id))
}

#[unsafe(no_mangle)]
pub extern "C" fn loom_physics_world_exec(
    id: u64,
    input: *const u8,
    count: usize,
    output: *mut u8,
    capacity: usize,
    length: *mut usize,
) -> i32 {
    guard(LOOM_PHYSICS_ERR_PANIC, || {
        physics(
            (input, count),
            (output, capacity, length),
            |input, write| {
                protocol::world_exec_decoded(id, protocol::decode_world_batch(input), write)
            },
        )
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn loom_physics_world_read_out(
    id: u64,
    output: *mut u8,
    capacity: usize,
    length: *mut usize,
) -> i32 {
    guard(LOOM_PHYSICS_ERR_PANIC, || {
        physics((null(), 0), (output, capacity, length), |_, write| {
            protocol::world_read_out(id, write)
        })
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn loom_physics_deformable_create(
    input: *const u8,
    count: usize,
    output: *mut u8,
    capacity: usize,
    length: *mut usize,
) -> u64 {
    guard(0, || {
        send((input, count), (output, capacity, length), |lent| {
            let Some((input, write)) = lent else {
                return 0;
            };
            protocol::decode_deformable_spec(input).map_or(0, |spec| {
                protocol::deformable_create_decoded(spec, |answer| {
                    write(answer);
                })
            })
        })
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn loom_physics_deformable_destroy(id: u64) -> i32 {
    guard(LOOM_PHYSICS_ERR_PANIC, || protocol::deformable_destroy(id))
}

#[unsafe(no_mangle)]
pub extern "C" fn loom_physics_deformable_exec(
    id: u64,
    input: *const u8,
    count: usize,
    output: *mut u8,
    capacity: usize,
    length: *mut usize,
) -> i32 {
    guard(LOOM_PHYSICS_ERR_PANIC, || {
        physics(
            (input, count),
            (output, capacity, length),
            |input, write| {
                protocol::deformable_exec_decoded(
                    id,
                    protocol::decode_deformable_batch(input),
                    write,
                )
            },
        )
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn loom_physics_deformable_read_out(
    id: u64,
    output: *mut u8,
    capacity: usize,
    length: *mut usize,
) -> i32 {
    guard(LOOM_PHYSICS_ERR_PANIC, || {
        physics((null(), 0), (output, capacity, length), |_, write| {
            protocol::deformable_read_out(id, write)
        })
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn loom_physics_stateless_exec(
    input: *const u8,
    count: usize,
    output: *mut u8,
    capacity: usize,
    length: *mut usize,
) -> i32 {
    guard(LOOM_PHYSICS_ERR_PANIC, || {
        physics(
            (input, count),
            (output, capacity, length),
            |input, write| {
                protocol::stateless_exec(input).map_or_else(|code| code, |answer| write(&answer))
            },
        )
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{bytes, keep};
    use std::{
        panic::panic_any,
        ptr::{null_mut, without_provenance},
    };

    fn state(text: *const u16, length: usize) -> u32 {
        let answer = loom_spelling_words(text, length);
        assert_eq!(loom_bridge_free(answer.id), answer.state == DONE);
        answer.state
    }

    #[test]
    fn a_null_pointer_and_a_length_that_is_too_large_are_refused() {
        let text = [0x61, 0x62];
        for length in [0, 1, usize::MAX] {
            assert_eq!(state(null(), length), REFUSED);
        }
        for length in [isize::MAX as usize / 2 + 1, isize::MAX as usize, usize::MAX] {
            assert_eq!(state(text.as_ptr(), length), REFUSED);
        }
        assert_eq!(state(text.as_ptr(), 2), DONE);
    }

    #[test]
    fn a_pointer_between_two_elements_is_refused() {
        let (text, numbers) = ([0x61, 0x62], [1.0, 2.0]);
        assert_eq!(state(text.as_ptr().wrapping_byte_add(1), 1), REFUSED);
        for shift in 0..=8 {
            let number = numbers.as_ptr().wrapping_byte_add(shift);
            let first = lend::<f64, _>(number, 1, |numbers| numbers.map(|numbers| numbers[0]));
            assert_eq!(first.is_some(), shift % 8 == 0);
        }
    }

    #[test]
    fn a_call_writes_straight_into_a_buffer() {
        let double = |input: &[u16], output: &mut [f32]| {
            assert!(input != [0], "a panic on purpose");
            let is_whole = input.len() == output.len();
            for (place, &number) in output.iter_mut().zip(input).filter(|_| is_whole) {
                *place = f32::from(number) * 2.0;
            }
            is_whole
        };
        let (input, mut output) = ([1, 2, 3], [7.0; 3]);
        let place = output.as_mut_ptr();
        assert_eq!(fill(input.as_ptr(), 3, place, usize::MAX, double), REFUSED);
        assert_eq!(fill(null(), 3, place, 3, double), REFUSED);
        assert_eq!(fill(input.as_ptr(), 3, null_mut(), 3, double), REFUSED);
        assert_eq!(output, [7.0; 3]);
        let place = output.as_mut_ptr();
        assert_eq!(fill([0].as_ptr(), 1, place, 1, double), FAILED);
        assert_eq!(output, [0.0, 7.0, 7.0]);
        assert_eq!(
            fill(input.as_ptr(), 2, output.as_mut_ptr(), 3, double),
            REFUSED
        );
        assert_eq!(output, [0.0; 3]);
        assert_eq!(
            fill(input.as_ptr(), 3, output.as_mut_ptr(), 3, double),
            DONE
        );
        assert_eq!(output, [2.0, 4.0, 6.0]);
    }

    #[test]
    fn an_input_and_an_output_that_overlap_are_refused() {
        let mut shared = [1u32, 2, 3, 4];
        let start = shared.as_mut_ptr();
        for (shift, count, expected) in
            [(0, 2, REFUSED), (2, 1, REFUSED), (4, 2, DONE), (0, 0, DONE)]
        {
            let input = start.cast::<u16>().wrapping_add(shift);
            assert_eq!(fill(input, count, start, 2, |_, _| true), expected);
        }
        let input = start.cast::<u16>().wrapping_add(3);
        assert_eq!(
            fill(input, 2, start.wrapping_add(2), 2, |_, _| true),
            REFUSED
        );
        assert_eq!(fill(input, 1, start.wrapping_add(2), 2, |_, _| true), DONE);
        assert_eq!(shared, [0; 4]);
    }

    #[test]
    fn a_buffer_that_was_never_written_is_filled_before_the_call() {
        let mut buffer = Box::<[u32; 4]>::new_uninit();
        let sum = |_: &[u8], output: &mut [u32]| {
            output[0] = output.iter().sum::<u32>() + 1;
            true
        };
        assert_eq!(
            fill([1].as_ptr(), 1, buffer.as_mut_ptr().cast(), 4, sum),
            DONE
        );
        assert_eq!(*unsafe { buffer.assume_init() }, [1, 0, 0, 0]);
    }

    #[test]
    fn each_of_two_inputs_is_checked() {
        let (words, mut shared) = ([1u16, 2], [3u32, 4, 5, 6]);
        let (start, free) = (shared.as_mut_ptr(), (words.as_ptr(), 2));
        let add = |words: &[u16], numbers: &[u32], output: &mut [u32]| {
            output[0] = u32::from(words[1]) + numbers[1];
            true
        };
        let ask = |first, second| fill_from_two(first, second, (start, 2), add);
        assert_eq!(ask(free, (start.wrapping_add(1).cast_const(), 2)), REFUSED);
        assert_eq!(
            ask((start.cast_const().cast(), 2), (start.wrapping_add(2), 2)),
            REFUSED
        );
        assert_eq!(ask(free, (null(), 2)), REFUSED);
        assert_eq!(
            ask(free, (start.wrapping_add(2).wrapping_byte_add(1), 1)),
            REFUSED
        );
        assert_eq!(ask(free, (start.wrapping_add(2), usize::MAX)), REFUSED);
        assert_eq!(shared, [3, 4, 5, 6]);
        let start = shared.as_mut_ptr();
        let second = (start.wrapping_add(2).cast_const(), 2);
        assert_eq!(fill_from_two(free, second, (start, 2), add), DONE);
        assert_eq!(shared, [8, 0, 5, 6]);
    }

    #[test]
    fn a_length_of_0_never_reads_the_pointer() {
        assert_eq!(state(without_provenance(1), 0), DONE);
        let empty = loom_spelling_words(without_provenance(2), 0);
        assert_eq!((empty.length, empty.state), (0, DONE));
        assert!(!loom_bridge_read(empty.id, null_mut(), 0));
        assert!(loom_bridge_read(empty.id, 1 as *mut u8, 0));
        assert!(loom_bridge_free(empty.id));
    }

    #[test]
    fn an_answer_goes_only_into_a_whole_buffer_until_it_is_freed() {
        let answer = loom_spelling_words([0x61, 0x62].as_ptr(), 2);
        let mut buffer = [7; 9];
        assert_eq!(answer.length, 8);
        assert!(!loom_bridge_read(answer.id, null_mut(), 8));
        for length in [0, 7, 9, isize::MAX as usize + 1, usize::MAX] {
            assert!(!loom_bridge_read(answer.id, buffer.as_mut_ptr(), length));
        }
        assert_eq!(buffer, [7; 9]);
        assert!(loom_bridge_read(answer.id, buffer.as_mut_ptr(), 8));
        assert_eq!(buffer, [0, 0, 0, 0, 2, 0, 0, 0, 7]);
        assert!(loom_bridge_free(answer.id));
        assert!(!loom_bridge_free(answer.id));
        assert!(!loom_bridge_read(answer.id, buffer.as_mut_ptr(), 8));
    }

    #[test]
    fn a_buffer_that_overlaps_the_answer_is_refused() {
        let answer = bytes(|| Some(vec![1, 2, 3, 4]));
        let kept = find::<Vec<u8>>(answer.id).unwrap();
        let start = kept.as_ptr().cast_mut();
        assert!(!loom_bridge_read(answer.id, start, 4));
        assert!(loom_bridge_free(answer.id));
    }

    #[test]
    fn an_answer_of_unknown_length_is_written_only_when_it_fits() {
        let (input, mut output, mut length) = ([3, 4], [7; 4], 9);
        let twice = |input: *const u8, count, place: Place| {
            send((input, count), place, |lent| {
                lent.map(|(input, write)| write(&[input, input].concat()))
            })
        };
        let (place, count) = (output.as_mut_ptr(), &raw mut length);
        assert_eq!(twice(input.as_ptr(), 2, (place, 3, count)), Some(false));
        assert_eq!((output, length), ([7; 4], 4));
        assert_eq!(twice(input.as_ptr(), 2, (place, 4, count)), Some(true));
        assert_eq!((output, length), ([3, 4, 3, 4], 4));
        assert_eq!(twice(null(), 0, (null_mut(), 0, count)), Some(true));
        assert_eq!(length, 0);
        for refused in [
            twice(null(), 1, (place, 4, count)),
            twice(input.as_ptr(), LONGEST_INPUT + 1, (place, 4, count)),
            twice(input.as_ptr(), 2, (null_mut(), 4, count)),
            twice(input.as_ptr(), 2, (place, usize::MAX, count)),
            twice(input.as_ptr(), 2, (place, 4, null_mut())),
            twice(input.as_ptr(), 2, (place, 4, count.wrapping_byte_add(1))),
            twice(place.wrapping_add(3), 1, (place, 4, count)),
            twice(count.cast_const().cast(), 1, (place, 4, count)),
            twice(input.as_ptr(), 2, (count.cast(), 4, count)),
        ] {
            assert_eq!(refused, None);
        }
        assert_eq!((output, length), ([3, 4, 3, 4], 0));
    }

    #[test]
    fn a_panic_becomes_an_error() {
        struct Fragile;
        impl Drop for Fragile {
            fn drop(&mut self) {
                panic!("a panic on purpose");
            }
        }
        let failed = guard(FAILED_ANSWER, || bytes(|| panic!("a panic on purpose")));
        assert_eq!(failed, FAILED_ANSWER);
        assert_eq!(guard(FAILED, || panic_any(Fragile)), FAILED);
        let fragile = keep(|_| 0, || Some(Fragile));
        assert!(!loom_bridge_free(fragile.id));
        assert!(find::<Fragile>(fragile.id).is_none());
        assert_eq!(state([0x61, 0x62].as_ptr(), 2), DONE);
    }
}

#[cfg(test)]
mod page_tests {
    use super::*;

    fn document() -> Vec<u8> {
        let hex = "4c4f4f4d040004000473697a6507236666303030300467726f770001010328000201010003010000030a06000101000001011100030a01000b00031411000502000001030000000700";
        (0..hex.len())
            .step_by(2)
            .map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap())
            .collect()
    }

    fn list(items: &[Vec<u8>]) -> Vec<u8> {
        let mut bytes = vec![6];
        bytes.extend_from_slice(&(items.len() as u32).to_le_bytes());
        for item in items {
            bytes.extend_from_slice(item);
        }
        bytes
    }

    fn int(n: i64) -> Vec<u8> {
        let mut b = vec![3];
        b.extend_from_slice(&n.to_le_bytes());
        b
    }
    fn packet(events: Vec<u8>, slots: Vec<u8>) -> Vec<u8> {
        let surface = list(&[
            int(100),
            int(80),
            int(0),
            int(1),
            int(1),
            int(0),
            vec![0],
            int(0),
        ]);
        let mut bytes = b"LPI1".to_vec();
        bytes.extend(list(&[surface, list(&[]), events, slots]));
        bytes
    }
    fn frame(answer: LoomBridgeAnswer) -> Vec<u8> {
        assert_eq!(answer.state, DONE);
        let mut bytes = vec![0; answer.length];
        assert!(loom_bridge_read(answer.id, bytes.as_mut_ptr(), bytes.len()));
        assert!(loom_bridge_free(answer.id));
        assert!(bytes.starts_with(b"LPF1"));
        bytes
    }
    #[test]
    fn native_pointer_key_and_accessibility_share_the_live_page() {
        let doc = [
            76, 79, 79, 77, 4, 0, 4, 0, 4, 116, 97, 112, 115, 8, 80, 114, 101, 115, 115, 32, 109,
            101, 3, 104, 105, 116, 0, 1, 1, 3, 0, 0, 1, 3, 1, 0, 0, 3, 2, 6, 0, 1, 1, 0, 0, 0, 1,
            17, 0, 5, 10, 0, 3, 160, 1, 11, 0, 3, 140, 1, 35, 3, 0, 49, 0, 5, 2, 48, 0, 5, 3, 0, 0,
            0, 0, 7, 0,
        ];
        let surface = list(&[
            int(350),
            int(660),
            int(0),
            int(1),
            int(1),
            int(8),
            int(4),
            int(0),
        ]);
        let packed = |fields: &[Vec<u8>]| {
            let mut data = b"LPI1".to_vec();
            data.extend(list(fields));
            data
        };
        let cfg = packed(&[surface.clone(), list(&[]), list(&[]), list(&[])]);
        let page = loom_page_open(doc.as_ptr(), doc.len(), 2, cfg.as_ptr(), cfg.len());
        assert_eq!(page.state, DONE);
        let read = |answer: LoomBridgeAnswer| {
            assert_eq!(answer.state, DONE);
            let mut bytes = vec![0; answer.length];
            assert!(loom_bridge_read(answer.id, bytes.as_mut_ptr(), bytes.len()));
            assert!(loom_bridge_free(answer.id));
            bytes
        };
        let ax = read(loom_page_accessibility(page.id));
        assert_eq!(&ax[..4], b"LPX1");
        assert_eq!(&ax[20..24], &1u32.to_le_bytes());
        assert!(ax.windows(8).any(|s| s == b"Press me"));
        let send = |events: &[Vec<u8>]| {
            let cfg = packed(&[
                surface.clone(),
                list(&[]),
                list(&[int(40), int(35), int(0)]),
                list(events),
            ]);
            loom_page_input(page.id, cfg.as_ptr(), cfg.len())
        };
        let count = || crate::with_page_snapshot(page.id, |s| s.session.state()[0]).unwrap();
        let event = |entries: &[i64]| list(&entries.iter().copied().map(int).collect::<Vec<_>>());
        assert_eq!(
            send(&[event(&[0, 40, 35, 1]), event(&[200])]).state,
            REFUSED
        );
        let down = event(&[0, 40, 35, 1]);
        let up = list(&[int(1), int(40), int(35), vec![0], vec![1]]);
        let hover = list(&[int(2), int(40), int(35), vec![0], vec![1]]);
        assert!(read(send(&[hover, down, up])).starts_with(b"LPU1"));
        assert_eq!(count(), loom_runtime::model::Value::Int(1));
        let mut key = vec![5, 6, 0, 0, 0];
        key.extend(b"return");
        read(send(&[list(&[int(5), vec![2]]), list(&[int(4), key])]));
        assert_eq!(count(), loom_runtime::model::Value::Int(2));
        read(send(&[list(&[
            int(3),
            int(40),
            int(35),
            int(0),
            int(-1),
            int(4),
            int(0),
            vec![2],
            int(0),
            vec![1],
        ])]));
        let coords = packed(&[int(40), int(35), int(40), int(35)]);
        let revision = crate::with_page_snapshot(page.id, |s| s.revision).unwrap();
        let activate =
            |rev| loom_page_accessibility_action(page.id, rev, 0, 0, coords.as_ptr(), coords.len());
        assert_eq!(activate(revision - 1).state, REFUSED);
        assert_eq!(count(), loom_runtime::model::Value::Int(2));
        assert!(read(activate(revision)).starts_with(b"LPF1"));
        assert_eq!(count(), loom_runtime::model::Value::Int(3));
        assert!(loom_bridge_free(page.id));
        assert_eq!(loom_page_accessibility(page.id).state, REFUSED);
    }

    #[test]
    fn host_palette_reaches_the_open_page_and_refreshes_in_place() {
        let doc = document();
        let palette = |red| {
            let mut record = vec![7, 1, 0, 0, 0, 7, 0, 0, 0];
            record.extend(b"surface");
            record.extend(list(&[int(red), int(0), int(1), int(1)]));
            let mut bytes = packet(list(&[]), list(&[]));
            bytes[5..9].copy_from_slice(&5u32.to_le_bytes());
            bytes.extend(record);
            bytes
        };
        let open = palette(0);
        let page = loom_page_open(doc.as_ptr(), doc.len(), 2, open.as_ptr(), open.len());
        assert_eq!(page.state, DONE);
        let colors = || {
            crate::with_page_snapshot(page.id, |s| {
                (
                    s.resources,
                    s.layout.theme.token("surface"),
                    s.layout.theme.token("background"),
                )
            })
            .unwrap()
        };
        let (revision, first, background) = colors();
        assert_eq!(first, [0., 0., 1., 1.]);
        assert_eq!(background, [1.; 4]);
        let invalid = palette(2);
        assert_eq!(
            loom_page_refresh_environment(page.id, invalid.as_ptr(), invalid.len()).state,
            REFUSED
        );
        assert_eq!(colors().0, revision);
        let refresh = palette(1);
        frame(loom_page_refresh_environment(
            page.id,
            refresh.as_ptr(),
            refresh.len(),
        ));
        assert_eq!(colors(), (revision + 1, [1., 0., 1., 1.], background));
        assert!(loom_bridge_free(page.id));
    }

    #[test]
    fn list_deltas_and_source_handlers_cross_the_same_page_turn() {
        let doc = [
            76, 79, 79, 77, 6, 0, 6, 0, 4, 114, 111, 119, 115, 4, 114, 101, 115, 116, 4, 116, 105,
            99, 107, 8, 116, 105, 109, 101, 46, 110, 111, 119, 8, 114, 101, 99, 101, 105, 118, 101,
            100, 1, 1, 2, 0, 2, 1, 8, 0, 6, 0, 3, 3, 0, 1, 4, 1, 1, 2, 0, 1, 1, 4, 5, 1, 0, 1, 17,
            0, 2, 10, 0, 3, 60, 11, 0, 3, 60, 0, 0, 1, 5, 1, 0, 1, 1, 0, 0, 7, 0, 0,
        ];
        let string = |s: &str| {
            let mut v = vec![5];
            v.extend((s.len() as u32).to_le_bytes());
            v.extend(s.as_bytes());
            v
        };
        let binding = list(&[string("time.now"), int(2), int(0), int(0), int(2)]);
        let cfg = packet(list(&[binding]), list(&[]));
        let page = loom_page_open(doc.as_ptr(), doc.len(), 2, cfg.as_ptr(), cfg.len());
        let generation = crate::with_page_snapshot(page.id, |s| match s.session.effects()[0] {
            loom_runtime::host::Effect::Subscribe { generation, .. } => generation as i64,
            _ => panic!("expected subscription"),
        })
        .unwrap();
        let delta = |ops: &[Vec<u8>]| list(&[int(7), int(0), string("rest"), vec![0], list(ops)]);
        let handler = |n| list(&[int(8), int(1), int(n), string("received"), list(&[int(42)])]);
        let send = |events: &[Vec<u8>]| {
            let commands = packet(list(events), list(&[]));
            loom_page_step(page.id, commands.as_ptr(), commands.len())
        };
        let insert = list(&[int(0), int(0), string("row")]);
        let invalid = list(&[int(2), string("row"), int(0), vec![0]]);
        assert_eq!(send(&[delta(&[insert.clone(), invalid])]).state, REFUSED);
        let result = frame(send(&[delta(&[insert]), handler(generation)]));
        assert!(result.windows(8).any(|s| s == b"received"));
        let state = crate::with_page_snapshot(page.id, |s| {
            let values = s.session.values();
            let loom_runtime::model::Value::Record(id) = s.session.state()[0] else {
                panic!()
            };
            let (_, fields) = values.record(id).unwrap();
            let loom_runtime::model::Value::List(rows) = fields[0] else {
                panic!()
            };
            values
                .list(rows)
                .unwrap()
                .iter()
                .map(|&v| values.text(v).unwrap())
                .collect::<Vec<_>>()
        })
        .unwrap();
        assert_eq!(state, ["row"]);
        let stale = send(&[handler(generation + 1)]);
        assert_eq!((stale.id, stale.state), (0, DONE));
        assert!(loom_bridge_free(page.id));
    }

    #[test]
    fn a_host_turn_returns_only_scheduling_and_effects_and_reuses_an_idle_frame() {
        let doc = [
            76, 79, 79, 77, 4, 0, 4, 0, 5, 99, 111, 117, 110, 116, 12, 115, 99, 114, 101, 101, 110,
            82, 101, 115, 117, 108, 116, 4, 115, 105, 122, 101, 0, 1, 1, 3, 40, 0, 2, 1, 1, 0, 1,
            2, 0, 1, 2, 0, 0, 1, 4, 2, 1, 0, 1, 17, 0, 2, 10, 1, 0, 11, 0, 3, 40, 0, 0, 1, 3, 1, 0,
            0, 7, 0,
        ];
        let cfg = packet(list(&[]), list(&[]));
        let page = loom_page_open(doc.as_ptr(), doc.len(), 2, cfg.as_ptr(), cfg.len());
        let read = |answer: LoomBridgeAnswer| {
            assert_eq!(answer.state, DONE);
            let mut bytes = vec![0; answer.length];
            assert!(loom_bridge_read(answer.id, bytes.as_mut_ptr(), bytes.len()));
            assert!(loom_bridge_free(answer.id));
            bytes
        };
        let initial = read(loom_page_turn(page.id, std::ptr::null(), 0));
        assert!(initial.starts_with(b"LPH1"));
        assert_eq!(&initial[28..], &[0; 6]);
        let mut handler = vec![5, 4, 0, 0, 0];
        handler.extend(b"size");
        let turn = packet(
            list(&[list(&[int(1), handler, list(&[int(52)])])]),
            list(&[]),
        );
        let next = read(loom_page_turn(page.id, turn.as_ptr(), turn.len()));
        let mut effects = vec![1, 0, 0, 0, 3, 12, 0, 0, 0];
        effects.extend(b"screenResult");
        effects.extend(1u32.to_le_bytes());
        effects.extend(int(52));
        assert_eq!(&next[30..], effects);
        let display = frame(loom_page_frame(page.id));
        assert_eq!(&display[4..30], &next[4..30]);
        let mut idle = b"LPI0".to_vec();
        idle.extend(0f64.to_le_bytes());
        let idle = loom_page_turn(page.id, idle.as_ptr(), idle.len());
        assert_eq!((idle.id, idle.length, idle.state), (0, 0, DONE));
        assert!(loom_bridge_free(page.id));
    }

    #[test]
    fn host_observations_share_the_frame_revision_and_preserve_page_state() {
        let doc = document();
        let cfg = packet(list(&[]), list(&[list(&[int(0), int(40)])]));
        let page = loom_page_open(doc.as_ptr(), doc.len(), 2, cfg.as_ptr(), cfg.len());
        let observe = |slots: &[Vec<u8>]| {
            let mut request = b"LPI1".to_vec();
            request.extend(list(&[vec![2], list(slots)]));
            loom_page_observe(page.id, request.as_ptr(), request.len())
        };
        let read = || {
            let ans = observe(&[int(0)]);
            assert_eq!(ans.state, DONE);
            let mut data = vec![0; ans.length];
            assert!(loom_bridge_read(ans.id, data.as_mut_ptr(), data.len()));
            assert!(loom_bridge_free(ans.id));
            data
        };
        let first = read();
        assert!(first.starts_with(b"LPO1"));
        assert!(first.ends_with(&int(40)));
        assert_eq!(observe(&[int(-1)]).state, REFUSED);
        assert_eq!(read(), first);
        let update = packet(list(&[list(&[int(0), int(0), int(51)])]), list(&[]));
        frame(loom_page_step(page.id, update.as_ptr(), update.len()));
        let next = read();
        assert!(next.ends_with(&int(51)));
        assert_ne!(first[4..12], next[4..12]);
        assert!(loom_bridge_free(page.id));
        assert_eq!(observe(&[]).state, REFUSED);
    }

    #[test]
    fn pages_share_a_language_table_and_can_switch_independently() {
        let doc = [
            76, 79, 79, 77, 4, 0, 3, 0, 4, 110, 97, 109, 101, 5, 84, 105, 116, 108, 101, 0, 1, 1,
            5, 2, 0, 1, 2, 1, 0, 9, 13, 1, 0, 1, 17, 0, 1, 48, 1, 0, 0, 0, 0, 0, 7, 0,
        ];
        let table = |translation: &str| {
            let mut bytes = b"LPI1".to_vec();
            bytes.extend_from_slice(&[7, 1, 0, 0, 0, 5, 0, 0, 0]);
            bytes.extend_from_slice(b"Title");
            bytes.push(5);
            bytes.extend_from_slice(&(translation.len() as u32).to_le_bytes());
            bytes.extend_from_slice(translation.as_bytes());
            let answer = loom_page_translations(bytes.as_ptr(), bytes.len());
            assert_eq!(answer.state, DONE);
            answer.id
        };
        let table_id = table("Chats");
        let mut cfg = packet(list(&[]), list(&[]));
        cfg[5..9].copy_from_slice(&7u32.to_le_bytes());
        cfg.extend(list(&[]));
        cfg.extend(list(&[]));
        cfg.extend(int(table_id as i64));
        let open = || loom_page_open(doc.as_ptr(), doc.len(), 2, cfg.as_ptr(), cfg.len());
        let first = open();
        let second = open();
        assert_eq!((first.state, second.state), (DONE, DONE));
        assert!(loom_bridge_free(table_id));
        assert_eq!(open().state, REFUSED);
        let in_language = |id, expected: &[u8]| {
            frame(loom_page_frame(id))
                .windows(expected.len())
                .any(|w| w == expected)
        };
        assert!(in_language(first.id, b"Chats"));
        let other = table("Discussions");
        let mut refresh = packet(list(&[]), list(&[]));
        refresh[5..9].copy_from_slice(&5u32.to_le_bytes());
        refresh.extend(int(other as i64));
        let updated = frame(loom_page_refresh_environment(
            first.id,
            refresh.as_ptr(),
            refresh.len(),
        ));
        assert!(updated.windows(11).any(|w| w == b"Discussions"));
        assert!(loom_bridge_free(other));
        assert!(in_language(second.id, b"Chats"));
        assert!(loom_bridge_free(first.id) && loom_bridge_free(second.id));
    }

    #[test]
    fn native_number_fields_survive_open_and_can_be_supplied_with_a_state_change() {
        let doc = [
            0x4c, 0x4f, 0x4f, 0x4d, 7, 0, 2, 0, 1, 0x6e, 0, 0, 1, 1, 3, 0x8e, 0xda, 0x96, 1, 0, 1,
            2, 1, 0, 9, 55, 1, 0, 1, 17, 0, 1, 48, 1, 0, 0, 0, 0, 0, 7, 0, 0,
        ];
        let format_row = |n, value: &str| {
            let mut text = vec![5];
            text.extend_from_slice(&(value.len() as u32).to_le_bytes());
            text.extend_from_slice(value.as_bytes());
            list(&[int(55), list(&[int(n)]), list(&[text])])
        };
        let extended = |events, formats| {
            let mut bytes = packet(events, list(&[]));
            bytes[5..9].copy_from_slice(&6u32.to_le_bytes());
            bytes.extend(list(&[]));
            bytes.extend(formats);
            bytes
        };
        let cfg = extended(list(&[]), list(&[]));
        let req = loom_page_requirements(doc.as_ptr(), doc.len(), 2, cfg.as_ptr(), cfg.len());
        assert_eq!(req.state, DONE);
        let mut query = vec![0; req.length];
        assert!(loom_bridge_read(req.id, query.as_mut_ptr(), query.len()));
        assert!(loom_bridge_free(req.id));
        let mut expected = b"LPB1\x01\0\0\0\x37\x01\0\0\0".to_vec();
        expected.extend(int(1234567));
        assert_eq!(query, expected);
        let cfg = extended(list(&[]), list(&[format_row(1234567, "1,234,567")]));
        let page = loom_page_open(doc.as_ptr(), doc.len(), 2, cfg.as_ptr(), cfg.len());
        assert_eq!(page.state, DONE);
        drop(cfg);
        let initial = frame(loom_page_frame(page.id));
        assert!(initial.windows(9).any(|v| v == b"1,234,567"));
        let set = list(&[list(&[int(0), int(0), int(7654321)])]);
        let row = format_row(7654321, "7,654,321");
        let invalid = extended(set.clone(), list(&[row.clone(), row.clone()]));
        let rejected = loom_page_step(page.id, invalid.as_ptr(), invalid.len());
        assert_eq!(rejected.state, REFUSED);
        assert_eq!(initial, frame(loom_page_frame(page.id)));
        let update = extended(set, list(&[row]));
        let changed = frame(loom_page_step(page.id, update.as_ptr(), update.len()));
        assert!(changed.windows(9).any(|v| v == b"7,654,321"));
        let refreshed = packet(list(&[]), list(&[format_row(7654321, "7.654.321")]));
        let refreshed = frame(loom_page_refresh_environment(
            page.id,
            refreshed.as_ptr(),
            refreshed.len(),
        ));
        assert!(refreshed.windows(9).any(|v| v == b"7.654.321"));
        assert!(!refreshed.windows(9).any(|v| v == b"7,654,321"));
        assert!(loom_bridge_free(page.id));
    }

    #[test]
    fn a_preparation_batch_can_supply_a_native_library_reply() {
        let hex = "4c4f4f4d09000600086d656173757265640c746578742e6d65617375726501330473697a6507236666303030300000010100010202080005030003160c01040d000200030004000302060d040005030003160c01040d00020101000001011100040a01000b000318110005050b070000000000070000";
        let doc: Vec<_> = (0..hex.len())
            .step_by(2)
            .map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap())
            .collect();
        let surface = list(&[
            int(90),
            int(60),
            int(0),
            int(1),
            int(1),
            int(0),
            vec![0],
            int(0),
        ]);
        let base = [surface, list(&[]), list(&[]), list(&[])];
        let packed = |fields: &[Vec<u8>]| {
            let mut data = b"LPI1".to_vec();
            data.extend(list(fields));
            data
        };
        let answer = |cfg: &[u8]| {
            let answer =
                loom_page_requirements(doc.as_ptr(), doc.len(), 2, cfg.as_ptr(), cfg.len());
            assert_eq!(answer.state, DONE);
            let mut bytes = vec![0; answer.length];
            assert!(loom_bridge_read(answer.id, bytes.as_mut_ptr(), bytes.len()));
            assert!(loom_bridge_free(answer.id));
            bytes
        };
        let request = answer(&packed(&base));
        assert_eq!(&request[..8], b"LPQ1\x01\x00\x00\x00");
        let mut fields = base.to_vec();
        let mut name = vec![5];
        name.extend(&request[8..24]);
        let mut args = vec![6];
        args.extend(&request[24..]);
        fields.push(list(&[list(&[
            name,
            args,
            list(&[int(12), int(15), int(1)]),
        ])]));
        let cfg = packed(&fields);
        assert_eq!(answer(&cfg), b"LPM1\0\0\0\0");
        let page = loom_page_open(doc.as_ptr(), doc.len(), 2, cfg.as_ptr(), cfg.len());
        assert_eq!(page.state, DONE);
        drop(cfg);
        assert!(
            crate::with_page_snapshot(page.id, |s| {
                assert!(matches!(
                    s.session.state()[0],
                    loom_runtime::model::Value::List(_)
                ));
                assert_eq!(loom_page_frame(page.id).state, REFUSED);
                assert!(crate::with_page_snapshot(page.id, |_| ()).is_none());
            })
            .is_some()
        );
        assert!(loom_bridge_free(page.id));
        assert!(crate::with_page_snapshot(page.id, |_| ()).is_none());
    }

    #[test]
    fn a_c_page_keeps_its_state_across_events_and_rejects_bad_packets() {
        for access in [0, 2] {
            let config = packet(list(&[]), list(&[]));
            let doc = document();
            let page = loom_page_open(
                doc.as_ptr(),
                doc.len(),
                access,
                config.as_ptr(),
                config.len(),
            );
            assert_eq!(page.state, DONE);
            let vectors = loom_page_vectors(page.id);
            assert_eq!(vectors.state, DONE);
            let mut table = vec![0; vectors.length];
            assert!(loom_bridge_read(
                vectors.id,
                table.as_mut_ptr(),
                table.len()
            ));
            assert_eq!(table, b"LPV1\0\0\0\0");
            assert!(loom_bridge_free(vectors.id));
            drop(doc);
            let first = frame(loom_page_frame(page.id));
            let mut idle = b"LPI0".to_vec();
            idle.extend_from_slice(&0f64.to_le_bytes());
            let same = loom_page_step(page.id, idle.as_ptr(), idle.len());
            assert_eq!((same.id, same.length, same.state), (0, 0, DONE));
            let change = packet(list(&[list(&[int(0), int(0), int(36)])]), list(&[]));
            assert_eq!(
                loom_page_step(page.id, change.as_ptr(), change.len() - 1).state,
                REFUSED
            );
            let next = frame(loom_page_step(page.id, change.as_ptr(), change.len()));
            assert_eq!(first[4..12], next[4..12]);
            assert_ne!(first[12..20], next[12..20]);
            assert_ne!(first[30..], next[30..]);
            assert_eq!(next, frame(loom_page_frame(page.id)));
            let change = packet(list(&[list(&[int(0), int(0), int(47)])]), list(&[]));
            let advanced = loom_page_advance(page.id, change.as_ptr(), change.len());
            assert_eq!((advanced.id, advanced.length, advanced.state), (0, 0, DONE));
            assert_eq!(
                crate::with_page_snapshot(page.id, |s| s.session.state()[0]),
                Some(loom_runtime::model::Value::Int(47))
            );
            assert!(loom_bridge_free(page.id));
            assert_eq!(loom_page_frame(page.id).state, REFUSED);
        }
    }
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_bgra(
    width: usize,
    height: usize,
    stride: usize,
    pixels: *const u8,
    length: usize,
) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        lend(pixels, length, |pixels| {
            crate::picture::upload(width, height, stride, pixels)
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_draw(
    width: usize,
    height: usize,
    opaque: bool,
    program: *const f64,
    count: usize,
    images: *const u64,
    image_count: usize,
) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        picture_program(
            crate::picture::Destination::Empty(width, height),
            opaque,
            program,
            count,
            images,
            image_count,
        )
    })
}

fn picture_program(
    destination: crate::picture::Destination,
    opaque: bool,
    program: *const f64,
    count: usize,
    images: *const u64,
    image_count: usize,
) -> LoomBridgeAnswer {
    lend(program, count, |program| {
        lend(images, image_count, |images| {
            crate::picture::draw(
                destination,
                opaque,
                if count == 0 { Some(&[]) } else { program },
                if image_count == 0 { Some(&[]) } else { images },
            )
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_paint(
    id: u64,
    opaque: bool,
    clip: crate::picture::ClipBounds,
    mask: *const f32,
    mask_count: usize,
    program: *const f64,
    count: usize,
    images: *const u64,
    image_count: usize,
) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        lend(mask, mask_count, |mask| {
            if mask_count != 0 && mask.is_none() {
                return FAILED_ANSWER;
            }
            picture_program(
                crate::picture::Destination::Clipped(id, clip, mask.filter(|_| mask_count > 0)),
                opaque,
                program,
                count,
                images,
                image_count,
            )
        })
    })
}

fn readable_empty<T>(data: *const T, count: usize) -> *const T {
    if count == 0 {
        NonNull::dangling().as_ptr()
    } else {
        data
    }
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_draw_into(
    rows: crate::picture::Rows,
    opaque: bool,
    program: *const f64,
    count: usize,
    images: *const u64,
    image_count: usize,
    output: *mut u8,
    length: usize,
) -> bool {
    guard(false, || {
        rows.holds(length)
            && fill_from_two(
                (readable_empty(program, count), count),
                (readable_empty(images, image_count), image_count),
                (output, length),
                |program, ids, cleared| {
                    crate::picture::with_images(ids, |images| {
                        rows.draw(opaque, program, images, cleared)
                    })
                    .unwrap_or(false)
                },
            ) == DONE
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_draw_one(
    rows: crate::picture::Rows,
    opaque: bool,
    program: *const f64,
    count: usize,
    source: crate::picture::Rows,
    pixels: *const u8,
    pixel_count: usize,
    output: *mut u8,
    length: usize,
) -> bool {
    guard(false, || {
        rows.holds(length)
            && source.holds(pixel_count)
            && fill_from_two(
                (readable_empty(program, count), count),
                (pixels, pixel_count),
                (output, length),
                |program, pixels, cleared| {
                    loom_render::picture::PictureImage::new(
                        pixels,
                        source.width,
                        source.height,
                        source.stride,
                    )
                    .is_some_and(|image| rows.draw(opaque, program, &[image], cleared))
                },
            ) == DONE
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_coverage(
    width: usize,
    height: usize,
    even_odd: bool,
    program: *const f64,
    count: usize,
    output: *mut f32,
    length: usize,
) -> bool {
    guard(false, || {
        use loom_render::picture::PictureBitmap;
        let size = [width, height];
        if PictureBitmap::byte_count(size).map(|n| n / 4) != Ok(length) {
            return false;
        }
        let program = readable_empty(program, count);
        fill(program, count, output, length, |program, output| {
            let Ok(values) = PictureBitmap::coverage(size, even_odd, program) else {
                return false;
            };
            output.copy_from_slice(&values);
            true
        }) == DONE
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_read(id: u64, output: *mut u8, length: usize) -> bool {
    guard(false, || {
        let Some(bitmap) = find::<loom_render::picture::PictureBitmap>(id) else {
            return false;
        };
        let pixels = bitmap.bgra();
        pixels.len() == length && fill(pixels.as_ptr(), length, output, length, read) == DONE
    })
}

#[cfg(test)]
mod picture_tests {
    use super::*;

    #[test]
    fn immediate_pictures_write_padded_rows_and_refuse_aliases() {
        use crate::picture::Rows;
        let rows = Rows {
            width: 1,
            height: 2,
            stride: 8,
        };
        let mut result = [9; 16];
        assert!(loom_picture_draw_into(
            rows,
            true,
            null(),
            0,
            null(),
            0,
            result.as_mut_ptr(),
            16
        ));
        assert_eq!(
            result,
            [0, 0, 0, 255, 0, 0, 0, 255, 0, 0, 0, 255, 0, 0, 0, 255]
        );
        assert!(!loom_picture_draw_one(
            rows,
            false,
            null(),
            0,
            rows,
            result.as_ptr(),
            16,
            result.as_mut_ptr(),
            16
        ));
        assert!(!loom_picture_draw_into(
            rows,
            false,
            null(),
            0,
            null(),
            0,
            result.as_mut_ptr(),
            8
        ));
        let bgra = [5; 16];
        assert!(loom_picture_draw_one(
            rows,
            false,
            null(),
            0,
            rows,
            bgra.as_ptr(),
            16,
            result.as_mut_ptr(),
            16
        ));
        assert_eq!(result, [0; 16]);
    }

    #[test]
    fn joined_picture_masks_preserve_fractional_edges_and_winding() {
        let place = [1., 0., 0., 1., 0., 0.];
        let bounds = [0.25, 0., 2., 1., 1.125, 0.5, 1.75, 1.];
        let mut shape = Vec::from(place);
        shape.extend(place);
        shape.push(0.);
        shape.extend(bounds);
        shape.extend(&bounds[..4]);
        let mut coverage = [0.; 2];
        let draw = |program: &[f64], odd, values: &mut [f32]| {
            loom_picture_coverage(
                2,
                1,
                odd,
                program.as_ptr(),
                program.len(),
                values.as_mut_ptr(),
                values.len(),
            )
        };
        assert!(draw(&shape, false, &mut coverage));
        assert_eq!(coverage, [0.75, 1.]);
        shape.extend_from_within(..);
        assert!(draw(&shape, true, &mut coverage));
        assert_eq!(coverage, [0., 0.]);
        assert!(!draw(&shape, false, &mut coverage[..1]));
        assert!(!draw(&shape[..5], false, &mut coverage));
        assert!(loom_picture_coverage(
            2,
            1,
            false,
            null(),
            0,
            coverage.as_mut_ptr(),
            2
        ));
        assert_eq!(coverage, [0., 0.]);
    }

    #[test]
    fn incremental_paint_preserves_the_source_and_checks_mask_bounds() {
        let original = [0, 0, 0, 255, 0, 0, 0, 255];
        let start = loom_picture_bgra(2, 1, 8, original.as_ptr(), 8);
        let mut program = vec![0., 1., 1., 1., 1., 0., 0., 1.];
        for _ in 0..2 {
            program.extend([1., 0., 0., 1., 0., 0.]);
        }
        program.extend([0., 0., 0., 2., 1., 1., 0.5, 2., 1., 0., 0., 2., 1.]);
        let mask = [1.0, 0.5];
        let clip = crate::picture::ClipBounds {
            first_column: 1,
            end_column: 2,
            first_row: 0,
            end_row: 1,
            crisp: true,
        };
        let paint = |count| {
            loom_picture_paint(
                start.id,
                false,
                clip,
                mask.as_ptr(),
                count,
                program.as_ptr(),
                program.len(),
                std::ptr::null(),
                0,
            )
        };
        assert_eq!(paint(1).state, REFUSED);
        let painted = paint(2);
        assert_eq!(painted.state, DONE);
        let mut bytes = [0; 8];
        assert!(loom_picture_read(start.id, bytes.as_mut_ptr(), 8));
        assert_eq!(bytes, original);
        assert!(loom_picture_read(painted.id, bytes.as_mut_ptr(), 8));
        assert_eq!(bytes, [0, 0, 0, 255, 128, 0, 0, 255]);
        assert!(loom_bridge_free(start.id));
        assert!(loom_bridge_free(painted.id));
    }

    #[test]
    fn pictures_have_typed_lifetimes_and_packed_rows() {
        let bgra = [3, 2, 1, 4, 9, 9, 7, 6, 5, 8, 9, 9];
        let image = loom_picture_bgra(1, 2, 6, bgra.as_ptr(), bgra.len());
        assert_eq!((image.state, image.length), (DONE, 8));
        let mut packed = [0; 8];
        assert!(loom_picture_read(
            image.id,
            packed.as_mut_ptr(),
            packed.len()
        ));
        assert_eq!(packed, [3, 2, 1, 4, 7, 6, 5, 8]);
        let blank = loom_picture_draw(1, 1, true, std::ptr::null(), 0, &image.id, 1);
        assert_eq!(blank.state, DONE);
        assert!(loom_bridge_free(image.id));
        assert!(!loom_picture_read(
            image.id,
            packed.as_mut_ptr(),
            packed.len()
        ));
        assert_eq!(
            loom_picture_draw(1, 1, false, std::ptr::null(), 0, &image.id, 1).state,
            REFUSED
        );
        assert!(!loom_picture_read(
            blank.id,
            packed.as_mut_ptr(),
            packed.len()
        ));
        assert!(loom_picture_read(blank.id, packed.as_mut_ptr(), 4));
        assert_eq!(&packed[..4], &[0, 0, 0, 255]);
        assert!(loom_bridge_free(blank.id));
        assert_eq!(
            loom_picture_draw(8193, 1, false, std::ptr::null(), 0, std::ptr::null(), 0).state,
            REFUSED
        );
    }
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_layer_open(frame: crate::picture_layer::Rect) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || crate::picture_layer::open(frame))
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_layer_image(
    id: u64,
    image: u64,
    frame: crate::picture_layer::Rect,
    transform: crate::picture_layer::Transform,
    flags: u32,
    tint: u32,
    clip: crate::picture_layer::Corners,
) -> bool {
    guard(false, || {
        crate::picture_layer::image(id, image, frame, transform, flags, tint, clip)
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_layer_fill(
    id: u64,
    transform: crate::picture_layer::Transform,
    outer: crate::picture_layer::Corners,
    hole: bool,
    inner: crate::picture_layer::Corners,
    color: crate::picture_layer::Pixel,
) -> bool {
    guard(false, || {
        crate::picture_layer::fill(id, transform, outer, hole, inner, color)
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_layer_image_color(
    id: u64,
    bitmap: u64,
    frame: crate::picture_layer::Rect,
    transform: crate::picture_layer::Transform,
    flags: u32,
    tint: crate::picture_layer::Pixel,
    clip: crate::picture_layer::Corners,
) -> bool {
    guard(false, || {
        crate::picture_layer::image_color(id, bitmap, frame, transform, flags, tint, clip)
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_layer_gradient(
    id: u64,
    transform: crate::picture_layer::Transform,
    clip: crate::picture_layer::Corners,
    line: crate::picture_layer::GradientLine,
    rgba: *const f32,
    components: usize,
    places: *const f64,
    stops: usize,
) -> bool {
    guard(false, || {
        lend(readable_empty(rgba, components), components, |colors| {
            lend(readable_empty(places, stops), stops, |places| {
                colors.zip(places).is_some_and(|(colors, places)| {
                    crate::picture_layer::gradient(id, transform, clip, line, colors, places)
                })
            })
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_layer_path(
    id: u64,
    transform: crate::picture_layer::Transform,
    style: crate::picture_layer::PathStyle,
    program: *const f64,
    count: usize,
) -> bool {
    guard(false, || {
        lend(readable_empty(program, count), count, |program| {
            program.is_some_and(|p| crate::picture_layer::path(id, transform, style, p))
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_layer_corners(
    id: u64,
    transform: crate::picture_layer::Transform,
    clip: crate::picture_layer::Corners,
) -> bool {
    guard(false, || crate::picture_layer::corners(id, transform, clip))
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_layer_group(id: u64, operation: u32, opacity: f32) -> bool {
    guard(false, || {
        crate::picture_layer::group(id, operation, opacity)
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_layer_bitmap(id: u64) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || crate::picture_layer::bitmap(id))
}
