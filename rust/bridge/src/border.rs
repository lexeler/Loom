#![allow(unsafe_code)]

use crate::{
    DONE, FAILED, FAILED_ANSWER, LoomBridgeAnswer, REFUSED, clock, find, free, read, spelling, svg,
};
use std::{
    mem::forget,
    panic::{AssertUnwindSafe, catch_unwind},
    ptr::NonNull,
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
extern "C" fn loom_svg_compile(
    source: *const u8,
    length: usize,
    limits: *const u64,
    count: usize,
) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        lend(source, length, |source| {
            lend(limits, count, |limits| svg::compile(source, limits))
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_clock_timeline_new() -> u64 {
    guard(0, clock::create)
}

#[unsafe(no_mangle)]
extern "C" fn loom_clock_timeline_free(handle: u64) -> bool {
    guard(false, || clock::destroy(handle))
}

#[unsafe(no_mangle)]
extern "C" fn loom_clock_timeline_step(
    handle: u64,
    input: *const u64,
    count: usize,
    output: *mut u64,
    length: usize,
) -> u32 {
    fill(input, count, output, length, |input, output| {
        clock::step(handle, input, output)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{bytes, keep};
    use std::{
        panic::panic_any,
        ptr::{null, null_mut, without_provenance},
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
