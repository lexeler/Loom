#![allow(unsafe_code)]

use crate::audio::{self, LoomAudioBounds, LoomAudioResult};
use crate::mac_display::fits::{self, BitmapInfo, Placement};
use crate::vectors::LoomVectorPoint;
use loom_vectors::geometry::Rect as LoomVectorRect;
use crate::{
    DONE, FAILED, FAILED_ANSWER, LoomBridgeAnswer, REFUSED, REFUSED_ANSWER,
    asset_values::{self, LoomAssetLimits},
    bytes, clock, find, free, gltf,
    pixels, radial, read, shader, shapes, signatures, spelling, split, svg, text_tools,
    wire_bytes,
};
use loom_asset_values::document::{Limits, read as read_document};
use loom_physics_2d::Kernels;
use loom_spelling::Turn;
use std::{
    mem::forget,
    panic::{AssertUnwindSafe, catch_unwind},
    ptr::NonNull,
    slice,
    time::Duration,
};

const LONGEST_INPUT: usize = 64 * 1024 * 1024;

trait Number: Copy {}

macro_rules! numbers {
    ($($number:ty)*) => { $(impl Number for $number {})* };
}

numbers!(usize u8 u16 u32 u64 i8 i16 i32 i64 f32 f64);

use crate::reels::{self, LoomReel, LoomReelAsk};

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
    if length != 0 && is_whole(data, length) {
        unsafe { data.write_bytes(0, length) };
    }
    lend_written(data, length, work)
}

fn lend_written<T: Number, R>(
    data: *mut T,
    length: usize,
    work: impl FnOnce(Option<&mut [T]>) -> R,
) -> R {
    if length == 0 {
        work((!data.is_null()).then_some(&mut []))
    } else {
        work(is_whole(data, length).then(|| unsafe { slice::from_raw_parts_mut(data, length) }))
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
    fill_from_two(
        (input, count),
        (no_input(), 0),
        (output, length),
        |input, _, output| work(input, output),
    )
}

fn no_input() -> *const u8 {
    NonNull::dangling().as_ptr()
}

fn fill_from_two<I: Number, J: Number, O: Number>(
    first: (*const I, usize),
    second: (*const J, usize),
    output: (*mut O, usize),
    work: impl FnOnce(&[I], &[J], &mut [O]) -> bool,
) -> u32 {
    let work = |first: &[I], second: &[J], _: &[u8], _: [&[u8]; 0], output: &mut [O]| work(first, second, output);
    pass(first, second, (no_input(), 0), [], output, true, work)
}

fn change<I: Number, J: Number, K: Number, O: Number>(
    first: (*const I, usize),
    second: (*const J, usize),
    third: (*const K, usize),
    output: (*mut O, usize),
    work: impl FnOnce(&[I], &[J], &[K], &mut [O]) -> bool,
) -> u32 {
    let work = |first: &[I], second: &[J], third: &[K], _: [&[u8]; 0], output: &mut [O]| {
        work(first, second, third, output)
    };
    pass(first, second, third, [], output, false, work)
}

fn pass<I: Number, J: Number, K: Number, O: Number, const N: usize>(
    (first, count): (*const I, usize),
    (second, second_count): (*const J, usize),
    (third, third_count): (*const K, usize),
    buffers: [(*const u8, usize); N],
    (output, length): (*mut O, usize),
    empties: bool,
    work: impl FnOnce(&[I], &[J], &[K], [&[u8]; N], &mut [O]) -> bool,
) -> u32 {
    guard(FAILED, || {
        if overlaps(first, count, output, length)
            || overlaps(second, second_count, output, length)
            || overlaps(third, third_count, output, length)
            || buffers
                .iter()
                .any(|&(p, n)| !is_whole(p, n) || overlaps(p, n, output, length))
        {
            return REFUSED;
        }
        lend(first, count, |first| {
            lend(second, second_count, |second| {
                lend(third, third_count, |third| {
                    let (Some(first), Some(second), Some(third)) = (first, second, third) else {
                        return REFUSED;
                    };
                    let slices = buffers.map(|(p, n)| {
                        if n == 0 {
                            &[][..]
                        } else {
                            unsafe { slice::from_raw_parts(p, n) }
                        }
                    });
                    let finish = |output: Option<&mut [O]>| {
                        let is_done =
                            output.is_some_and(|output| work(first, second, third, slices, output));
                        if is_done { DONE } else { REFUSED }
                    };
                    if empties {
                        lend_mut(output, length, finish)
                    } else {
                        lend_written(output, length, finish)
                    }
                })
            })
        })
    })
}

fn lend_short<R>(data: *const u8, length: usize, work: impl FnOnce(Option<&[u8]>) -> R) -> R {
    match length {
        0 => work(Some(&[])),
        1..=LONGEST_INPUT => lend(data, length, work),
        _ => work(None),
    }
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
pub extern "C" fn loom_bridge_read(id: u64, buffer: *mut u8, length: usize) -> bool {
    guard(false, || {
        if crate::page::host::is_fast_id(id) {
            return crate::page::host::with_fast_request(id, |bytes| {
                bytes.len() == length
                    && fill(bytes.as_ptr(), bytes.len(), buffer, length, read) == DONE
            })
            .unwrap_or(false);
        }
        crate::with::<Vec<u8>, _>(id, |bytes| {
            bytes.len() == length && fill(bytes.as_ptr(), bytes.len(), buffer, length, read) == DONE
        })
        .unwrap_or(false)
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_bridge_read_numbers(id: u64, buffer: *mut u32, count: usize) -> bool {
    guard(false, || {
        crate::with::<Vec<u8>, _>(id, |bytes| {
            bytes.len() / 4 == count
                && fill(
                    bytes.as_ptr(),
                    bytes.len(),
                    buffer,
                    count,
                    crate::read_numbers,
                ) == DONE
        })
        .unwrap_or(false)
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn loom_bridge_free(id: u64) -> bool {
    guard(false, || free(id))
}

crate::border! {
    fill loom_color_parse = crate::page::color::parse;
    fill loom_markdown_parse = crate::markdown::parse;
    fill loom_markdown_runs = crate::markdown::runs;
}

crate::border! {
    answer loom_page_fill = crate::page::fill;
    answer loom_compiler_highlight = crate::compiler::highlight;
    answer loom_code_literal = crate::code_editor::literal;
    answer loom_cli_move = crate::language_server::plan_move;
    answer loom_cli_request = crate::language_server::request;
    answer loom_completion_index = crate::compiler::editor::index;
    answer loom_doc_index = crate::compiler::documentation::index;
    answer loom_doc_query = crate::compiler::documentation::query;
    answer loom_shader_source = crate::shader::metal_source;
    answer loom_shader_diagnostic = crate::shader::metal_diagnostic;
    answer loom_page_compile_plan = crate::page::compile_plan;
    answer loom_color_transform = crate::page::color::transform;
    answer loom_property_aliases = crate::page::style::aliases;
    answer loom_markdown_rich = crate::markdown::rich;
    answer loom_spans_parse = crate::page::spans::parse;
    answer loom_text_feature_tags = crate::page::fonts::features;
    answer loom_text_weights = crate::page::fonts::weights;
    answer loom_markdown_template = crate::markdown::template;
    answer loom_markdown_insert = crate::markdown::insert;
    answer loom_markdown_substitute = crate::markdown::substitute;
}

#[unsafe(no_mangle)]
extern "C" fn loom_compiler_run(call: Option<crate::page::host::Call>) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || compiler_call(call, crate::compiler::request))
}

crate::border! {
    answer loom_screen_inputs = crate::compiler::screens::inputs;
}

fn compiler_call(
    call: Option<crate::page::host::Call>,
    run: impl FnOnce(&[u8], &dyn Fn(u32, Vec<u8>) -> Option<Vec<u8>>) -> Option<Vec<u8>>,
) -> LoomBridgeAnswer {
    crate::bytes(|| {
        let host = crate::page::host::Asker::new(0, call?);
        let input = host.ask_with(0, &mut Vec::new(), |bytes| Some(bytes.to_vec()))?;
        run(&input, &|kind, mut request| {
            host.ask_with(kind, &mut request, |bytes| Some(bytes.to_vec()))
        })
    })
}

crate::border! {
    answer loom_editor_open = crate::text_editor::open;
    answer loom_editor_lay = crate::text_editor::lay;
    answer loom_editor_move = crate::text_editor::moved;
    answer loom_editor_delete = crate::text_editor::erased;
    answer loom_editor_hit = crate::text_editor::hit;
    answer loom_editor_frames = crate::text_editor::frames;
}

crate::border! {
    fill loom_code_colors = crate::code_editor::colors;
    fill loom_code_images = crate::code_editor::images;
    fill loom_cli_run = crate::language_server::run;
}

#[unsafe(no_mangle)]
extern "C" fn loom_markdown_plain_runs(
    id: u64,
    text: *const u8,
    length: usize,
    marked: bool,
    emphasize: bool,
) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        lend(text, length, |text| {
            crate::markdown::plain_runs(id, text, marked, emphasize)
        })
    })
}

use loom_wire_bytes::sha256;

#[unsafe(no_mangle)]
extern "C" fn loom_wire_sha256_digest(
    bytes: *const u8,
    count: usize,
    output: *mut u8,
    length: usize,
) -> u32 {
    fill(bytes, count, output, length, |bytes, output| {
        wire_bytes::write_digest(output, || sha256::digest(bytes))
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_wire_sha256_hmac(
    key: *const u8,
    key_length: usize,
    bytes: *const u8,
    count: usize,
    output: *mut u8,
    length: usize,
) -> u32 {
    fill_from_two(
        (key, key_length),
        (bytes, count),
        (output, length),
        |key, bytes, output| wire_bytes::write_digest(output, || sha256::hmac(key, bytes)),
    )
}

#[unsafe(no_mangle)]
extern "C" fn loom_audio_decode_file(
    input: *const u8,
    length: usize,
    limits: LoomAudioBounds,
    wave_only: bool,
) -> LoomAudioResult {
    guard(LoomAudioResult::FAILED, || {
        lend(input, length, |bytes| {
            bytes.map_or(LoomAudioResult::FAILED, |bytes| audio::decode(bytes, limits, wave_only))
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_audio_copy_samples(id: u64, output: *mut f32, count: usize) -> bool {
    guard(false, || {
        let Some(samples) = find::<Vec<f32>>(id).filter(|s| s.len() == count) else {
            return false;
        };
        lend_written(output, count, |out| {
            out.is_some_and(|out| {
                out.copy_from_slice(&samples);
                true
            })
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_wire_bytes_unpack(
    kind: u32,
    input: *const u8,
    count: usize,
    expected: usize,
) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        lend(input, count, |input| {
            wire_bytes::unpack(kind, input, expected)
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_wire_bytes_unpack_into(
    kind: u32,
    input: *const u8,
    count: usize,
    output: *mut u8,
    length: usize,
) -> u32 {
    fill(input, count, output, length, |input, output| {
        wire_bytes::unpack_into(kind, input, output)
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_wire_bytes_checksum(
    kind: u32,
    bytes: *const u8,
    count: usize,
    start: usize,
    end: usize,
    sum: *mut u64,
) -> u32 {
    fill(bytes, count, sum, 1, |bytes, sum| {
        wire_bytes::checksum(kind, &bytes[start..end], sum)
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_wire_bytes_json(
    input: *const u8,
    count: usize,
    nodes: usize,
    depth: usize,
    unique_keys: bool,
    is_strict: bool,
) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        let limits = Limits { nodes, depth, unique_keys, is_strict };
        lend(input, count, |input| bytes(|| read_document(input?, limits)))
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_asset_values_json(
    input: *const u8,
    length: usize,
    limits: LoomAssetLimits,
    requires_record: bool,
    unique_keys: bool,
) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        lend(input, length, |input| {
            asset_values::json(input, limits, requires_record, unique_keys)
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_asset_values_store(
    input: *const u8,
    length: usize,
    limits: LoomAssetLimits,
    is_blob: bool,
) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        lend(input, length, |input| {
            asset_values::store(input, limits, is_blob)
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_asset_values_check(
    payload: *const u8,
    length: usize,
    limits: LoomAssetLimits,
) -> bool {
    guard(false, || {
        lend(payload, length, |payload| {
            asset_values::check(payload, limits)
        })
    })
}

fn state(done: Option<()>) -> u32 {
    done.map_or(REFUSED, |()| DONE)
}

#[unsafe(no_mangle)]
extern "C" fn loom_mixer_clip(ticket: u64, bytes: *const u8, count: usize) -> bool {
    guard(false, || {
        lend(bytes, count, |bytes| {
            crate::sounds::deliver(ticket, bytes.unwrap_or_default())
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_mixer_sources(places: *mut f32, count: usize) -> usize {
    guard(0, || {
        lend_mut(places, count, |places| {
            crate::sounds::sources(places.unwrap_or_default())
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_mixer_render(source: usize, samples: *mut f32, count: usize) -> bool {
    guard(false, || {
        lend_mut(samples, count, |samples| {
            samples.is_some_and(|samples| crate::sounds::render(source, samples))
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_spelling_open(
    affixes: *const u8,
    affixes_length: usize,
    words: *const u8,
    words_length: usize,
) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        lend(affixes, affixes_length, |affixes| {
            lend(words, words_length, |words| spelling::open(affixes, words))
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_spelling_check(
    speller: u64,
    text: *const u16,
    length: usize,
    start: usize,
    end: usize,
    caret: usize,
    most: usize,
    longest_ns: u64,
    waits: bool,
) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        let turn = Turn { range: start..end, caret, most, longest: Duration::from_nanos(longest_ns) };
        lend(text, length, |text| spelling::check(speller, text, &turn, waits))
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_spelling_suggestions(speller: u64, word: *const u16, length: usize, limit: usize, accepts: bool, keeps: bool) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || lend(word, length, |word| spelling::spelling_word(speller, word, limit, accepts, keeps)))
}

#[unsafe(no_mangle)]
extern "C" fn loom_vector_effect(
    source: *const u8,
    count: usize,
    numbers: *const f64,
    number_count: usize,
    output: *mut u8,
    length: usize,
) -> u32 {
    fill_from_two(
        (source, count),
        (numbers, number_count),
        (output, length),
        crate::vectors::effect,
    )
}

#[unsafe(no_mangle)]
extern "C" fn loom_vector_scaling(text: *const u8, length: usize, scaling: *mut u8) -> u32 {
    fill(text, length, scaling, 1, crate::vectors::scaling)
}

use crate::vectors::{LoomVectorPlan, LoomVectorSample, LoomVectorTableEntry};
use loom_vectors::text_path::{self, Cluster, Glyph, Layout, Pen, TextBox, TextPath};

numbers!(Cluster Glyph Layout Pen LoomVectorSample);

#[unsafe(no_mangle)]
extern "C" fn loom_vector_table_open(bytes: *const u8, length: usize) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        lend(bytes, length, crate::vectors::table_open)
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_vector_table_names(
    table: u64,
    bytes: *const u8,
    length: usize,
) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        lend(bytes, length, |bytes| {
            crate::vectors::table_names(table, bytes)
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_vector_table_lookup(
    table: u64,
    bytes: *const u8,
    length: usize,
    name: *const u8,
    name_length: usize,
) -> LoomVectorTableEntry {
    guard(LoomVectorTableEntry::default(), || {
        lend(bytes, length, |bytes| {
            lend(name, name_length, |name| {
                crate::vectors::table_lookup(table, bytes, name)
            })
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_vector_table_is_valid_name(name: *const u8, length: usize) -> bool {
    guard(false, || {
        lend(name, length, crate::vectors::table_is_valid_name)
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_vector_table_encode(input: *const u8, length: usize) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        lend(input, length, crate::vectors::table_encode)
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_vector_layouts(
    text: TextBox,
    pens: *const Pen,
    pen_count: usize,
    glyphs: *const Glyph,
    count: usize,
    tracking: f64,
    output: *mut Layout,
    length: usize,
) -> usize {
    guard(0, || {
        let mut written = 0;
        fill_from_two(
            (pens, pen_count),
            (glyphs, count),
            (output, length),
            |pens, glyphs, out| {
                if out.len() != glyphs.len() {
                    return false;
                }
                let layouts = text_path::layouts(&text, pens, glyphs, 1, tracking);
                out[..layouts.len()].copy_from_slice(&layouts);
                written = layouts.len();
                true
            },
        );
        written
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_vector_plan(
    path: TextPath,
    clusters: *const Cluster,
    count: usize,
    animate: bool,
    carried: f64,
    output: *mut LoomVectorSample,
    length: usize,
) -> LoomVectorPlan {
    guard(
        LoomVectorPlan {
            state: FAILED,
            ..Default::default()
        },
        || {
            let mut result = LoomVectorPlan::default();
            result.state = fill(clusters, count, output, length, |clusters, output| {
                if let Some(plan) = crate::vectors::plan(path, clusters, animate, carried, output) {
                    result = plan;
                    true
                } else {
                    false
                }
            });
            result
        },
    )
}

numbers!(LoomVectorPoint LoomVectorRect);

use crate::vectors::{LoomVectorEncoded, LoomVectorHead, LoomVectorNode, LoomVectorRead, Parts};
use loom_vectors::vector::Limits as LoomVectorLimits;

numbers!(LoomVectorNode);

#[unsafe(no_mangle)]
extern "C" fn loom_vector_open(
    bytes: *const u8,
    length: usize,
    start: usize,
    limits: LoomVectorLimits,
    is_checked: bool,
    output: *mut u32,
    count: usize,
) -> LoomVectorRead {
    guard(LoomVectorRead::failed(), || {
        let mut read = LoomVectorRead::failed();
        change(
            (bytes, length),
            (no_input(), 0),
            (no_input(), 0),
            (output, count),
            |bytes, _, _, output| {
                read = crate::vectors::open(bytes, start, &limits, is_checked, output);
                true
            },
        );
        read
    })
}

type VectorFloats = *const [u8; 4];

numbers!([u8; 4]);

fn vector_parts(
    head: &LoomVectorHead,
    verbs: *const u8,
    points: VectorFloats,
    [transforms, dashes]: [VectorFloats; 2],
    nodes: *const LoomVectorNode,
    words: *const u32,
    output: (*mut u8, usize),
    work: impl FnOnce(Parts, &mut [u8]) -> bool,
) -> u32 {
    let floats = |data: VectorFloats, count: usize| (data.cast(), count.saturating_mul(4));
    pass(
        (points, head.points),
        (nodes, head.clip_nodes.saturating_add(head.nodes)),
        (words, head.words),
        [
            (verbs, head.verbs),
            floats(transforms, head.transforms),
            floats(dashes, head.dashes),
        ],
        output,
        false,
        |points, nodes, words, [verbs, transforms, dashes], output| {
            let parts = Parts {
                head,
                verbs,
                points,
                transforms: transforms.as_chunks().0,
                dashes: dashes.as_chunks().0,
                nodes,
                words,
            };
            work(parts, output)
        },
    )
}

#[unsafe(no_mangle)]
extern "C" fn loom_vector_encode(
    head: LoomVectorHead,
    verbs: *const u8,
    points: VectorFloats,
    transforms: VectorFloats,
    dashes: VectorFloats,
    nodes: *const LoomVectorNode,
    words: *const u32,
    output: *mut u8,
    length: usize,
    start: usize,
) -> LoomVectorEncoded {
    guard(LoomVectorEncoded::failed(), || {
        let mut encoded = LoomVectorEncoded::default();
        let floats = [transforms, dashes];
        let output = (output, length);
        encoded.state = vector_parts(
            &head,
            verbs,
            points,
            floats,
            nodes,
            words,
            output,
            |parts, output| {
                let answer = output
                    .get_mut(start..)
                    .and_then(|output| parts.encode(output));
                answer.map(|answer| encoded = answer).is_some()
            },
        );
        encoded
    })
}

use loom_render::text::paint;

impl Number for paint::Range {}

impl Number for paint::Line {}
impl Number for paint::LinePaint {}

#[unsafe(no_mangle)]
extern "C" fn loom_text_steps(
    plan: paint::Paint, output: *mut u32, capacity: usize, lines: *const paint::Line, count: usize,
    colors: *const paint::Range, inks: usize, ops: *mut paint::LinePaint,
) -> usize {
    guard(0, || {
        let mixed = overlaps(lines, count, ops, count) || overlaps(colors, inks, ops, count)
            || overlaps(lines, count, output, capacity) || overlaps(colors, inks, output, capacity)
            || overlaps(ops.cast_const(), count, output, capacity);
        if mixed { return 0 }
        lend(lines, count, |lines| lend(colors, inks, |colors| lend_mut(ops, count, |ops| lend_mut(output, capacity, |out| {
            let lines = if count == 0 { &[] } else { lines? };
            let colors = if inks == 0 { &[] } else { colors? };
            let out = out?;
            let mut used = 0;
            plan.walk(|step| {
                if let Some(slot) = out.get_mut(used) { *slot = step as u32; }
                used += 1;
            });
            if used > capacity { return None }
            if count != 0 {
                for (op, line) in ops?.iter_mut().zip(lines) { *op = line.paint(colors); }
            }
            Some(used)
        })))).unwrap_or(0)
    })
}

#[test]
fn text_paint_plans_the_steps_and_every_line_in_one_call() {
    let plan = paint::Paint { strikes: true, underlined: true, ..Default::default() };
    let mut expected = Vec::new();
    plan.walk(|step| expected.push(step as u32));
    let line = |top: f64, drifts| paint::Line {
        span: paint::Range { start: 0, length: 4 },
        top,
        bottom: top + 10.,
        min_y: 0.,
        max_y: 50.,
        drifts,
        ..Default::default()
    };
    let lines = [line(-20., false), line(5., false), line(5., true), line(60., false)];
    let colors = [paint::Range { start: 0, length: 4 }];
    let mut steps = [0; 12];
    let mut ops = [paint::LinePaint { mode: paint::Mode::Split, index: 7, save: true }; 4];
    let used = loom_text_steps(plan, steps.as_mut_ptr(), steps.len(), lines.as_ptr(), lines.len(), colors.as_ptr(), colors.len(), ops.as_mut_ptr());
    assert_eq!(used, expected.len());
    assert_eq!(&steps[..used], expected);
    assert_eq!(ops, lines.map(|line| line.paint(&colors)));
    assert_eq!((ops[0].mode, ops[3].mode), (paint::Mode::Skip, paint::Mode::Skip));
    assert!(ops[1].save && !ops[2].save);
    let used = loom_text_steps(plan, steps.as_mut_ptr(), steps.len(), lines.as_ptr(), lines.len(), std::ptr::null(), 0, ops.as_mut_ptr());
    assert_eq!(used, expected.len());
    assert_eq!(ops.map(|op| op.mode), [paint::Mode::Skip, paint::Mode::Line, paint::Mode::Runs, paint::Mode::Skip]);
    let hosted = paint::Paint { hosted: true, ..Default::default() };
    assert_eq!(loom_text_steps(hosted, steps.as_mut_ptr(), steps.len(), std::ptr::null(), 0, std::ptr::null(), 0, std::ptr::null_mut()), 4);
    assert_eq!(loom_text_steps(plan, steps.as_mut_ptr(), 2, lines.as_ptr(), lines.len(), colors.as_ptr(), colors.len(), ops.as_mut_ptr()), 0);
    assert_eq!(loom_text_steps(plan, steps.as_mut_ptr(), steps.len(), std::ptr::null(), 4, colors.as_ptr(), colors.len(), ops.as_mut_ptr()), 0);
    assert_eq!(loom_text_steps(plan, steps.as_mut_ptr(), steps.len(), lines.as_ptr(), lines.len(), colors.as_ptr(), colors.len(), std::ptr::null_mut()), 0);
    assert_eq!(loom_text_steps(plan, steps.as_mut_ptr(), steps.len(), ops.as_ptr().cast(), 1, colors.as_ptr(), colors.len(), ops.as_mut_ptr()), 0);
}

#[unsafe(no_mangle)]
extern "C" fn loom_text_image_place(
    frame: paint::Bounds, width: usize, height: usize, image_scale: f64, scale: f64, shown: bool, only: bool, spoiler: bool,
) -> paint::Bounds {
    guard(Default::default(), || frame.image([width, height], image_scale, scale, shown, only, spoiler))
}

#[unsafe(no_mangle)]
extern "C" fn loom_text_playback(visible: bool, foreground: bool, covered: bool, background: bool, hosts: usize) -> paint::Playback {
    guard(Default::default(), || paint::playback(visible, foreground, covered, background, hosts))
}

#[unsafe(no_mangle)]
extern "C" fn loom_text_start(playing: bool, playable: bool, leaves: bool, since: f64, now: f64, dwell: f64, budget: isize) -> paint::Start {
    guard(Default::default(), || paint::start(playing, playable, leaves, since, now, dwell, budget))
}

impl Number for text_tools::LoomPieceGlyph {}
impl Number for text_tools::LoomPieceSpan {}

#[unsafe(no_mangle)]
extern "C" fn loom_text_piece_spans(
    glyphs: *const text_tools::LoomPieceGlyph,
    count: usize,
    start: i64,
    end: i64,
    slabs: bool,
    token: bool,
    edge: f64,
    spans: *mut text_tools::LoomPieceSpan,
) -> usize {
    guard(0, || {
        let mut used = 0;
        let state = fill(glyphs, count, spans, count, |glyphs, spans| {
            used = text_tools::piece(glyphs, start..end, slabs, token, edge, spans);
            true
        });
        if state == DONE { used } else { 0 }
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_text_piece_clip(
    left: f64, right: f64, edge: f64, origin: f64, scale: f64, offset: f64,
    inverse: f64, underline: bool, y: f64, height: f64,
) -> text_tools::LoomPieceClip {
    guard(text_tools::LoomPieceClip::default(), || {
        text_tools::piece_clip(left, right, edge, origin, scale, offset, inverse, underline, y, height)
    })
}

fn compare_text(
    old: *const u16,
    old_count: usize,
    new: *const u16,
    new_count: usize,
    compare: impl FnOnce(&[u16], &[u16]) -> loom_text_tools::Window,
) -> text_tools::LoomTextWindow {
    lend(old, old_count, |old| {
        lend(new, new_count, |new| match (old, new) {
            (Some(a), Some(b)) => compare(a, b).into(),
            _ => text_tools::LoomTextWindow::default(),
        })
    })
}

use crate::text_morph::{
    self, LoomTextMorphCell, LoomTextMorphChange, LoomTextMorphEdit, LoomTextMorphFill,
    LoomTextMorphLayer, LoomTextMorphLetter, LoomTextMorphLine, LoomTextMorphPlan,
    LoomTextMorphRaster, LoomTextMorphSize,
};

numbers!(LoomTextMorphLine LoomTextMorphLetter LoomTextMorphCell LoomTextMorphFill LoomTextMorphLayer);

#[unsafe(no_mangle)]
extern "C" fn loom_page_text_slides(id: u64, instance: u32) -> bool {
    guard(false, || crate::with_page_snapshot(id, |s| {
        s.layout.element(instance as usize).is_some_and(|e| s.layout.slides(e))
    }).unwrap_or(false))
}

#[unsafe(no_mangle)]
extern "C" fn loom_text_morph_edit(
    units: *const u16,
    count: usize,
    lines: *const LoomTextMorphLine,
    line_count: usize,
    size: LoomTextMorphSize,
) -> LoomTextMorphEdit {
    guard(LoomTextMorphEdit::default(), || {
        lend(units, count, |units| {
            lend(lines, line_count, |lines| text_morph::edit(units?, lines?, size))
        })
        .unwrap_or_default()
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_text_morph_tracks(
    units: *const u16,
    count: usize,
    lines: *const LoomTextMorphLine,
    line_count: usize,
    carets: *const f64,
    caret_count: usize,
    size: LoomTextMorphSize,
    old: LoomTextMorphRaster,
    new: LoomTextMorphRaster,
    letters: *const LoomTextMorphLetter,
    letter_count: usize,
    cells: *const LoomTextMorphCell,
    cell_count: usize,
    fills: *const LoomTextMorphFill,
    fill_count: usize,
    old_is_hosted: bool,
    motion: LoomTextMorphChange,
    output: *mut LoomTextMorphLayer,
    capacity: usize,
) -> LoomTextMorphPlan {
    guard(LoomTextMorphPlan::default(), || {
        lend(units, count, |units| {
            lend(lines, line_count, |lines| {
                lend(carets, caret_count, |carets| {
                    lend(letters, letter_count, |letters| {
                        lend(cells, cell_count, |cells| {
                            lend(fills, fill_count, |fills| {
                                lend_mut(output, capacity, |output| {
                                    let texts = text_morph::Texts {
                                        units: units?,
                                        lines: lines?,
                                        carets: carets?,
                                        size,
                                        rasters: [old, new],
                                        letters: letters?,
                                        cells: cells?,
                                        fills: fills?,
                                        old_is_hosted,
                                    };
                                    text_morph::layers(&texts, motion, output?)
                                })
                            })
                        })
                    })
                })
            })
        })
        .unwrap_or_default()
    })
}

fn lend_optional<T: Number, R>(
    data: *const T,
    length: usize,
    work: impl FnOnce(Option<&[T]>) -> R,
) -> R {
    if length == 0 {
        work(Some(&[]))
    } else {
        lend(data, length, work)
    }
}

#[unsafe(no_mangle)]
extern "C" fn loom_field_text_runs(
    text: *const u8,
    length: usize,
    starts: *const i64,
    count: usize,
    backwards: *const i64,
    backwards_count: usize,
) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        crate::bytes(|| {
            lend_optional(text, length, |text| {
                lend_optional(starts, count, |starts| {
                    lend_optional(backwards, backwards_count, |backwards| {
                        text_tools::field_runs(text?, starts?, backwards?)
                    })
                })
            })
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_text_glyph_count(text: *const u8, length: usize) -> isize {
    guard(-1, || {
        shown_string(text, length, loom_runtime::glyph_count).map_or(-1, |count| count as isize)
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_text_link_batch(
    text: *const u8,
    length: usize,
    kinds: u32,
    system: *const u32,
    known: usize,
    answer: *mut u32,
    count: usize,
) -> usize {
    guard(0, || {
        if overlaps(text, length, answer, count) || overlaps(system, known, answer, count) {
            return 0;
        }
        lend(text, length, |text| {
            let Some(text) = text else { return 0 };
            lend(system, known, |system| {
                lend_mut(answer, count, |answer| {
                    answer.map_or(0, |answer| {
                        text_tools::link_batch(text, kinds, system, answer)
                    })
                })
            })
        })
    })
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
extern "C" fn loom_signatures_verify(
    signature: *const u8,
    signature_length: usize,
    digest: *const u8,
    digest_length: usize,
    certificate: *const u8,
    certificate_length: usize,
) -> bool {
    guard(false, || {
        lend(signature, signature_length, |signature| {
            lend(digest, digest_length, |digest| {
                lend(certificate, certificate_length, |certificate| {
                    signatures::verify(signature, digest, certificate)
                })
            })
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_signatures_record(message: *const u8, length: usize) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || lend(message, length, signatures::record))
}

pub fn loom_page_open(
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
pub extern "C" fn loom_page_open_hosted(
    document: *const u8,
    length: usize,
    trust: u32,
    config: *const u8,
    config_length: usize,
    host: u64,
    call: Option<extern "C" fn(u64, u32, u64, usize)>,
) -> crate::LoomPageOpening {
    guard(crate::LoomPageOpening::without_page(FAILED_ANSWER), || {
        let Some(call) = call else {
            return crate::LoomPageOpening::without_page(REFUSED_ANSWER);
        };
        let asker = crate::page::host::Asker::new(host, call);
        lend(document, length, |doc| {
            lend(config, config_length, |settings| {
                crate::page::open_with_facts(doc, trust, settings, asker)
            })
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_expression_evaluate(
    program: *const u8,
    program_length: usize,
    expr: u32,
    app: bool,
    input: *const u8,
    length: usize,
    call: Option<extern "C" fn(u64, u32, u64, usize)>,
) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        let Some(call) = call else { return REFUSED_ANSWER; };
        lend(program, program_length, |code| {
            lend(input, length, |args| {
                crate::page::expression::evaluate(
                    code,
                    expr,
                    app,
                    args,
                    crate::page::host::Asker::new(0, call),
                )
            })
        })
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn loom_page_answer(request: u64, answer: *const u8, length: usize) -> bool {
    guard(false, || {
        lend(answer, length, |bytes| {
            crate::page::host::answer(request, bytes)
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_page_element_into(
    id: u64,
    instance: u32,
    buffer: *mut u8,
    capacity: usize,
) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        lend_written(buffer, capacity, |dst| {
            dst.map_or(REFUSED_ANSWER, |dst| crate::page::element_into(id, instance, dst))
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_ca_scene_asset(id: u64, width: usize, height: usize, input: *const u8, count: usize) -> bool {
    guard(false, || count <= 128 << 20 && lend(input, count, |data| {
        data.is_some_and(|data| crate::scene_files::deliver(id, width, height, data)
            || crate::mac_display::panels::deliver(id, width, height, data)
            || id == crate::mac_display::scene_letters::FONT && crate::mac_display::scene_letters::deliver(width, height, data))
    }))
}

#[unsafe(no_mangle)]
extern "C" fn loom_ca_open_direct() -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || crate::mac_display::open_with_controls(true))
}

#[unsafe(no_mangle)]
pub(crate) extern "C" fn loom_ca_present(handle: u64, page: u64, scale: f64, context: usize, sink: Option<crate::mac_display::Sink>, now: f64) -> u32 {
    guard(FAILED, || {
        use crate::page::host::DISPLAY_TICK;
        let Some(sink) = sink else { return FAILED };
        let present = || crate::mac_display::present(handle, page, scale, context, sink).unwrap_or(FAILED);
        if now == 0. { return present() }
        if !now.is_finite() || now < 0. || !scale.is_finite() || scale <= 0. || DISPLAY_TICK.replace(true) { return FAILED }
        let result = guard(FAILED, || {
            if crate::page::advance_display(page, now).is_none() { return FAILED }
            present()
        });
        DISPLAY_TICK.set(false);
        result
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_ca_bitmap_info(handle: u64, page: u64, element: u32, width: usize, height: usize) -> BitmapInfo {
    guard(BitmapInfo::default(), || fits::bitmap_info(handle, page, element, [width, height]).unwrap_or_default())
}

#[unsafe(no_mangle)]
extern "C" fn loom_ca_pattern_fit(width: f64, height: f64, w: usize, h: usize, flags: u32) -> fits::PatternFit {
    guard(fits::PatternFit::default(), || fits::pattern_fit(width, height, [w, h], flags).unwrap_or_default())
}

#[unsafe(no_mangle)]
extern "C" fn loom_ca_path_fit(x: f64, y: f64, width: f64, height: f64, w: f64, h: f64) -> Placement {
    guard(Placement::default(), || fits::path_fit([x, y, width, height], [w, h]))
}

#[unsafe(no_mangle)]
extern "C" fn loom_ca_raise_in_scrolls(handle: u64, enabled: bool) -> bool {
    guard(false, || crate::mac_display::raise_in_scrolls(handle, enabled).is_some())
}

#[unsafe(no_mangle)]
extern "C" fn loom_ca_route(handle: u64, page: u64, index: u32, node: u32, ordinal: u32) -> bool {
    guard(false, || {
        let element = (node != u32::MAX).then_some((node, ordinal));
        crate::mac_display::route(handle, page, index as usize, element).is_some()
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_ca_letters(handle: u64, page: u64, node: u32, ordinal: u32) -> u64 {
    guard(0, || crate::mac_display::letters(handle, page, node, ordinal).unwrap_or(0))
}

#[unsafe(no_mangle)]
extern "C" fn loom_page_model_pixels(id: u64, w: f32, h: f32, width: usize, height: usize, data: *const u8, length: usize) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || lend(data, length, |payload| crate::bytes(|| {
        crate::page::with_page_snapshot(id, |s| {
            loom_render::scene_pictures::model_pixels(&s, [w, h], [width, height], payload?)
        })?
    })))
}

#[unsafe(no_mangle)]
extern "C" fn loom_page_scene_call(id: u64, data: *const u8, length: usize) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || lend_short(data, length, |b| crate::page::scene_call(id, b)))
}

#[unsafe(no_mangle)]
extern "C" fn loom_page_scene_fixed(id: u64, now: f64) -> f64 {
    guard(0., || crate::with_page_snapshot(id, |s| s.session.scene_fixed(now)).flatten().unwrap_or(0.))
}

#[unsafe(no_mangle)]
extern "C" fn loom_page_scene_pointer(id: u64, phase: u32, x: f64, y: f64) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || crate::page::scene_pointer(id, phase, x, y))
}

#[unsafe(no_mangle)]
extern "C" fn loom_page_scene_clock(id: u64, tick: bool) -> f64 {
    guard(0., || crate::with_page_snapshot(id, |s| {
        if tick && !s.session.has_scene() {
            s.display.drawing()?.take_physics_tick()
        } else {
            s.session.scene_clock(tick)
        }
    }).flatten().unwrap_or(0.))
}

#[unsafe(no_mangle)]
extern "C" fn loom_page_audio(session: u64, changed: bool, allowed: bool, visible: bool) -> bool {
    guard(false, || crate::sounds::watch(session, changed, allowed, visible))
}

#[unsafe(no_mangle)]
extern "C" fn loom_ca_last(handle: u64, page: u64, scroll: u32) -> u64 {
    guard(0, || crate::mac_display::last_layer(handle, page, scroll).unwrap_or(0))
}

#[unsafe(no_mangle)]
pub extern "C" fn loom_page_motion(id: u64) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || crate::page::motion(id))
}

#[unsafe(no_mangle)]
extern "C" fn loom_ca_slide(
    handle: u64,
    page: u64,
    moves: *const crate::mac_display::SlideMove,
    count: usize,
    slid: u32,
    shown: f64,
    scale: f64,
    now: f64,
    context: usize,
    sink: Option<crate::mac_display::Sink>,
) -> crate::mac_display::SlideTurn {
    guard(crate::mac_display::SlideTurn::RENDER, || {
        let render = crate::mac_display::SlideTurn::RENDER;
        if count > 16384 { return render; }
        let work = |moves: Option<&[crate::mac_display::SlideMove]>| {
            moves.zip(sink).map_or(render, |(moves, sink)| crate::mac_display::turn(handle, page, moves, (slid, shown), scale, now, context, sink))
        };
        if count == 0 { work(Some(&[])) } else { lend(moves, count, work) }
    })
}

impl Number for crate::mac_display::SlideMove {}

#[unsafe(no_mangle)]
extern "C" fn loom_ca_inside(handle: u64, page: u64, node: u32, ordinal: u32, context: usize, sink: Option<crate::mac_display::Sink>) -> bool {
    guard(false, || sink.and_then(|sink| crate::mac_display::inside(handle, page, node, ordinal, context, sink)).is_some())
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
pub extern "C" fn loom_page_observe(id: u64, request: *const u8, length: usize) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        lend(request, length, |data| crate::page::observe(id, data))
    })
}

fn loom_page_accessibility(id: u64) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || crate::page::accessibility(id))
}

#[unsafe(no_mangle)]
extern "C" fn loom_page_told(id: u64, sensitive: bool, x: f64, y: f64, width: f64, height: f64, recited: *const u32, count: usize) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        lend(recited, count, |recited| {
            crate::page::accessibility_in(id, sensitive, loom_runtime::model::Frame { x, y, width, height }, recited.unwrap_or_default())
        })
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn loom_page_input(id: u64, commands: *const u8, length: usize) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        lend(commands, length, |data| {
            crate::page::interaction::dispatch(id, data)
        })
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn loom_page_point_out(id: u64, commands: *const u8, length: usize) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        lend(commands, length, |data| {
            crate::page::interaction::point_out(id, data)
        })
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn loom_page_advance(id: u64, commands: *const u8, length: usize) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        lend(commands, length, |data| {
            crate::page::step(id, data, crate::page::Output::Advance)
        })
    })
}

#[cfg(target_arch = "x86_64")]
pub fn physics_2d_kernels() -> Kernels {
    if is_x86_feature_detected!("avx2") && is_x86_feature_detected!("fma") {
        unsafe { Kernels::fused() }
    } else {
        Kernels::default()
    }
}

#[cfg(not(target_arch = "x86_64"))]
pub fn physics_2d_kernels() -> Kernels {
    Kernels::default()
}

pub fn physics_kernels() -> loom_physics::Kernels {
    #[cfg(target_arch = "x86_64")]
    if is_x86_feature_detected!("avx") && is_x86_feature_detected!("fma") {
        return unsafe { loom_physics::Kernels::fused() };
    }
    loom_physics::Kernels::default()
}

use loom_runtime::display::physics_plans::{Budget, BudgetInput};

#[unsafe(no_mangle)]
extern "C" fn loom_page_physics_budget(page: u64, enabled: bool, limits: Budget, input: BudgetInput) -> bool {
    guard(false, || crate::page::physics_budget(page, enabled.then_some(limits), input).is_some())
}

#[unsafe(no_mangle)]
extern "C" fn loom_blur_frames(width: f64, height: f64, shown: f64, edge: f64, top: bool) -> shapes::LoomBlurFrames {
    guard(Default::default(), || shapes::blur_frames(width, height, shown, edge, top))
}

#[unsafe(no_mangle)]
extern "C" fn loom_blur_stops(output: *mut f64, length: usize) -> u32 {
    guard(FAILED, || {
        if length != 180 {
            return REFUSED;
        }
        fill(no_input(), 0, output, length, |_, out| shapes::blur_stops(out))
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_radial_frames(
    model: *const f64,
    count: usize,
    output: *mut f64,
    length: usize,
) -> u32 {
    fill(model, count, output, length, |model, output| {
        radial::frames(model, output).is_some()
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_pixels_draw(
    program: *const f64,
    count: usize,
    images: *const u8,
    image_length: usize,
    mask: *const f32,
    mask_count: usize,
    pixels: *mut u8,
    length: usize,
) -> u32 {
    change(
        (program, count),
        (images, image_length),
        (mask, mask_count),
        (pixels, length),
        pixels::draw,
    )
}

#[unsafe(no_mangle)]
extern "C" fn loom_pixels_coverage(
    program: *const f64,
    count: usize,
    mask: *const f32,
    mask_count: usize,
    values: *mut f32,
    length: usize,
) -> u32 {
    fill_from_two(
        (program, count),
        (mask, mask_count),
        (values, length),
        pixels::coverage,
    )
}

#[unsafe(no_mangle)]
extern "C" fn loom_pixels_bounds(
    path: *const f64,
    count: usize,
    bounds: *mut f64,
    length: usize,
) -> u32 {
    fill(path, count, bounds, length, pixels::bounds)
}

numbers!(pixels::LoomPixelBlur);

#[unsafe(no_mangle)]
pub(super) extern "C" fn loom_pixels_blur(
    pixels: *mut u8,
    length: usize,
    width: usize,
    height: usize,
    stride: usize,
    passes: *const pixels::LoomPixelBlur,
    count: usize,
) -> u32 {
    change(
        (passes, count),
        (no_input(), 0),
        (no_input(), 0),
        (pixels, length),
        |passes, _, _, pixels| pixels::blur(pixels, width, height, stride, passes),
    )
}

use crate::terrain_particles::rules::{
    self, LoomParticleArea, LoomParticleCellRates, LoomParticleFade, LoomParticleKeyframe,
    LoomParticleRate,
};

const _: () = {
    assert!(size_of::<LoomParticleCellRates>() == 3 * size_of::<f64>());
    assert!(size_of::<LoomParticleKeyframe>() == 5 * size_of::<f64>());
    assert!(size_of::<LoomParticleRate>() == 2 * size_of::<f64>());
};

numbers!(LoomParticleCellRates LoomParticleKeyframe LoomParticleRate);

#[unsafe(no_mangle)]
extern "C" fn loom_particle_area(
    width: f64,
    height: f64,
    x: f64,
    y: f64,
    w: f64,
    h: f64,
) -> LoomParticleArea {
    guard(LoomParticleArea::default(), || {
        rules::area(width, height, x, y, w, h)
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_particle_radians(degrees: f64) -> f64 {
    guard(0.0, || rules::radians(degrees))
}

#[unsafe(no_mangle)]
extern "C" fn loom_sprite_emitter(rate: f64, life: f64, count: usize, limit: usize, strength: f64) -> rules::LoomSpriteEmitter {
    guard(Default::default(), || rules::sprite_emitter(rate, life, count, limit, strength))
}

#[unsafe(no_mangle)]
extern "C" fn loom_sprite_change(playing: bool, next: bool, count: usize, requested: f64, archive: bool, rate: f64) -> rules::LoomSpriteChange {
    guard(Default::default(), || rules::sprite_change(playing, next, count, requested, archive, rate))
}

#[unsafe(no_mangle)]
extern "C" fn loom_particle_duration(value: f64) -> f64 {
    guard(0.0, || rules::duration(value))
}

#[unsafe(no_mangle)]
extern "C" fn loom_particle_clamp_cells(
    input: *const LoomParticleCellRates,
    count: usize,
    max_duration: f64,
    has_max_life: bool,
    max_life: f64,
    output: *mut LoomParticleCellRates,
) -> u32 {
    fill(input, count, output, count, |cells, output| {
        rules::clamp_cells(
            cells,
            max_duration,
            has_max_life.then_some(max_life),
            output,
        )
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_particle_cell_rate_scale(
    input: *const LoomParticleRate,
    count: usize,
    limit: f64,
) -> f64 {
    guard(0.0, || {
        lend(input, count, |rates| {
            rates.map_or(0.0, |rates| rules::cell_rate_scale(rates, limit))
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_particle_keyframes(
    input: *const LoomParticleKeyframe,
    count: usize,
    has_times: bool,
    output: *mut LoomParticleKeyframe,
) -> u32 {
    fill(input, count, output, count, |frames, output| {
        rules::keyframes(has_times, frames, output)
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_particle_fade(
    input: *const LoomParticleKeyframe,
    count: usize,
    lifetime: f64,
) -> LoomParticleFade {
    guard(LoomParticleFade::default(), || {
        lend(input, count, |frames| {
            frames.map_or_else(LoomParticleFade::default, |frames| {
                rules::fade(frames, lifetime)
            })
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_pose_robot(binary: bool) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || crate::bytes(|| Some(loom_gltf::robot(binary))))
}

#[unsafe(no_mangle)]
extern "C" fn loom_pose_demo() -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || crate::bytes(|| Some(loom_render::scene_pictures::demo_model(false))))
}

use crate::shader::{LoomGlyphCell, LoomGlyphGrid, LoomGlyphMeasure};

numbers!(LoomGlyphMeasure LoomGlyphCell);

#[unsafe(no_mangle)]
pub(super) extern "C" fn loom_shader_glyph_plan(
    input: *const LoomGlyphMeasure,
    count: usize,
    outlines: bool,
    scale: f64,
    output: *mut LoomGlyphCell,
    capacity: usize,
) -> LoomGlyphGrid {
    guard(LoomGlyphGrid::default(), || {
        if count > 256 || capacity != count {
            return LoomGlyphGrid::default();
        }
        let mut grid = None;
        fill(input, count, output, capacity, |input, output| {
            grid = shader::glyph_plan(input, outlines, scale, output);
            grid.is_some()
        });
        grid.unwrap_or_default()
    })
}

use crate::shader_chain::{LoomShaderChainDraw, LoomShaderChainPass};

numbers!(LoomShaderChainPass LoomShaderChainDraw);

#[unsafe(no_mangle)]
pub(super) extern "C" fn loom_shader_chain_plan(
    input: *const LoomShaderChainPass,
    count: usize,
    width: usize,
    height: usize,
    size_width: f64,
    size_height: f64,
    scale: f64,
    output: *mut LoomShaderChainDraw,
    capacity: usize,
    uniforms: *mut f32,
    floats: usize,
) -> usize {
    guard(0, || {
        if !floats.is_multiple_of(loom_render::shader_chain::UNIFORM) {
            return 0;
        }
        let mut needed = 0;
        let planned = fill(input, count, output, capacity, |input, output| {
            let size = [size_width, size_height];
            needed = crate::shader_chain::chain_plan(input, [width, height], size, scale, output);
            needed <= output.len()
        });
        let filled = planned != DONE
            || needed == 0
            || fill(
                output.cast_const(),
                needed,
                uniforms,
                floats,
                crate::shader_chain::chain_uniforms,
            ) == DONE;
        if filled { needed } else { 0 }
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_shader_program(
    words: *const u64,
    count: usize,
    name: *const u8,
    length: usize,
) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        let named = name.is_null()
            || lend(name, length, |name| {
                name.and_then(|name| str::from_utf8(name).ok())
                    .is_some_and(loom_shader_program::Program::valid_name)
            });
        if !named {
            return crate::bytes(|| None);
        }
        lend(words, count, shader::program)
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_shader_words(id: u64) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || shader::words(id))
}

fn edit<I: Number, O: Number>(
    input: *const I,
    count: usize,
    output: *mut O,
    length: usize,
    work: impl FnOnce(&[I], &mut [O]) -> bool,
) -> u32 {
    edit_from_two(
        (input, count),
        (no_input(), 0),
        (output, length),
        |input, _, out| work(input, out),
    )
}

fn edit_from_two<I: Number, J: Number, O: Number>(
    first: (*const I, usize),
    second: (*const J, usize),
    output: (*mut O, usize),
    work: impl FnOnce(&[I], &[J], &mut [O]) -> bool,
) -> u32 {
    if output.1 == 0 {
        return REFUSED;
    }
    change(first, second, (no_input(), 0), output, |a, b, _, out| {
        work(a, b, out)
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

    #[test]
    fn scroll_offsets_and_end_anchors() {
        use loom_runtime::layout::request::Anchor;
        let offset = |value, content: f64, viewport: f64| loom_motion::clamped(value, (content - viewport).max(0.));
        assert_eq!(offset(-10., 200., 100.), 0.);
        assert_eq!(offset(150., 200., 100.), 100.);
        assert_eq!(offset(10., 50., 100.), 0.);
        for name in ["bottom", "trailing", "end"] {
            assert_eq!(Anchor::named(name), Anchor::End, "{name}");
        }
        assert_ne!(Anchor::named("leading"), Anchor::End);
    }

    #[test]
    fn a_finished_scroll_flight_has_no_time_left() {
        assert_eq!(loom_scroll_displayed(0., 0., 0., 10., 12.).remaining, 0.);
    }

    #[test]
    fn a_pager_keeps_the_leading_offset_in_a_right_to_left_strip() {
        use loom_runtime::{layout::{box_model::Size, request::{Anchor, Seen, element_offset}, tree::Point}, model::Frame};
        let cell = Frame { x: 150., y: 0., width: 40., height: 20. };
        let view = Seen {
            viewport: Frame { x: 0., y: 0., width: 100., height: 50. },
            size: Size { width: 100., height: 50. },
            offset: Point { x: 20., y: 0. },
            insets: [0., 0.],
        };
        let target = |pager: bool| element_offset(cell, view, true, !pager, Anchor::named("leading"), 8.).unwrap();
        assert_eq!(target(false), 102.);
        assert_eq!(target(true), 178.);
    }

    #[test]
    fn span_plan_rejects_aliasing_short_buffers_and_invalid_lengths() {
        let mark = SpanFields { start: 1, length: 1, slots: [1, 2, 3, 4, 5, 6] };
        let mut output = [mark; 4];
        let ptr = output.as_mut_ptr();
        assert_eq!(loom_span_plan(3, ptr, 1, ptr, 3), 0);
        assert_eq!(loom_span_plan(3, &mark, 1, ptr, 2), 0);
        assert_eq!(loom_span_plan(3, &mark, usize::MAX, ptr, 3), 0);
        assert_eq!(loom_span_plan(3, &mark, 1, ptr, usize::MAX), 0);
        assert_eq!(loom_span_plan(3, &mark, 1, null_mut(), 3), 0);
        assert_eq!(loom_span_plan(3, null(), 1, ptr, 3), 0);
        assert_eq!(loom_span_plan(3, &mark, 0, ptr, 1), 1);
        assert_eq!(output[0], SpanFields { length: 3, ..Default::default() });
        assert_eq!(loom_span_plan(3, &mark, 1, ptr, 3), 3);
        assert_eq!(output[1], mark);
        assert_eq!(output[3], mark);
    }

    #[test]
    fn reel_calls_leave_refused_buffers_untouched() {
        let mut output = [17u64, 42];
        let numbers = output.as_mut_ptr();
        let bytes = numbers.cast::<u8>().wrapping_add(3);
        assert_eq!(loom_reel_show(1, bytes, 8, 4, 4, true, false, numbers, 2).count, 0);
        assert_eq!(output, [17, 42]);
        assert!(!loom_reel_delivered(1, 4, bytes, 8, numbers, 2));
        assert_eq!(output, [17, 42]);
    }

    #[test]
    fn page_navigation_matches_the_swift_recording() {
        nav::replay::compare(loom_nav_swipe);
    }

    #[test]
    fn editing_an_initialized_buffer_keeps_the_background_and_checks_both_ranges() {
        let mut out = [4u32, 9];
        let at = out.as_mut_ptr();
        let blend = |a: &[u32], b: &mut [u32]| {
            b[0] += a[0];
            true
        };
        let src = [2u32];
        assert_eq!(edit(at, 1, at, 2, blend), REFUSED);
        assert_eq!(edit(null(), 1, at, 2, blend), REFUSED);
        assert_eq!(edit(src.as_ptr(), 1, null_mut(), 2, blend), REFUSED);
        assert_eq!(
            edit(src.as_ptr(), 1, at.wrapping_byte_add(1), 1, blend),
            REFUSED
        );
        assert_eq!(edit(src.as_ptr(), 1, at, usize::MAX, blend), REFUSED);
        assert_eq!(edit(src.as_ptr(), 1, at, 2, |_, _| panic!("test")), FAILED);
        assert_eq!(edit(src.as_ptr(), 1, at, 2, blend), DONE);
        assert_eq!(out, [6, 9]);
    }

    #[test]
    fn path_data_returns_the_exact_prefix_and_required_space() {
        let text = b"M-0 0.9007199254740993 2 3 A0 5 0 014 5L6";
        let mut output = [0.; 9];
        let parse = |values: &mut [f64]| loom_path_data(text.as_ptr(), text.len(), values.as_mut_ptr(), values.len());
        let size = parse(&mut output[..8]);
        assert_eq!((size.length, size.whole), (9, false));
        assert!(!parse(&mut output).whole);
        assert_eq!(output.map(f64::to_bits), [0., -0., 0.9007199254740993, 1., 2., 3., 1., 4., 5.].map(f64::to_bits));
        let out = output.as_mut_ptr();
        assert_eq!(loom_path_data(out.cast(), 8, out, 9).length, 0);
    }

    #[test]
    fn path_data_limits_the_whole_string_instead_of_one_coordinate() {
        let mut text = format!("M1.{} 1", "0".repeat(loom_vectors::path::MAX_BYTES - 5));
        let mut values = [0.; 3];
        let mut parse = |s: &str| loom_path_data(s.as_ptr(), s.len(), values.as_mut_ptr(), values.len());
        assert!(parse(&text).whole);
        text.push(' ');
        assert_eq!(parse(&text).length, 0);
        assert_eq!(values, [0., 1., 1.]);
    }

    #[test]
    fn vector_bounds_use_the_selected_points_and_stop_before_a_broken_curve() {
        let verbs = [1, 0, 2, 0, 3];
        let points = [80., 90., 0., 0., 2., 4., 4., 0., 7., 8., 99., 100.];
        let part = VectorPathPart { verb: 1, count: 4, point: 2, a: 0., b: 1., c: -1., d: 0., tx: 5., ty: 6. };
        let bounds = |part, moves| loom_vector_path_bounds(part, verbs.as_ptr(), verbs.len(), points.as_ptr(), points.len(), moves);
        assert_eq!(bounds(part, false), LoomVectorRect { x: 3., y: 6., width: 2., height: 4. });
        assert_eq!(bounds(part, true), LoomVectorRect { x: -3., y: 6., width: 8., height: 7. });
        assert_eq!(bounds(VectorPathPart { count: 1, ..part }, false), NO_PATH_BOUNDS);
        assert_eq!(bounds(VectorPathPart { point: -1, ..part }, true), NO_PATH_BOUNDS);
    }

    #[test]
    fn shader_handles_are_typed_and_a_run_is_bounded_before_execution() {
        const L: u64 = 1 << 32;
        let words = [
            3,
            L,
            L,
            L + 1,
            2 * L + 5,
            0,
            L,
            48,
            L + 1,
            L + 2,
            3,
            L + 3,
            13,
            48,
            L + 2,
            0,
            1,
        ];
        let program = |words: *const u64, count| loom_shader_program(words, count, null(), 0);
        assert_eq!(program(null(), 1).state, REFUSED);
        for n in 0..words.len() {
            assert_eq!(program(words.as_ptr(), n).state, REFUSED);
        }
        for name in [&b""[..], b"1s", b"a b", &[0xff]] {
            let refused = loom_shader_program(words.as_ptr(), words.len(), name.as_ptr(), name.len());
            assert_eq!((refused.state, refused.length), (REFUSED, 0));
        }
        let named = loom_shader_program(words.as_ptr(), words.len(), b"s".as_ptr(), 1);
        assert_eq!((named.state, named.length), (DONE, 0));
        assert!(free(named.id));
        let p = program(words.as_ptr(), words.len());
        assert_eq!((p.state, p.length), (DONE, 0));
        let text = |s: &str| [&[5], &(s.len() as u32).to_le_bytes()[..], s.as_bytes()].concat();
        let int = |n: u64| [&[3], &n.to_le_bytes()[..]].concat();
        let list = |items: &[Vec<u8>]| {
            [&[6], &(items.len() as u32).to_le_bytes()[..], &items.concat()].concat()
        };
        let library = |blocks: &[Vec<u8>]| {
            let input = [b"LPI1".to_vec(), list(&[text("a.loom"), list(blocks)])].concat();
            let answer = loom_shader_source(0, input.as_ptr(), input.len());
            let bytes = find::<Vec<u8>>(answer.id).unwrap().to_vec();
            assert!(free(answer.id));
            bytes
        };
        let block = |id: u64, name: &str| list(&[int(3), int(id), text(name)]);
        let empty = library(&[]);
        let made = library(&[block(p.id, "s")]);
        let line = b"#line 3 \"a.loom\"\n";
        assert!(made[empty.len()..].starts_with(line));
        let source = str::from_utf8(&made[empty.len() + line.len()..]).unwrap();
        assert!(source.starts_with("LOOM_FILL(s)"));
        let given = list(&[int(3), text(source.strip_suffix('\n').unwrap())]);
        assert_eq!(library(&[given]), made);
        assert_eq!(library(&[block(p.id, "a b"), block(0, "s")]), empty);
        let listed = loom_shader_words(p.id);
        assert_eq!(listed.state, DONE);
        assert_eq!(loom_shader_words(listed.id).state, REFUSED);
        assert!(free(listed.id));
        assert!(free(p.id));
        assert!(!free(p.id));
    }

    #[test]
    fn a_pointer_between_two_elements_is_refused() {
        let (text, numbers) = ([0x61, 0x62], [1.0, 2.0]);
        for shift in 0..=8 {
            let number = numbers.as_ptr().wrapping_byte_add(shift);
            let first = lend::<f64, _>(number, 1, |numbers| numbers.map(|numbers| numbers[0]));
            assert_eq!(first.is_some(), shift % 8 == 0);
        }
    }

    #[test]
    fn digest_requires_an_exact_output_buffer() {
        let mut output = [0; 33];
        for length in [31, 33, 32] {
            let status = loom_wire_sha256_digest(b"abc".as_ptr(), 3, output.as_mut_ptr(), length);
            assert_eq!(status, if length == 32 { DONE } else { REFUSED });
            if length != 32 {
                assert_eq!(output, [0; 33]);
            }
        }
        assert_eq!(output[..32], sha256::digest(b"abc"));
        assert_eq!(output[32], 0);
    }

    #[test]
    fn time_in_the_window_follows_the_glide_in_both_directions() {
        let edges = loom_motion::Edges { furthest: 20_000., length: 400., bounces_at_start: false, bounces_at_end: false };
        for velocity in [12_000., -12_000.] {
            let plan = GlidePlan::new(50., 10_000., velocity, edges, 2., None);
            let handle = crate::keep(|_| 0, || Some(plan));
            let stay = |top, now| loom_course_time(handle.id, 0., 0., top, top + 100., 400., now);
            let mut travel = 500.;
            while travel < (plan.rest() - 10_000.).abs() - 500. {
                let top = 10_000. + velocity.signum() * travel;
                let (entry, exit) = if velocity > 0. { (top - 400., top + 100.) } else { (top + 100., top - 400.) };
                let enters = plan.time_reaching(entry);
                let leaves = plan.time_reaching(exit);
                assert!((loom_glide_offset(handle.id, enters) - entry).abs() <= 2.);
                assert!((loom_glide_offset(handle.id, leaves) - exit).abs() <= 2.);
                assert!((stay(top, 50.) - (leaves - enters)).abs() <= 1e-9);
                assert_eq!(stay(top, leaves + 0.01), 0.);
                travel += 700.;
            }
            assert_eq!(stay(plan.rest(), 50.), f64::INFINITY);
            assert_eq!(stay(plan.rest() + velocity.signum() * 2000., 50.), f64::INFINITY);
            assert!(loom_bridge_free(handle.id));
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
    fn a_document_is_refused_without_its_bytes_and_past_its_limits() {
        let text = b"{\"b\":[1],\"a\":\"\\n\"}";
        let read = |text, count, nodes| {
            let answer = loom_wire_bytes_json(text, count, nodes, 2, true, false);
            assert!(answer.state == REFUSED || free(answer.id));
            (answer.state, answer.length)
        };
        assert_eq!(read(null(), text.len(), 9), (REFUSED, 0));
        assert_eq!(read(text.as_ptr(), text.len() - 1, 9), (REFUSED, 0));
        assert_eq!(read(text.as_ptr(), text.len(), 3), (REFUSED, 0));
        assert_eq!(read(text.as_ptr(), text.len(), 4), (DONE, 47));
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
    fn values_of_assets_need_a_whole_input_and_known_limits() {
        let limits = |nodes| LoomAssetLimits {
            input_bytes: 64 << 10,
            nodes,
            depth: 24,
        };
        let (text, stored) = (b"[", [6u8, 0]);
        let states = |input, length, nodes| {
            [
                loom_asset_values_json(input, length, limits(nodes), false, false),
                loom_asset_values_store(input, length, limits(nodes), false),
            ]
            .map(|answer| {
                assert_eq!(loom_bridge_free(answer.id), answer.state == DONE);
                answer.state
            })
        };
        assert_eq!(states(stored.as_ptr(), 2, 8192), [REFUSED, DONE]);
        assert_eq!(states(stored.as_ptr(), 2, 8191), [REFUSED; 2]);
        assert_eq!(states(text.as_ptr(), 1, 8192), [REFUSED; 2]);
        for (input, length) in [
            (null(), 0),
            (null(), 2),
            (without_provenance(1), 0),
            (stored.as_ptr(), usize::MAX),
        ] {
            assert_eq!(states(input, length, 8192), [REFUSED; 2]);
            assert!(!loom_asset_values_check(input, length, limits(8192)));
        }
        let answer = loom_asset_values_json(b"[]".as_ptr(), 2, limits(8192), false, false);
        let reply = find::<Vec<u8>>(answer.id).unwrap();
        assert!(loom_bridge_free(answer.id));
        let check = |nodes| loom_asset_values_check(reply.as_ptr(), reply.len(), limits(nodes));
        assert!(check(8192));
        assert!(!check(8193));
    }

    #[test]
    fn a_change_keeps_the_numbers_in_the_buffer() {
        let (words, bytes, floats, mut shared) = ([1u16, 2], [3u8, 4], [0.5f32], [5u32, 6, 7]);
        let start = shared.as_mut_ptr();
        let add = |words: &[u16], bytes: &[u8], floats: &[f32], output: &mut [u32]| {
            assert_ne!(bytes[0], 0, "a panic on purpose");
            output[0] += u32::from(words[1]) + u32::from(bytes[1]);
            output[0] = (output[0] as f32 * floats[0]) as u32;
            floats.len() == 1
        };
        let (first, second, third) = (
            (words.as_ptr(), 2),
            (bytes.as_ptr(), 2),
            (floats.as_ptr(), 1),
        );
        let output = (start, 2);
        let overlap = start.cast_const().wrapping_add(1);
        assert_eq!(
            change((overlap.cast(), 2), second, third, output, add),
            REFUSED
        );
        assert_eq!(
            change(first, (overlap.cast(), 2), third, output, add),
            REFUSED
        );
        assert_eq!(
            change(first, second, (overlap.cast(), 1), output, add),
            REFUSED
        );
        assert_eq!(change(first, second, (null(), 1), output, add), REFUSED);
        assert_eq!(change(first, second, third, (null_mut(), 2), add), REFUSED);
        assert_eq!(change(first, ([0].as_ptr(), 1), third, output, add), FAILED);
        assert_eq!(shared, [5, 6, 7]);
        let output = (shared.as_mut_ptr(), 2);
        assert_eq!(change(first, second, third, output, add), DONE);
        assert_eq!(shared, [5, 6, 7]);
        let output = (shared.as_mut_ptr(), 2);
        assert_eq!(
            change(first, second, ([1.0].as_ptr(), 1), output, add),
            DONE
        );
        assert_eq!(shared, [11, 6, 7]);
    }

    #[test]
    fn each_part_of_a_signature_is_checked() {
        let (bytes, free) = ([0x30u8, 0], without_provenance(1));
        let check = |first, second, third| loom_signatures_verify(first, 2, second, 2, third, 2);
        for part in [bytes.as_ptr(), null()] {
            assert!(!check(part, bytes.as_ptr(), bytes.as_ptr()));
            assert!(!check(bytes.as_ptr(), part, bytes.as_ptr()));
            assert!(!check(bytes.as_ptr(), bytes.as_ptr(), part));
        }
        assert!(!loom_signatures_verify(free, 0, free, 0, free, 0));
        for (message, length) in [
            (bytes.as_ptr(), 2),
            (null(), 2),
            (free, 0),
            (free, usize::MAX),
        ] {
            assert_eq!(loom_signatures_record(message, length).state, REFUSED);
        }
    }

    #[test]
    fn a_length_of_0_never_reads_the_pointer() {
        let empty = bytes(|| Some(Vec::new()));
        assert_eq!((empty.length, empty.state), (0, DONE));
        assert!(!loom_bridge_read(empty.id, null_mut(), 0));
        assert!(loom_bridge_read(empty.id, std::ptr::dangling_mut(), 0));
        assert!(loom_bridge_free(empty.id));
    }

    #[test]
    fn short_inputs_reject_null_and_oversized_buffers() {
        assert!(lend_short(null(), 1, |input| input.is_none()));
        assert!(lend_short(null(), LONGEST_INPUT + 1, |input| input.is_none()));
        let data = [0u8; 1];
        assert!(lend_short(data.as_ptr(), LONGEST_INPUT + 1, |input| input.is_none()));
    }

    #[test]
    fn an_empty_first_input_does_not_hide_an_overlap() {
        let mut result = [7_f32; 4];
        let out = result.as_mut_ptr();
        assert_eq!(
            fill_from_two((no_input(), 0), (out.cast_const(), 1), (out, 4), |_, _, _| true),
            REFUSED
        );
        assert_eq!(result, [7.; 4]);
    }

    #[test]
    fn an_answer_goes_only_into_a_whole_buffer_until_it_is_freed() {
        let answer = bytes(|| Some(vec![0, 0, 0, 0, 2, 0, 0, 0]));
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
    fn an_answer_is_read_as_its_whole_little_endian_numbers() {
        let pattern = [0xff, 0x00, 0x80, 0x01, 0x7f, 0xfe, 0x00];
        for length in 0..=1025 {
            let sent = (0..length)
                .map(|at| pattern[at % 7] ^ (at / 7) as u8)
                .collect::<Vec<u8>>();
            let expected = (0..length / 4)
                .map(|at| {
                    (0..4).fold(0, |number, byte| {
                        number | u32::from(sent[at * 4 + byte]) << (8 * byte)
                    })
                })
                .collect::<Vec<u32>>();
            let answer = bytes(|| Some(sent));
            let count = expected.len();
            let mut numbers = vec![7; count + 1];
            let start = numbers.as_mut_ptr();
            assert!(!loom_bridge_read_numbers(answer.id, null_mut(), count));
            for other in [count + 1, count.wrapping_sub(1), usize::MAX] {
                assert!(!loom_bridge_read_numbers(answer.id, start, other));
            }
            assert!(numbers.iter().all(|&number| number == 7));
            assert!(loom_bridge_read_numbers(
                answer.id,
                numbers.as_mut_ptr(),
                count
            ));
            assert_eq!(numbers[..count], expected);
            assert_eq!(numbers[count], 7);
            assert!(loom_bridge_free(answer.id));
            assert!(!loom_bridge_read_numbers(
                answer.id,
                numbers.as_mut_ptr(),
                count
            ));
        }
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
        assert_eq!(bytes(|| Some(vec![1, 2])).state, DONE);
    }

    #[test]
    fn all_extra_buffers_are_checked_before_writing() {
        let mut output = [9u8; 4];
        let start = output.as_mut_ptr();
        let input = [7u8; 4];
        let ask = |buffers| {
            pass(
                ([1u32].as_ptr(), 1),
                ([1f32].as_ptr(), 1),
                (no_input(), 0),
                buffers,
                (start, 4),
                true,
                |_, _, _, parts, out| {
                    assert_eq!(parts, [&input[..]; 6]);
                    out.copy_from_slice(parts[5]);
                    true
                },
            )
        };
        let valid = [(input.as_ptr(), 4); 6];
        for i in 0..6 {
            for bad in [
                (null(), 0),
                (null(), 1),
                (input.as_ptr(), usize::MAX),
                (start.wrapping_add(3).cast_const(), 1),
            ] {
                let mut buffers = valid;
                buffers[i] = bad;
                assert_eq!(ask(buffers), REFUSED);
                assert_eq!(output, [9; 4]);
            }
        }
        assert_eq!(ask(valid), DONE);
        assert_eq!(output, [7; 4]);
        let failed = pass(
            ([1u32].as_ptr(), 1),
            ([1f32].as_ptr(), 1),
            (no_input(), 0),
            valid,
            (output.as_mut_ptr(), 4),
            true,
            |_, _, _, _, _| panic!("a panic on purpose"),
        );
        assert_eq!(failed, FAILED);
        assert_eq!(output, [0; 4]);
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
    fn read(answer: LoomBridgeAnswer) -> Vec<u8> {
        assert_eq!(answer.state, DONE);
        let mut bytes = vec![0; answer.length];
        assert!(loom_bridge_read(answer.id, bytes.as_mut_ptr(), bytes.len()));
        assert!(loom_bridge_free(answer.id));
        bytes
    }
    fn frame(answer: LoomBridgeAnswer) -> Vec<u8> {
        let bytes = read(answer);
        assert!(bytes.starts_with(b"LPF1"));
        bytes
    }

    fn packed(fields: &[Vec<u8>]) -> Vec<u8> {
        [b"LPI1".to_vec(), list(fields)].concat()
    }

    mod selection;
    mod code_field;
    mod people;
    mod key_entry;
    mod search_focus;
    mod time_picker;

    #[test]
    fn glass_press_answers_include_the_pressed_pane_and_its_frame() {
        let id = crate::page::motion_tests::test_page(r##"state taps = 0
        ZStack {
            if true { Rect().frame(width: 40, height: 30).glass(interactive: true, ancestorPress: true) }
        }.frame(width: 90, height: 60).ripple("#00000000").onTap { taps += 1 }.onLongPress { taps += 10 }"##);
        let send = |event, time| {
            let input = packed(&[b"\x05\x12\0\0\0pointerWithRipples".to_vec(), event, int(170), int(680), int(0), int(time), vec![2], int(3), int(0)]);
            let packet = [b"LPS1".to_vec(), input].concat();
            read(crate::page::step(id, Some(&packet), crate::page::Output::Advance))
        };
        let down = || list(&[int(0), int(170), int(680), int(1)]);
        let up = || list(&[int(1), int(170), int(680), vec![0], vec![1]]);
        let answer = send(down(), 1);
        let pane = &answer[answer.len() - 41..];
        assert_eq!(pane[0], 1);
        for (i, expected) in [190., 665., 40., 30.].into_iter().enumerate() {
            let at = 9 + i * 8;
            assert_eq!(f64::from_le_bytes(pane[at..at + 8].try_into().unwrap()), expected);
        }
        let changed = |reply: Vec<u8>| u32::from_le_bytes(reply[12..16].try_into().unwrap());
        send(list(&[int(7)]), 1);
        assert_eq!(changed(send(up(), 1)), 0);
        send(down(), 2);
        assert_eq!(changed(send(list(&[int(12), int(170), int(680)]), 3)), 1);
        assert_eq!(changed(send(up(), 3)), 0);
        send(down(), 4);
        assert_eq!(changed(send(up(), 4)), 1);
        assert!(crate::free(id));
    }

    #[test]
    fn a_notice_of_the_host_is_read_back_until_its_time_is_over() {
        let doc = document();
        let surface = list(&[int(100), int(80), int(0), int(1), int(1), int(8), vec![0], int(0)]);
        let config = packed(&[surface, list(&[]), list(&[]), list(&[])]);
        let page = loom_page_open(doc.as_ptr(), doc.len(), 2, config.as_ptr(), config.len());
        assert_eq!(page.state, DONE);
        let silent = b"LPA1\0\0\0\0\0".to_vec();
        assert_eq!(read(crate::page::speech(page.id, 1, 1., false)), silent);
        assert!(crate::page::announce(page.id, "Sent").is_some());
        let told = [b"LPA1\x01\0\0\0\xfe\xff\xff\xff\x04\0\0\0Sent\x01".as_slice(), &4f64.to_le_bytes()].concat();
        assert_eq!(read(crate::page::speech(page.id, 2, 2., false)), told);
        assert_eq!(read(crate::page::speech(page.id, 3, 4., false)), silent);
        assert!(loom_bridge_free(page.id));
        assert_ne!(crate::page::speech(page.id, 4, 5., false).state, DONE);
        assert!(!crate::page::announce(page.id, "Late").is_some());
    }

    #[test]
    fn accessibility_rejects_held_rows_after_a_sibling_reorders_or_removes_them() {
        use loom_runtime::session::{Input, packet::page};
        let doc = crate::page::motion_tests::test_document(r#"
            state rows = [1,2]
            state count = 0
            VStack(spacing: 0) {
                for row in rows key row {
                    Text("Same").frame(width: 100, height: 40).accessibilityAction(["Swap", "Hide", "Choose"]) {
                        if action == 0 { rows = [2,1] } else if action == 1 { rows = [1] } else { count += row }
                    }
                }
                Text("private").accessibility(role: "sensitive")
                Spacer()
            }"#);
        let id = crate::page::host::tests::hosted_document(&doc, 1);
        let exposes = |sensitive| read(loom_page_told(id, sensitive, 0., 0., 200., 100., std::ptr::null(), 0)).windows(7).any(|s| s == b"private");
        assert!(exposes(true));
        assert!(!exposes(false));
        let rows = || {
            let data = read(loom_page_told(id, false, 0., 0., 200., 54., std::ptr::null(), 0));
            let revision = u64::from_le_bytes(data[..8].try_into().unwrap());
            let items = page(&data[12..], |packet| {
                let Input::List(rows) = packet else { panic!() };
                rows.iter().filter_map(|&row| {
                    let Input::List(fields) = row else { panic!() };
                    let (Input::Int(id), Input::Int(0), Input::Double(height), Input::Text("Same")) =
                        (fields[0], fields[1], fields[10], fields[12]) else { return None };
                    Some((id, height))
                }).collect::<Vec<_>>()
            }).unwrap();
            (revision, items)
        };
        let press = |revision, identity, command| {
            let query = packed(&[int(identity), vec![1], int(command)]);
            loom_page_accessibility_action(id, revision, 0, 15, query.as_ptr(), query.len())
        };
        let (first, original) = rows();
        let [(a, 40.), (b, 14.)] = original[..] else { panic!("{original:?}") };
        assert_ne!(a, b);
        read(press(first, a, 0));
        let stale = press(first, b, 2);
        assert_eq!((stale.state, stale.reason), (REFUSED, 3));
        let (next, swapped) = rows();
        assert_eq!(swapped, [(b, 40.), (a, 14.)]);
        read(press(next, a, 1));
        assert_eq!(press(next, b, 2).reason, 3);
        let (last, remaining) = rows();
        assert_eq!(remaining, [(a, 40.)]);
        read(press(last, a, 2));
        assert_eq!(crate::with_page_snapshot(id, |s| s.session.state()[1]), Some(loom_runtime::model::Value::Int(1)));
        assert!(loom_bridge_free(id));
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
        let cfg = packed(&[surface.clone(), list(&[]), list(&[]), list(&[])]);
        let page = loom_page_open(doc.as_ptr(), doc.len(), 2, cfg.as_ptr(), cfg.len());
        assert_eq!(page.state, DONE);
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
        let stale = activate(revision - 1);
        assert_eq!(stale.state, REFUSED);
        assert_eq!(stale.reason, 3);
        assert_eq!(count(), loom_runtime::model::Value::Int(2));
        assert!(read(activate(revision)).starts_with(b"LPF1"));
        assert_eq!(count(), loom_runtime::model::Value::Int(3));
        assert!(loom_bridge_free(page.id));
        assert_eq!(loom_page_accessibility(page.id).state, REFUSED);
    }

    #[test]
    fn a_sign_is_drawn_by_the_next_step_and_a_wrong_one_is_refused() {
        use loom_runtime::display::{Effect, Step};
        let hex = include_str!("../../runtime/tests/fixtures/press-answers.txt").trim();
        let doc: Vec<_> = (0..hex.len())
            .step_by(2)
            .map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap())
            .collect();
        let packed = |fields: &[Vec<u8>]| [b"LPI1".to_vec(), list(fields)].concat();
        let surface = list(&[100, 280, 0, 1, 1, 8, 4, 0].map(int));
        let cfg = packed(&[surface, list(&[]), list(&[]), list(&[])]);
        let page = loom_page_open(doc.as_ptr(), doc.len(), 2, cfg.as_ptr(), cfg.len());
        assert_eq!(page.state, DONE);
        let text = |s: &str| [&[5], &(s.len() as u32).to_le_bytes()[..], s.as_bytes()].concat();
        let ask = |signs: &[Vec<u8>]| {
            let data = packed(signs);
            let answer = loom_page_point_out(page.id, data.as_ptr(), data.len());
            assert_eq!((answer.id, answer.length), (0, 0));
            answer.state
        };
        let shown = || {
            let motion = loom_page_motion(page.id);
            let mut bytes = vec![0; motion.length];
            assert!(loom_bridge_read(motion.id, bytes.as_mut_ptr(), bytes.len()));
            assert!(loom_bridge_free(motion.id));
            let faded = crate::with_page_snapshot(page.id, |s| {
                let commands = &s.display.drawing().unwrap().commands;
                commands.iter().filter(|c| matches!(c.step, Step::Group { effect: Effect::Opacity(_), .. })).count()
            });
            let due = f64::from_le_bytes(bytes[1..9].try_into().unwrap());
            (bytes[0] == 1, due.is_finite(), faded.unwrap())
        };
        let advance = |time: f64| {
            let idle = [&b"LPI0"[..], &time.to_le_bytes()].concat();
            assert_eq!(loom_page_advance(page.id, idle.as_ptr(), idle.len()).state, DONE);
        };
        let gone = || text("gone");
        for wrong in [
            vec![],
            vec![list(&[int(0), gone(), text("now")])],
            vec![list(&[int(1), gone(), int(1)])],
            vec![list(&[int(2), int(1), int(1)])],
            vec![list(&[int(3), gone()]), list(&[int(4), gone()])],
            vec![list(&[int(3), gone()]); 33],
        ] {
            assert_eq!(ask(&wrong), REFUSED);
        }
        assert_eq!(shown(), (false, false, 0));
        let signs = [
            list(&[int(0), gone(), int(0)]),
            list(&[int(1), text("nobody"), vec![2]]),
            list(&[int(2), gone(), int(0)]),
            list(&[int(3), gone()]),
        ];
        assert_eq!(ask(&signs), DONE);
        assert_eq!(shown(), (true, false, 0));
        advance(0.5);
        assert_eq!(shown(), (false, true, 1));
        advance(1.);
        assert_eq!(shown(), (false, false, 0));
        assert!(loom_bridge_free(page.id));
        assert_eq!(ask(&signs), REFUSED);
    }

    #[test]
    fn named_actions_are_told_and_performed_by_their_place() {
        let hex = include_str!("../../runtime/tests/fixtures/named-actions.txt").trim();
        let doc: Vec<_> = (0..hex.len())
            .step_by(2)
            .map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap())
            .collect();
        let packed = |fields: &[Vec<u8>]| [b"LPI1".to_vec(), list(fields)].concat();
        let read = |answer: LoomBridgeAnswer| {
            assert_eq!(answer.state, DONE);
            let mut bytes = vec![0; answer.length];
            assert!(loom_bridge_read(answer.id, bytes.as_mut_ptr(), bytes.len()));
            assert!(loom_bridge_free(answer.id));
            bytes
        };
        let surface = list(&[350, 660, 0, 1, 1, 8, 4, 0].map(int));
        let cfg = packed(&[surface, list(&[]), list(&[]), list(&[])]);
        let page = loom_page_open(doc.as_ptr(), doc.len(), 2, cfg.as_ptr(), cfg.len());
        assert_eq!(page.state, DONE);
        let tree = read(loom_page_accessibility(page.id));
        let told = |actions: &[(u32, &str)]| {
            let mut bytes = (actions.len() as u32).to_le_bytes().to_vec();
            for (index, name) in actions {
                bytes.push(3);
                bytes.extend(index.to_le_bytes());
                bytes.extend((name.len() as u32).to_le_bytes());
                bytes.extend(name.as_bytes());
            }
            tree.windows(bytes.len()).any(|part| part == bytes)
        };
        assert!(told(&[(1, "Ann")]) && told(&[(0, "Reset")]) && told(&[(1, "Second")]));
        assert!(told(&[(0, "Call"), (1, "Write")]) && !told(&[(0, ""), (1, "Ann")]));
        let perform = |action, fields: &[Vec<u8>]| {
            let data = packed(fields);
            let revision = crate::with_page_snapshot(page.id, |s| s.revision).unwrap();
            loom_page_accessibility_action(page.id, revision, 0, action, data.as_ptr(), data.len())
        };
        let chosen = || {
            crate::with_page_snapshot(page.id, |s| s.session.values().text(s.session.state()[0]))
                .unwrap()
                .unwrap()
        };
        for (action, fields) in [
            (3, vec![int(0)]),
            (3, vec![int(2)]),
            (3, vec![int(-1)]),
            (3, vec![int(1); 4]),
            (3, vec![]),
            (0, vec![int(1)]),
            (4, vec![int(1)]),
            (5, vec![int(0)]),
            (5, vec![int(2)]),
            (6, vec![int(0)]),
        ] {
            assert_eq!(perform(action, &fields).state, REFUSED);
        }
        assert_eq!(chosen(), "");
        assert!(read(perform(3, &[int(1)])).starts_with(b"LPF1"));
        assert_eq!(chosen(), "card 1");
        assert!(loom_bridge_free(page.id));
    }

    #[test]
    fn moves_swipes_and_names_are_told_in_their_order_and_performed() {
        let hex = include_str!("../../runtime/tests/fixtures/row-actions.txt").trim();
        let doc: Vec<_> = (0..hex.len())
            .step_by(2)
            .map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap())
            .collect();
        let packed = |fields: &[Vec<u8>]| [b"LPI1".to_vec(), list(fields)].concat();
        let read = |answer: LoomBridgeAnswer| {
            assert_eq!(answer.state, DONE);
            let mut bytes = vec![0; answer.length];
            assert!(loom_bridge_read(answer.id, bytes.as_mut_ptr(), bytes.len()));
            assert!(loom_bridge_free(answer.id));
            bytes
        };
        let surface = list(&[350, 660, 0, 1, 1, 8, 4, 0].map(int));
        let cfg = packed(&[surface, list(&[]), list(&[]), list(&[])]);
        let page = loom_page_open(doc.as_ptr(), doc.len(), 2, cfg.as_ptr(), cfg.len());
        assert_eq!(page.state, DONE);
        let tree = read(loom_page_accessibility(page.id));
        let mut told = 4u32.to_le_bytes().to_vec();
        for (action, index, name) in [(5, 1u32, "Move Down"), (4, 0, "Pin"), (4, 2, "Delete"), (3, 1, "Open")] {
            told.push(action);
            told.extend(index.to_le_bytes());
            told.extend((name.len() as u32).to_le_bytes());
            told.extend(name.as_bytes());
        }
        assert!(tree.windows(told.len()).any(|part| part == told));
        let perform = |action, index| {
            let data = packed(&[int(index)]);
            let revision = crate::with_page_snapshot(page.id, |s| s.revision).unwrap();
            loom_page_accessibility_action(page.id, revision, 0, action, data.as_ptr(), data.len())
        };
        for (action, index) in [(3, 0), (4, 1), (4, 3), (5, 0)] {
            assert_eq!(perform(action, index).state, REFUSED);
        }
        for (action, index, log) in [(3, 1, "named 1"), (4, 2, "delete"), (5, 1, "0 1")] {
            assert!(read(perform(action, index)).starts_with(b"LPF1"));
            let shown = crate::with_page_snapshot(page.id, |s| s.session.values().text(s.session.state()[0]));
            assert_eq!(shown.unwrap().unwrap(), log);
        }
        assert!(loom_bridge_free(page.id));
    }

    #[test]
    fn the_links_of_a_text_are_told_and_opened() {
        let hex = include_str!("../../runtime/tests/fixtures/text-links.txt").trim();
        let doc: Vec<_> = (0..hex.len())
            .step_by(2)
            .map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap())
            .collect();
        let packed = |fields: &[Vec<u8>]| [b"LPI1".to_vec(), list(fields)].concat();
        let read = |answer: LoomBridgeAnswer| {
            assert_eq!(answer.state, DONE);
            let mut bytes = vec![0; answer.length];
            assert!(loom_bridge_read(answer.id, bytes.as_mut_ptr(), bytes.len()));
            assert!(loom_bridge_free(answer.id));
            bytes
        };
        let surface = list(&[350, 660, 0, 1, 1, 8, 4, 0].map(int));
        let text = |words: &str| [&[5][..], &(words.len() as u32).to_le_bytes(), words.as_bytes()].concat();
        let texts = [(1, "See [the **rules**](rules) or [help](help)"), (2, "[Site](site)")];
        let measured = [350, 90].map(|width| {
            texts.map(|(instance, words)| {
                list(&[int(0), int(instance), text(words), int(0), int(width), int(90), int(16), vec![2]])
            })
        });
        let cfg = packed(&[surface, list(&measured.concat()), list(&[]), list(&[])]);
        let page = loom_page_open(doc.as_ptr(), doc.len(), 2, cfg.as_ptr(), cfg.len());
        assert_eq!(page.state, DONE);
        let tree = read(loom_page_accessibility(page.id));
        let told = |links: &[(u32, &str, &str)], is_answered: u8| {
            let mut bytes = (links.len() as u32).to_le_bytes().to_vec();
            for (start, text, target) in links {
                bytes.extend(start.to_le_bytes());
                bytes.extend((text.len() as u32).to_le_bytes());
                for part in [text, target] {
                    bytes.extend((part.len() as u32).to_le_bytes());
                    bytes.extend(part.as_bytes());
                }
                bytes.push(is_answered);
            }
            tree.windows(bytes.len()).any(|part| part == bytes)
        };
        assert!(told(&[(4, "the rules", "rules"), (17, "help", "help")], 1));
        assert!(told(&[(0, "Site", "site")], 0));
        let perform = |row, action, fields: &[Vec<u8>]| {
            let data = packed(fields);
            let revision = crate::with_page_snapshot(page.id, |s| s.revision).unwrap();
            loom_page_accessibility_action(page.id, revision, row, action, data.as_ptr(), data.len())
        };
        let at = [0; 4].map(int);
        for (row, action, fields) in [(0, 6, &[int(2)][..]), (1, 6, &[int(0)]), (1, 0, &at), (0, 6, &at)] {
            assert_eq!(perform(row, action, fields).state, REFUSED);
        }
        for (index, target) in [(1, "help"), (0, "rules")] {
            assert!(read(perform(0, 6, &[int(index)])).starts_with(b"LPF1"));
            let shown = crate::with_page_snapshot(page.id, |s| s.session.values().text(s.session.state()[0]));
            assert_eq!(shown.unwrap().unwrap(), target);
        }
        assert!(loom_bridge_free(page.id));
    }

    #[test]
    fn the_segments_of_a_row_are_told_and_selected() {
        let hex = "4c4f4f4d0400040003746162014101420001010300000000011a000341000602050205032502000a00039003000000000700";
        let doc: Vec<_> = (0..hex.len())
            .step_by(2)
            .map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap())
            .collect();
        let packed = |fields: &[Vec<u8>]| [b"LPI1".to_vec(), list(fields)].concat();
        let read = |answer: LoomBridgeAnswer| {
            assert_eq!(answer.state, DONE);
            let mut bytes = vec![0; answer.length];
            assert!(loom_bridge_read(answer.id, bytes.as_mut_ptr(), bytes.len()));
            assert!(loom_bridge_free(answer.id));
            bytes
        };
        let surface = list(&[350, 660, 0, 1, 1, 8, 4, 0].map(int));
        let cfg = packed(&[surface, list(&[]), list(&[]), list(&[])]);
        let page = loom_page_open(doc.as_ptr(), doc.len(), 2, cfg.as_ptr(), cfg.len());
        assert_eq!(page.state, DONE);
        let tells = |selected: usize| {
            let mut told = (1u32 << 5 | 1 << 12).to_le_bytes().to_vec();
            told.extend(2u32.to_le_bytes());
            for (index, title) in [b'A', b'B'].into_iter().enumerate() {
                told.extend(1u32.to_le_bytes());
                told.extend([title, u8::from(index == selected), 0]);
            }
            assert!(read(loom_page_accessibility(page.id)).ends_with(&told));
        };
        let select = |index| {
            let data = packed(&[int(index)]);
            let revision = crate::with_page_snapshot(page.id, |s| s.revision).unwrap();
            loom_page_accessibility_action(page.id, revision, 0, 7, data.as_ptr(), data.len())
        };
        tells(0);
        assert_eq!(select(2).state, REFUSED);
        assert!(read(select(1)).starts_with(b"LPF1"));
        tells(1);
        assert!(loom_bridge_free(page.id));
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
            crate::page::refresh_environment(page.id, Some(&invalid)).state,
            REFUSED
        );
        assert_eq!(colors().0, revision);
        let refresh = palette(1);
        frame(crate::page::refresh_environment(page.id, Some(&refresh)));
        assert_eq!(colors(), (revision + 1, [1., 0., 1., 1.], background));
        assert!(loom_bridge_free(page.id));
    }

    #[test]
    fn opening_source_answers_follow_arguments_and_notify_the_document() {
        let doc = [
            76, 79, 79, 77, 4, 0, 6, 0, 6, 112, 101, 114, 105, 111, 100, 5, 116, 105, 99, 107, 115,
            4, 115, 101, 101, 110, 8, 116, 105, 109, 101, 46, 110, 111, 119, 6, 99, 104, 97, 110,
            103, 101, 0, 3, 1, 3, 2, 2, 3, 0, 3, 3, 0, 1, 4, 3, 1, 1, 0, 3, 2, 0, 0, 5, 2, 6, 5, 1,
            1, 1, 1, 1, 7, 1, 1, 0, 2, 2, 0, 1, 17, 0, 2, 10, 0, 3, 60, 11, 0, 3, 60, 0, 0, 1, 5,
            1, 0, 1, 1, 0, 1, 0, 7, 0,
        ];
        let name = |s: &str| {
            let mut bytes = vec![5];
            bytes.extend((s.len() as u32).to_le_bytes());
            bytes.extend(s.as_bytes());
            bytes
        };
        let binding = list(&[name("time.now"), int(2), int(0), int(0), int(1)]);
        let answer = |period, value| {
            list(&[
                name("source"),
                name("time.now"),
                list(&[int(period)]),
                int(value),
            ])
        };
        let cfg = packet(list(&[binding]), list(&[answer(2, 32), answer(1, 19)]));
        let page = loom_page_open(doc.as_ptr(), doc.len(), 2, cfg.as_ptr(), cfg.len());
        assert_eq!(page.state, DONE);
        let state = || crate::with_page_snapshot(page.id, |s| s.session.state().to_vec()).unwrap();
        let turn = |event| {
            let batch = packet(list(&[event]), list(&[]));
            frame(crate::page::step(page.id, Some(&batch), crate::page::Output::Display));
        };
        use loom_runtime::model::Value::Int;
        assert_eq!(state(), [Int(1), Int(19), Int(19)]);
        turn(list(&[int(0), int(0), int(2)]));
        assert_eq!(state(), [Int(2), Int(19), Int(19)]);
        turn(list(&[int(4), int(1), int(2), int(42)]));
        assert_eq!(state(), [Int(2), Int(42), Int(42)]);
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
            crate::page::step(page.id, Some(&commands), crate::page::Output::Display)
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
        let packet = [b"LPS1".to_vec(), packed(&[string("send"), int(1), handler(generation + 1)])].concat();
        let stale = crate::page::step(page.id, Some(&packet), crate::page::Output::Advance);
        assert_eq!((stale.id, stale.state, stale.reason), (0, REFUSED, 3));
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
        let initial = read(crate::page::step(page.id, Some(&[]), crate::page::Output::Host));
        assert!(initial.starts_with(b"LPH1"));
        assert_eq!(&initial[28..], &[0; 6]);
        let mut handler = vec![5, 4, 0, 0, 0];
        handler.extend(b"size");
        let turn = packet(
            list(&[list(&[int(1), handler, list(&[int(52)])])]),
            list(&[]),
        );
        let next = read(crate::page::step(page.id, Some(&turn), crate::page::Output::Host));
        let mut effects = vec![1, 0, 0, 0, 3, 12, 0, 0, 0];
        effects.extend(b"screenResult");
        effects.extend(1u32.to_le_bytes());
        effects.extend(int(52));
        assert_eq!(&next[30..], effects);
        let display = frame(crate::page::frame(page.id));
        assert_eq!(&display[4..30], &next[4..30]);
        let mut idle = b"LPI0".to_vec();
        idle.extend(0f64.to_le_bytes());
        let idle = crate::page::step(page.id, Some(&idle), crate::page::Output::Host);
        assert_eq!((idle.id, idle.length, idle.state), (0, 0, DONE));
        assert!(loom_bridge_free(page.id));
    }

    #[test]
    fn a_host_action_changes_the_live_session_before_the_next_display() {
        let doc = document();
        let cfg = packet(list(&[]), list(&[list(&[int(0), int(40)])]));
        let page = loom_page_open(doc.as_ptr(), doc.len(), 2, cfg.as_ptr(), cfg.len());
        let transact = |args: &[Vec<u8>]| {
            let mut data = b"LPS1LPI1".to_vec();
            data.extend(list(args));
            let result = loom_page_advance(page.id, data.as_ptr(), data.len());
            assert_eq!(result.state, DONE);
            let mut bytes = vec![0; result.length];
            assert!(loom_bridge_read(result.id, bytes.as_mut_ptr(), bytes.len()));
            assert!(loom_bridge_free(result.id));
            bytes
        };
        let label = |word: &[u8; 4]| [b"\x05\x04\0\0\0".as_slice(), word].concat();
        let read = || transact(&[label(b"read"), int(0)]);
        let send = |event| transact(&[label(b"send"), int(1), event]);
        let revision = || crate::with_page_snapshot(page.id, |s| s.revision).unwrap();
        let first = revision();
        assert_eq!(read(), int(40));
        let changed = send(list(&[int(9), int(0), list(&[])]));
        assert_eq!(&changed[12..], &[1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]);
        let next = read();
        assert_ne!(next, int(40));
        assert_eq!(revision(), first);
        let unchanged = send(list(&[int(0), int(0), next.clone()]));
        assert_eq!(&unchanged[12..], &[0; 8]);
        let empty = packet(list(&[]), list(&[]));
        frame(crate::page::step(page.id, Some(&empty), crate::page::Output::Display));
        assert_ne!(revision(), first);
        assert_eq!(next, read());
        assert!(loom_bridge_free(page.id));
    }

    #[test]
    fn page_replies_separate_a_miss_busy_stale_malformed_and_empty() {
        let doc = document();
        let cfg = packet(list(&[]), list(&[]));
        let page = loom_page_open(doc.as_ptr(), doc.len(), 2, cfg.as_ptr(), cfg.len());
        let ask = |p: &[u8]| loom_page_observe(page.id, p.as_ptr(), p.len());
        let refused = |answer: LoomBridgeAnswer, reason| {
            assert_eq!((answer.state, answer.reason, answer.id, answer.length), (REFUSED, reason, 0, 0));
        };
        let empty = packed(&[b"\x05\x0a\0\0\0glideOwner".to_vec()]);
        let scope = packed(&[b"\x05\x05\0\0\0scope".to_vec()]);
        let original = read(ask(&scope));
        let step = |data: &[u8]| crate::page::step(page.id, Some(&data), crate::page::Output::Display);
        crate::with_page_snapshot(page.id, |_| {
            refused(ask(&empty), 2);
            refused(step(&cfg), 2);
        }).unwrap();
        let mut edit = packet(list(&[list(&[int(0), int(0), int(91)])]), list(&[]));
        edit.push(0);
        refused(step(&edit), 5);
        refused(step(&[b"LPI0".as_slice(), &f64::NAN.to_le_bytes()].concat()), 5);
        assert_eq!(read(ask(&scope)), original);
        assert!(read(ask(&empty)).is_empty());
        refused(ask(&packed(&[b"\x05\x05\0\0\0frame".to_vec(), b"\x05\x04\0\0\0gone".to_vec()])), 1);
        assert!(loom_bridge_free(page.id));
        refused(ask(&scope), 3);
        refused(step(&cfg), 3);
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
        frame(crate::page::step(page.id, Some(&update), crate::page::Output::Display));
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
            let answer = crate::page::translations(Some(&bytes));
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
            frame(crate::page::frame(id))
                .windows(expected.len())
                .any(|w| w == expected)
        };
        assert!(in_language(first.id, b"Chats"));
        let other = table("Discussions");
        let mut refresh = packet(list(&[]), list(&[]));
        refresh[5..9].copy_from_slice(&5u32.to_le_bytes());
        refresh.extend(int(other as i64));
        let updated = frame(crate::page::refresh_environment(first.id, Some(&refresh)));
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
        let req = crate::page::requirements(Some(&doc), 2, Some(&cfg));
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
        let initial = frame(crate::page::frame(page.id));
        assert!(initial.windows(9).any(|v| v == b"1,234,567"));
        let set = list(&[list(&[int(0), int(0), int(7654321)])]);
        let row = format_row(7654321, "7,654,321");
        let invalid = extended(set.clone(), list(&[row.clone(), row.clone()]));
        let rejected = crate::page::step(page.id, Some(&invalid), crate::page::Output::Display);
        assert_eq!(rejected.state, REFUSED);
        assert_eq!(initial, frame(crate::page::frame(page.id)));
        let update = extended(set, list(&[row]));
        let changed = frame(crate::page::step(page.id, Some(&update), crate::page::Output::Display));
        assert!(changed.windows(9).any(|v| v == b"7,654,321"));
        let refreshed = packet(list(&[]), list(&[format_row(7654321, "7.654.321")]));
        let refreshed = frame(crate::page::refresh_environment(page.id, Some(&refreshed)));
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
                crate::page::requirements(Some(&doc), 2, Some(&cfg));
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
                assert_eq!(crate::page::frame(page.id).state, REFUSED);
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
            let vectors = crate::page::vectors(page.id);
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
            let first = frame(crate::page::frame(page.id));
            let mut idle = b"LPI0".to_vec();
            idle.extend_from_slice(&0f64.to_le_bytes());
            let same = crate::page::step(page.id, Some(&idle), crate::page::Output::Display);
            assert_eq!((same.id, same.length, same.state), (0, 0, DONE));
            let change = packet(list(&[list(&[int(0), int(0), int(36)])]), list(&[]));
            assert_eq!(
                crate::page::step(page.id, Some(&change[..change.len() - 1]), crate::page::Output::Display).state,
                REFUSED
            );
            let next = frame(crate::page::step(page.id, Some(&change), crate::page::Output::Display));
            assert_eq!(first[4..12], next[4..12]);
            assert_ne!(first[12..20], next[12..20]);
            assert_ne!(first[30..], next[30..]);
            assert_eq!(next, frame(crate::page::frame(page.id)));
            let change = packet(list(&[list(&[int(0), int(0), int(47)])]), list(&[]));
            let advanced = loom_page_advance(page.id, change.as_ptr(), change.len());
            assert_eq!((advanced.id, advanced.length, advanced.state), (0, 0, DONE));
            assert_eq!(
                crate::with_page_snapshot(page.id, |s| s.session.state()[0]),
                Some(loom_runtime::model::Value::Int(47))
            );
            assert!(loom_bridge_free(page.id));
            assert_eq!(crate::page::frame(page.id).state, REFUSED);
        }
    }
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_quote_slice(
    width: usize,
    height: usize,
    w: f64,
    h: f64,
    radius: f64,
    line: f64,
    title: f64,
    fill: u32,
    header: u32,
    tint: u32,
    secondary: u64,
    tertiary: u64,
    x: f64, y: f64, wide: f64, tall: f64,
) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || crate::bytes(|| {
        crate::picture::quote_slice(width, height, [w, h], radius, line, title, fill, header, tint, secondary, tertiary, [x, y, wide, tall])
    }))
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_vector(
    width: usize,
    height: usize,
    current: u32,
    tint: u64,
    placement: crate::picture::VectorPlacement,
    vector: *const u8,
    length: usize,
) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        lend(vector, length, |source| {
            crate::bytes(|| placement.vector(width, height, current, tint, source?))
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_png(
    rows: crate::picture::Rows,
    rgba: bool,
    pixels: *const u8,
    length: usize,
) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        lend(pixels, length, |data| {
            crate::bytes(|| {
                loom_wire_bytes::encode_png_rows(
                    u32::try_from(rows.width).ok()?,
                    u32::try_from(rows.height).ok()?,
                    rows.stride,
                    data?,
                    rgba,
                )
            })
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
    use loom_render::picture::{PictureBitmap, PictureClip, PictureImage};

    #[test]
    fn immediate_pictures_write_padded_rows_and_refuse_aliases() {
        let mut result = [9; 16];
        let draw = |source: *const u8, count, output, length| {
            fill(source, count, output, length, |source, cleared| {
                let image = PictureImage::new(source, 1, 2, 8);
                PictureBitmap::draw_into(
                    [1, 2],
                    8,
                    source.is_empty(),
                    &[],
                    image.as_slice(),
                    cleared,
                )
                .is_ok()
            })
        };
        assert_eq!(draw(no_input(), 0, result.as_mut_ptr(), 16), DONE);
        assert_eq!(
            result,
            [0, 0, 0, 255, 0, 0, 0, 255, 0, 0, 0, 255, 0, 0, 0, 255]
        );
        assert_eq!(draw(result.as_ptr(), 16, result.as_mut_ptr(), 16), REFUSED);
        assert_eq!(draw(no_input(), 0, result.as_mut_ptr(), 8), REFUSED);
        let bgra = [5; 16];
        assert_eq!(draw(bgra.as_ptr(), 16, result.as_mut_ptr(), 16), DONE);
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
        assert_eq!(
            PictureBitmap::coverage([2, 1], false, &shape).unwrap(),
            [0.75, 1.]
        );
        shape.extend_from_within(..);
        assert_eq!(
            PictureBitmap::coverage([2, 1], true, &shape).unwrap(),
            [0., 0.]
        );
        assert!(loom_pixels::coverage(&shape, 2, 1, false, &mut [0.; 1]).is_err());
        assert!(PictureBitmap::coverage([2, 1], false, &shape[..5]).is_err());
        assert_eq!(
            PictureBitmap::coverage([2, 1], false, &[]).unwrap(),
            [0., 0.]
        );
    }

    #[test]
    fn incremental_paint_preserves_the_source_and_checks_mask_bounds() {
        let original = [0, 0, 0, 255, 0, 0, 0, 255];
        let start = PictureBitmap::from_bgra(2, 1, 8, original.to_vec()).unwrap();
        let mut program = vec![0., 1., 1., 1., 1., 0., 0., 1.];
        for _ in 0..2 {
            program.extend([1., 0., 0., 1., 0., 0.]);
        }
        program.extend([0., 0., 0., 2., 1., 1., 0.5, 2., 1., 0., 0., 2., 1.]);
        let mask = [1.0, 0.5];
        let paint = |count| {
            let clip = PictureClip {
                columns: 1..2,
                rows: 0..1,
                is_crisp: true,
                mask: Some(&mask[..count]),
            };
            start.painted(false, &program, &[], &clip)
        };
        assert!(paint(1).is_err());
        let painted = paint(2).unwrap();
        assert_eq!(start.bgra(), original);
        assert_eq!(painted.bgra(), [0, 0, 0, 255, 128, 0, 0, 255]);
    }

    #[test]
    fn pictures_have_typed_lifetimes_and_packed_rows() {
        let bgra = [3, 2, 1, 4, 9, 9, 7, 6, 5, 8, 9, 9];
        let mut bytes = vec![0; 8];
        let program = [1., 2., 4., 0., 0., 1., 0., 2., 0., 0., 5., 6.];
        assert!(pixels::draw(&program, &bgra, &[], &mut bytes));
        let length = |bitmap: &PictureBitmap| bitmap.bgra().len();
        let image = crate::keep(length, || PictureBitmap::from_bgra(1, 2, 4, bytes).ok());
        assert_eq!((image.state, image.length), (DONE, 8));
        let mut packed = [0; 8];
        assert!(loom_picture_read(
            image.id,
            packed.as_mut_ptr(),
            packed.len()
        ));
        assert_eq!(packed, [3, 2, 1, 4, 7, 6, 5, 8]);
        let draw = || {
            crate::keep(length, || {
                let source = find::<PictureBitmap>(image.id)?;
                PictureBitmap::draw([1, 1], true, &[], &[source.image()], None).ok()
            })
        };
        let blank = draw();
        assert_eq!(blank.state, DONE);
        assert!(loom_bridge_free(image.id));
        assert!(!loom_picture_read(
            image.id,
            packed.as_mut_ptr(),
            packed.len()
        ));
        assert_eq!(draw().state, REFUSED);
        assert!(!loom_picture_read(
            blank.id,
            packed.as_mut_ptr(),
            packed.len()
        ));
        assert!(loom_picture_read(blank.id, packed.as_mut_ptr(), 4));
        assert_eq!(&packed[..4], &[0, 0, 0, 255]);
        assert!(loom_bridge_free(blank.id));
        assert!(PictureBitmap::draw([8193, 1], false, &[], &[], None).is_err());
    }
}

const EMPTY_HOST_RECT: crate::picture_layer::Rect = crate::picture_layer::Rect {
    x: 0., y: 0., width: 0., height: 0.,
};

#[unsafe(no_mangle)]
extern "C" fn loom_picture_host_frame(
    frame: crate::picture_layer::Rect,
    ax: f64,
    ay: f64,
    transform: crate::picture_layer::Transform,
    dx: f64,
    dy: f64,
    played: crate::picture_layer::Rect,
) -> crate::picture_layer::Rect {
    guard(EMPTY_HOST_RECT, || {
        loom_render::picture_layer::host::motion(frame.into(), [ax, ay], transform.into(), [dx, dy], played.into()).1.into()
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_host_view(
    own: crate::picture_layer::Rect,
    frame: crate::picture_layer::Rect,
    ax: f64,
    ay: f64,
    transform: crate::picture_layer::Transform,
    transforms: bool,
    played: crate::picture_layer::Rect,
    pressed: crate::picture_layer::Rect,
    slot: crate::picture_layer::Transform,
    follows: bool,
) -> crate::picture_layer::Rect {
    guard(crate::picture_layer::Rect { width: 1., height: 1., ..EMPTY_HOST_RECT }, || {
        loom_render::picture_layer::host::HostPose {
            own: own.into(),
            frame: frame.into(),
            anchor: [ax, ay],
            transform: transform.into(),
            transforms,
            played: played.into(),
            pressed: pressed.into(),
            slot: follows.then(|| slot.into()),
        }.offset_and_scale().into()
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_host_fit(kind: u32, w: f64, h: f64, width: f64, height: f64) -> crate::picture_layer::Rect {
    guard(EMPTY_HOST_RECT, || {
        loom_render::picture_layer::host::fitted(kind, [w, h], [width, height]).into()
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_host_align(frame: crate::picture_layer::Rect, scale: f64) -> crate::picture_layer::Rect {
    guard(EMPTY_HOST_RECT, || {
        loom_render::picture_layer::host::whole(frame.into(), scale).into()
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_host_scale(requested: f64, width: f64, height: f64) -> f64 {
    guard(0., || {
        loom_render::picture_layer::host::scale(requested, width, height).unwrap_or(0.)
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_host_area(
    host: u64,
    read: crate::picture_layer::host::Read,
    snapshot: bool,
    visible: crate::picture_layer::Rect,
    scale: f64,
) -> crate::picture_layer::host::Area {
    guard(Default::default(), || {
        crate::picture_layer::host::area(host, read, snapshot, visible, scale)
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_host_draw(
    host: u64,
    read: crate::picture_layer::host::Read,
    draw: crate::picture_layer::host::Draw,
    canvas: u64,
    transform: crate::picture_layer::Transform,
    opacity: f32,
    capture: bool,
    snapshot: bool,
) -> bool {
    guard(false, || {
        crate::picture_layer::host::draw(host, read, draw, canvas, transform, opacity, capture, snapshot)
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_tiles_open() -> LoomBridgeAnswer {
    guard(REFUSED_ANSWER, crate::picture_layer::tiles::open)
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_tiles_stale(id: u64) -> bool {
    guard(false, || crate::picture_layer::tiles::with(id, |t| t.stale()))
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_tiles_invalidate(id: u64, whole: bool, rect: crate::picture_layer::Rect) {
    guard((), || crate::picture_layer::tiles::with(id, |t| t.invalidate((!whole).then(|| rect.into()))))
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_tiles_prepare(id: u64, width: f64, height: f64, scale: f64, planned: bool, view: crate::picture_layer::Rect) {
    guard((), || crate::picture_layer::tiles::with(id, |t| t.prepare([width, height], scale, planned.then(|| view.into()))))
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_tiles_next(id: u64) -> crate::picture_layer::tiles::Tile {
    guard(Default::default(), || crate::picture_layer::tiles::next(id))
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_tiles_painted(id: u64, canvas: u64) {
    guard((), || crate::picture_layer::tiles::painted(id, canvas))
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_tiles_read(id: u64, key: u64, out: *mut u8, length: usize) -> u32 {
    fill(no_input(), 0, out, length, |_, out| {
        crate::picture_layer::tiles::with(id, |t| t.read(key, out))
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_layer_open(frame: crate::picture_layer::Rect) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || crate::picture_layer::open(frame))
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_layer_border(
    id: u64,
    transform: crate::picture_layer::Transform,
    outer: crate::picture_layer::Corners,
    width: f64,
    color: crate::picture_layer::Pixel,
) -> bool {
    guard(false, || {
        crate::picture_layer::border(id, transform, outer, width, color)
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
extern "C" fn loom_picture_layer_read(id: u64, out: *mut u8, length: usize) -> u32 {
    fill(no_input(), 0, out, length, |_, out| {
        crate::picture_layer::read(id, out)
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_layer_clear(id: u64) -> bool {
    guard(false, || crate::picture_layer::clear(id))
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_layer_ink_state(id: u64, operation: u32, value: f64, color: crate::picture_layer::Pixel) -> bool {
    guard(false, || crate::picture_layer::context::state(id, operation, value, color))
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_layer_ink_transform(id: u64, transform: crate::picture_layer::Transform) -> bool {
    guard(false, || crate::picture_layer::context::transform(id, transform))
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_layer_ink_bounds(id: u64) -> crate::picture_layer::context::Bounds {
    guard(Default::default(), || crate::picture_layer::context::bounds(id))
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_layer_ink_shape(
    id: u64,
    operation: u32,
    kind: u32,
    frame: crate::picture_layer::Rect,
    width: f64,
    numbers: *const f64,
    count: usize,
) -> bool {
    guard(false, || {
        lend(readable_empty(numbers, count), count, |path| {
            path.is_some_and(|path| crate::picture_layer::context::shape(id, operation, kind, frame, width, path))
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_layer_pixels(
    id: u64,
    rows: crate::picture::Rows,
    pixels: *const u8,
    length: usize,
    frame: crate::picture_layer::Rect,
    transform: crate::picture_layer::Transform,
    flags: u32,
    tint: crate::picture_layer::Pixel,
    clip: crate::picture_layer::Corners,
) -> bool {
    guard(false, || {
        lend(pixels, length, |bytes| {
            bytes
                .and_then(|data| {
                    loom_pixels::Image::new(data, rows.width, rows.height, rows.stride)
                })
                .is_some_and(|image| {
                    crate::picture_layer::image_pixels(
                        id, image, frame, transform, flags, tint, clip,
                    )
                })
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_picture_layer_ink_image(
    id: u64,
    rows: crate::picture::Rows,
    pixels: *const u8,
    length: usize,
    operation: u32,
    frame: crate::picture_layer::Rect,
) -> bool {
    guard(false, || {
        lend(pixels, length, |bytes| {
            bytes
                .and_then(|data| {
                    loom_pixels::Image::new(data, rows.width, rows.height, rows.stride)
                })
                .is_some_and(|image| {
                    crate::picture_layer::context::image(id, image, operation, frame)
                })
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

border! {
    fill loom_clock_timeline_step = clock::step;
}

#[unsafe(no_mangle)]
extern "C" fn loom_reel_show(element: u64, name: *const u8, length: usize, width: u32, height: u32, is_shown: bool, is_reduced: bool, numbers: *mut u64, count: usize) -> LoomReel {
    guard(LoomReel::default(), || {
        if count == 0 || overlaps(name, length, numbers, count) {
            return LoomReel::default();
        }
        lend(name, length, |name| {
            lend_mut(numbers, count, |numbers| {
                let (Some(Ok(name)), Some(numbers)) = (name.map(std::str::from_utf8), numbers) else { return LoomReel::default() };
                reels::show(element, name, width, height, is_shown, is_reduced, numbers)
            })
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_reel_forget(element: u64) {
    guard((), || reels::forget(element));
}

#[unsafe(no_mangle)]
extern "C" fn loom_reel_take_ask(key: *mut u8, length: usize) -> LoomReelAsk {
    guard(LoomReelAsk::default(), || lend_mut(key, length, |key| key.map(reels::take_ask).unwrap_or_default()))
}

#[unsafe(no_mangle)]
extern "C" fn loom_reel_opened(request: u64, key: *const u8, length: usize, width: u32, height: u32, frames: usize, rate: u32, tintable: bool) {
    guard((), || {
        lend(key, length, |key| {
            let info = (frames > 0).then_some(loom_motion::FrameInfo { width, height, frames, rate, tintable });
            if let Some(key) = key {
                reels::opened(request, key, info);
            }
        })
    });
}

#[unsafe(no_mangle)]
extern "C" fn loom_reel_delivered(request: u64, row_bytes: usize, bytes: *const u8, length: usize, numbers: *mut u64, count: usize) -> bool {
    guard(false, || {
        if count == 0 || overlaps(bytes, length, numbers, count) {
            return false;
        }
        lend(bytes, length, |bytes| {
            lend_mut(numbers, count, |numbers| {
                let (Some(bytes), Some(numbers)) = (bytes, numbers) else { return false };
                reels::delivered(request, row_bytes, bytes, numbers)
            })
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_reel_failed(request: u64) {
    guard((), || reels::failed(request));
}

#[unsafe(no_mangle)]
extern "C" fn loom_reel_released(numbers: *mut u64, count: usize) -> usize {
    guard(0, || lend_mut(numbers, count, |numbers| numbers.map(reels::released).unwrap_or_default()))
}

#[cfg(test)]
mod spelling_tests {
    use super::*;
    use std::ptr::null;

    #[test]
    fn spelling_c_entry_points_refuse_null_and_round_trip() {
        let (aff, dic) = (b"SET UTF-8\nTRY aehlorstw\n", b"2\nhello\nworld\n");
        assert_eq!(loom_spelling_open(null(), 0, dic.as_ptr(), dic.len()).state, REFUSED);
        assert_eq!(loom_spelling_open(aff.as_ptr(), aff.len(), null(), 0).state, REFUSED);
        let opened = loom_spelling_open(aff.as_ptr(), aff.len(), dic.as_ptr(), dic.len());
        assert_eq!(opened.state, DONE);

        let word: Vec<u16> = "wrold".encode_utf16().collect();
        let check = |text| loom_spelling_check(opened.id, text, word.len(), 0, word.len(), usize::MAX, usize::MAX, u64::MAX, true);
        assert_eq!(check(null()).state, REFUSED);
        assert_eq!(loom_spelling_suggestions(opened.id, null(), 1, 0, true, true).state, REFUSED);
        assert_eq!(loom_spelling_suggestions(opened.id, null(), 1, 4, false, false).state, REFUSED);
        let answers = [
            check(word.as_ptr()),
            loom_spelling_suggestions(opened.id, word.as_ptr(), word.len(), 4, false, false),
            loom_spelling_suggestions(opened.id, word.as_ptr(), word.len(), 0, true, true),
        ];
        for answer in answers {
            assert!(answer.state == DONE && loom_bridge_free(answer.id));
        }
        assert!(loom_bridge_free(opened.id));
    }
}

#[unsafe(no_mangle)]
extern "C" fn loom_gltf_components(kind: *const u8, length: usize) -> usize {
    guard(1, || {
        lend(kind, length, |data| {
            data.and_then(|s| std::str::from_utf8(s).ok()).map_or(1, loom_gltf::writer_components)
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_gltf_bounds(values: *const f32, count: usize, output: *mut f32, length: usize) -> u32 {
    guard(FAILED, || fill(values, count, output, length, loom_gltf::write_bounds))
}

#[unsafe(no_mangle)]
extern "C" fn loom_gltf_write(json: *const u8, length: usize, bin: *const u8, size: usize) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        lend(json, length, |json| {
            lend(bin, size, |bin| crate::bytes(|| loom_gltf::write_glb(json?, bin?)))
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_gltf_read(
    model: *const u8,
    length: usize,
    numbers: *const u64,
    count: usize,
    files: *const u8,
    files_length: usize,
) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || {
        lend(model, length, |model| {
            lend(numbers, count, |numbers| {
                lend(files, files_length, |files| {
                    gltf::read(model, numbers, files)
                })
            })
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_model_walk(
    id: u64,
    window: *const u8,
    length: usize,
    base: u64,
    total: usize,
    numbers: *const u64,
    count: usize,
) -> gltf::LoomModelStep {
    guard(gltf::WALK_FAILED, || {
        lend_optional(window, length, |window| {
            lend(numbers, count, |numbers| gltf::walk(id, window, base, total, numbers))
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_model_holds(
    id: u64,
    block: usize,
    values: *const u8,
    length: usize,
    count: usize,
) -> bool {
    guard(false, || {
        gltf::lent(id, block, count, length)
            .is_some_and(|lent| lend(values, lent.bytes, |values| lent.holds(values)))
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_gltf_floats(id: u64, index: usize, output: *mut f32, length: usize) -> bool {
    guard(false, || {
        lend_mut(output, length, |output| gltf::floats(id, index, output))
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_gltf_indices(id: u64, index: usize, output: *mut u32, length: usize) -> bool {
    guard(false, || {
        lend_mut(output, length, |output| gltf::indices(id, index, output))
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_gltf_joints(id: u64, index: usize, output: *mut u16, length: usize) -> bool {
    guard(false, || {
        lend_mut(output, length, |output| gltf::joints(id, index, output))
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_gltf_colors(id: u64, index: usize, output: *mut u8, length: usize) -> bool {
    guard(false, || {
        lend_mut(output, length, |output| gltf::colors(id, index, output))
    })
}

use crate::scroll::{
    self, GlideResult, ScrollEdges, WheelSample, WheelStep,
};
use loom_motion::{GlidePlan, GlideSamples};
use loom_runtime::controls::scroll::Scroller;

macro_rules! control_calls {
    ($(fn $name:ident($($arg:ident:$ty:ty),*) -> $output:ty = $fallback:expr, $work:expr;)*) => {
        $(#[unsafe(no_mangle)]
        extern "C" fn $name($($arg:$ty),*) -> $output {
            guard($fallback, || $work)
        })*
    };
}

#[repr(C)]
#[derive(Default)]
struct PathSize {
    length: usize,
    whole: bool,
}

struct PathOutput<'a> {
    values: &'a mut [f64],
    length: usize,
}

impl PathOutput<'_> {
    fn put<const N: usize>(&mut self, command: [f64; N]) {
        let end = self.length + N;
        if let Some(out) = self.values.get_mut(self.length..end) {
            out.copy_from_slice(&command);
        }
        self.length = end;
    }
}

impl loom_vectors::path::PathSink for PathOutput<'_> {
    const IS_RUNTIME: bool = true;
    const MAX_NUMBER_BYTES: usize = loom_vectors::path::MAX_BYTES;

    fn coordinate_count(&self) -> usize { 0 }
    fn move_to(&mut self, [x, y]: [f64; 2]) { self.put([0., x, y]); }
    fn line_to(&mut self, [x, y]: [f64; 2]) { self.put([1., x, y]); }
    fn quad_to(&mut self, [a, b]: [f64; 2], [x, y]: [f64; 2]) { self.put([2., a, b, x, y]); }
    fn cubic_to(&mut self, [a, b]: [f64; 2], [c, d]: [f64; 2], [x, y]: [f64; 2]) {
        self.put([3., a, b, c, d, x, y]);
    }
    fn continue_arc(&mut self) {}
    fn close(&mut self) { self.put([4.]); }
}

control_calls! {
    fn loom_path_data(text:*const u8,length:usize,output:*mut f64,capacity:usize) -> PathSize = Default::default(), {
        if length > loom_vectors::path::MAX_BYTES || overlaps(text, length, output, capacity) {
            return PathSize::default();
        }
        lend(text, length, |text| lend_written(output, capacity, |output| {
            let mut path = PathOutput { values: output?, length: 0 };
            let whole = loom_vectors::path::read(text?, [0.; 2], usize::MAX, &mut path).is_some();
            Some(PathSize { length: path.length, whole })
        })).unwrap_or_default()
    };
}

control_calls! {
    fn loom_stroke_outlines() -> LoomBridgeAnswer = FAILED_ANSWER, crate::vectors::new_tracer();
    fn loom_stroke_box(id:u64,frame:crate::scroll::ControlRect,inset:f64,tl:f64,tr:f64,br:f64,bl:f64,verbs:*mut u8,n:usize,points:*mut f32,m:usize) -> usize = 0, {
        if overlaps(verbs, n, points, m) { return 0; }
        lend_written(verbs, n, |verbs| lend_written(points, m, |points| {
            crate::vectors::stroke_box(id, frame.into(), inset, [tl, tr, br, bl], verbs?, points?)
        })).unwrap_or_default()
    };
    fn loom_stroke_shifted(dash:*const f64,count:usize,phase:f64,scale:f64) -> bool = false,
        lend(dash, count, |dash| dash.is_some_and(|dash| loom_render::stroke::Trim { dash, phase, scale, ..Default::default() }.is_shifted()));
    fn loom_stroke_trace(id:u64,part:crate::vectors::StrokePart,verbs:*const u8,n:usize,points:*const f32,m:usize,dash:*const f64,count:usize,commands:*mut u8,v:usize,coordinates:*mut f32,p:usize) -> crate::vectors::StrokeSize = Default::default(),
    {
        if overlaps(verbs, n, coordinates, p) || overlaps(points, m, coordinates, p)
            || overlaps(dash, count, coordinates, p) || overlaps(commands, v, coordinates, p)
            || overlaps(verbs, n, commands, v) || overlaps(points, m, commands, v)
            || overlaps(dash, count, commands, v) { return Default::default(); }
        lend(verbs, n, |verbs| lend(points, m, |points| lend(dash, count, |dash| {
            lend_written(commands, v, |commands| lend_written(coordinates, p, |coordinates| {
                crate::vectors::trace(id, part, verbs?, points?, dash?, commands?, coordinates?)
            }))
        }))).unwrap_or_default()
    };
}

#[repr(C)]
#[derive(Clone, Copy)]
struct VectorPathPart {
    verb: i32,
    count: i32,
    point: i32,
    a: f64,
    b: f64,
    c: f64,
    d: f64,
    tx: f64,
    ty: f64,
}

const NO_PATH_BOUNDS: LoomVectorRect = LoomVectorRect { x: 0., y: 0., width: -1., height: 0. };

control_calls! {
    fn loom_vector_path_bounds(part:VectorPathPart,verbs:*const u8,n:usize,points:*const f32,m:usize,moves:bool) -> LoomVectorRect = NO_PATH_BOUNDS, {
        lend(verbs, n, |verbs| lend(points, m, |points| {
            let verbs = verbs?.get(part.verb as usize..)?;
            let verbs = &verbs[..verbs.len().min(usize::try_from(part.count).ok()?)];
            let points = points?.get(part.point as usize..)?.chunks_exact(2).map(|p| {
                let (x, y) = (f64::from(p[0]), f64::from(p[1]));
                [part.a * x + part.c * y + part.tx, part.b * x + part.d * y + part.ty]
            });
            loom_vectors::extent::prefix_bounds(verbs, points, moves)
        })).unwrap_or(NO_PATH_BOUNDS)
    };
}

control_calls! {
    fn loom_compiler_build(call:Option<crate::page::host::Call>) -> LoomBridgeAnswer = FAILED_ANSWER,
        compiler_call(call, crate::compiler::screens::build);
}

use crate::shader::Grid;
use crate::surface_menu;

control_calls! {
    fn loom_surface_menu(source:loom_motion::Rect,destination:loom_motion::Rect,radius:f64,count:isize,reduced:bool,height:f64,inset:loom_motion::Size) -> surface_menu::Status = surface_menu::Status::failed(),
        surface_menu::create(source,destination,radius,count,reduced,height,inset);
    fn loom_surface_menu_step(id:u64,presented:bool,delta:f64,copy:bool) -> surface_menu::Status = surface_menu::Status::failed(),
        surface_menu::step(id,presented,delta,copy);
}

control_calls! {
    fn loom_shader_scatter(w:f64,h:f64,b:f64,requested:f32,trusted:bool) -> Grid = Grid::default(),
        Grid::new(w,h,b,loom_runtime::display::scatter_limit(requested, trusted));
}

use crate::code_editor as code;
use loom_code_editor::sheet::{SheetCell, SheetGrid};

numbers!(SheetCell);

control_calls! {
    fn loom_code_sheet(cells:*mut SheetCell,count:usize) -> SheetGrid = Default::default(),
        lend_written(cells, count, |cells| cells.and_then(SheetGrid::layout).unwrap_or_default());
    fn loom_code_sheet_fits(width:f64,height:f64,scale:f64,used:i64) -> bool = false,
        SheetGrid::fits(loom_code_editor::Size::new(width, height), scale, used);
}


fn code_text<R>(text: *const u8, length: usize, failed: R, work: impl FnOnce(&str) -> R) -> R {
    lend(text, length, |text| match text.map(str::from_utf8) {
        Some(Ok(text)) => work(text),
        _ => failed,
    })
}

use crate::language_server::clock as mock_clock;

crate::border! {
    answer loom_mock_bind = mock_clock::bind;
}

control_calls! {
    fn loom_live_open(debounce:f64,longest:f64) -> LoomBridgeAnswer = FAILED_ANSWER, crate::language_server::live::open(debounce, longest);
    fn loom_mock_open() -> LoomBridgeAnswer = FAILED_ANSWER, mock_clock::open();
    fn loom_mock_schedule(id:u64,time:f64,delay:f64,repeats:bool) -> u64 = 0, mock_clock::schedule(id, time, delay, repeats);
    fn loom_mock_cancel(id:u64,token:u64) -> () = (), mock_clock::cancel(id, token);
    fn loom_mock_pick(id:u64,key:*const u8,length:usize,count:usize,repeat:u8) -> usize = 0,
        code_text(key, length, 0, |key| mock_clock::pick(id, key, count, repeat != 0));
    fn loom_mock_empty(key:*const u8,length:usize) -> u8 = 0, code_text(key, length, 0, mock_clock::empty);
    fn loom_mock_reset(id:u64,scripts:u8) -> () = (), mock_clock::reset(id, scripts != 0);
    fn loom_mock_report(id:u64,key:*const u8,length:usize) -> u8 = 0,
        code_text(key, length, 0, |key| u8::from(mock_clock::report(id, key)));
    fn loom_mock_sleep(millis:f64) -> f64 = 0., mock_clock::sleep(millis);
    fn loom_mock_next(id:u64,start:f64,millis:f64,delivered:usize) -> mock_clock::Due = Default::default(), mock_clock::next(id, start, millis, delivered);
    fn loom_code_chrome(dark:bool) -> LoomBridgeAnswer = FAILED_ANSWER, code::chrome(dark);
    fn loom_code_format_hex(r:f64,g:f64,b:f64,alpha:f64) -> LoomBridgeAnswer = FAILED_ANSWER, code::format_hex(r,g,b,alpha);
    fn loom_code_lines(text:*const u8,length:usize,starts:*mut usize,count:usize) -> code::LineInfo = Default::default(),
        if overlaps(text, length, starts, count) { Default::default() } else {
            code_text(text, length, Default::default(), |s| lend_mut(starts, count, |a| code::line_starts(s, a.unwrap_or_default())))
        };
    fn loom_code_lines_edit(starts:*mut usize,count:usize,old:usize,range:code::Span,text:*const u8,length:usize,new:usize) -> code::LineInfo = Default::default(),
        if overlaps(text, length, starts, count) { Default::default() } else {
            code_text(text, length, Default::default(), |s| lend_written(starts, count, |a| code::line_edit(a.unwrap_or_default(), old, range, s, new)))
        };
    fn loom_code_lines_locate(starts:*const usize,count:usize,length:usize,offset:usize) -> usize = 1,
        lend(starts, count, |a| loom_code_editor::LineOffsetIndex::locate(a.unwrap_or_default(), length, offset));
    fn loom_code_typing(syntax:u8,action:u8,text:*const u16,count:usize,location:isize,length:isize,typed:*const u8,size:usize) -> code::Edit = code::NO_EDIT,
        code_text(typed, size, code::NO_EDIT, |typed| lend(text, count, |text| {
            text.map_or(code::NO_EDIT, |text| code::typing(syntax, action, text, (location, length), typed))
        }));
    fn loom_code_typing_brackets(text:*const u16,count:usize,caret:isize,search:code::Brackets,ignored:bool) -> code::Brackets = code::NO_BRACKETS,
        lend(text, count, |text| code::text_brackets(text.unwrap_or_default(), caret, search, ignored));
    fn loom_code_snippet_caret(snippet:*const u8,length:usize) -> isize = -1,
        code_text(snippet, length, -1, |snippet| loom_code_editor::CodeTyping::caret_in_inserted(snippet).map_or(-1, |caret| caret as isize));
}

control_calls! {
    fn loom_binary_limits() -> loom_runtime::binary::DecodeLimits = loom_runtime::binary::LIMITS, loom_runtime::binary::LIMITS;
    fn loom_binary_prefix(input:*const u8,len:usize,limits:loom_runtime::binary::ReadLimits) -> crate::page::document::tables::Read = crate::page::document::tables::INVALID,
        lend(input,len,|data|data.map_or(crate::page::document::tables::INVALID,|d|crate::page::document::tables::prefix(d,limits)));
    fn loom_document_validate(input:*const u8,len:usize,limits:loom_runtime::binary::ReadLimits,vectors:LoomVectorLimits) -> crate::page::document::tables::Read = crate::page::document::tables::INVALID,
        lend(input,len,|data|data.map_or(crate::page::document::tables::INVALID,|d|crate::page::document::tables::validate(d,limits,vectors)));
    fn loom_handler_arguments(parameters:usize,supplied:usize) -> crate::page::document::Arguments = crate::page::document::arguments(0,0), crate::page::document::arguments(parameters,supplied);
    fn loom_document_async(exclusive:bool,actions:u32) -> bool = true, crate::page::document::asynchronous(exclusive,actions);
    fn loom_document_run(children:*const i32,count:usize) -> u16 = 0, lend(children,count,|d|d.map_or(0,crate::page::document::run));
    fn loom_binary_version(requested:u16,uses:crate::page::document::Uses,asynchronous:bool,shapes:bool,vectors:bool) -> u16 = requested, crate::page::document::version(requested,uses,asynchronous,shapes,vectors);
    fn loom_host_blur_limit(trust:u8) -> f64 = 0.0, crate::page::library::blur_limit(trust);
    fn loom_host_reason(code:u8) -> LoomBridgeAnswer = FAILED_ANSWER, crate::page::library::sensitive_reason(code);
    fn loom_host_allows(trust:u8,access:u8) -> bool = false, crate::page::library::allows(trust,access);
    fn loom_host_restricted(access:u8) -> bool = true, crate::page::library::restricted(access);
    fn loom_host_grants(kind:u8,access:u8,sensitive:bool) -> u64 = u64::MAX, crate::page::library::grants(kind,access,sensitive);
    fn loom_shape_policy() -> crate::page::merge::ShapePolicy = Default::default(), crate::page::merge::shape_policy();
    fn loom_shape_plan(count:usize,size:usize,next:u32) -> crate::page::merge::ShapePlan = Default::default(), crate::page::merge::shape_plan(count,size,next);
    fn loom_shape_recent(count:usize) -> usize = 0, crate::page::merge::recent_slot(count);
    fn loom_shape_pair_slot(occupied:usize,id:u32) -> usize = 0, crate::page::merge::pair_slot(occupied,id);
    fn loom_list_merge(matched:*mut isize,count:usize,removed:*mut isize,old:usize,places:*mut isize,length:usize) -> usize = 0, {
        if overlaps(matched,count,removed,old) || overlaps(matched,count,places,length) || overlaps(removed,old,places,length) { return 0; }
        lend_written(matched,count,|m|lend_written(removed,old,|r|lend_written(places,length,|p|Some(crate::page::merge::merge(m?,r?,p?))))).unwrap_or_default()
    };
    fn loom_color_short(mode:u64,head:u64,tail:u64,len:usize) -> u64 = u64::MAX, crate::page::color::short(mode,head,tail,len);
    fn loom_color_hex(value:u32) -> crate::page::color::Hex = Default::default(), crate::page::color::hex(value);
    fn loom_style_features(input:*const u8,len:usize) -> u16 = 0, lend(input,len,|b| b.map_or(0,crate::page::style::features));
    fn loom_style_feature_names(id:u16) -> LoomBridgeAnswer = FAILED_ANSWER, crate::page::style::feature_names(id);
    fn loom_style_inherited(font:crate::page::style::Font) -> crate::page::style::Inherited = Default::default(), crate::page::style::inherited(font);
    fn loom_style_line_height(value:f64,points:bool,positive:bool) -> u16 = 0, crate::page::style::line_height(value,points,positive);
    fn loom_style_read_height(bits:u16,points:bool) -> f64 = f64::NAN, crate::page::style::read_height(bits,points);
    fn loom_color_pack(c:crate::page::color::Components) -> u32 = 0, loom_runtime::environment::pack_components(c.0);
    fn loom_style_edges(id:u16,n:f64,sides:crate::page::style::Edges) -> crate::page::style::Edges = Default::default(), crate::page::style::edges(id,n,sides);
    fn loom_style_count(id:u16,n:isize,present:bool) -> isize = 0, crate::page::style::count(id,present.then_some(n));
    fn loom_style_crossfade(seconds:f64,present:bool,boolean:bool) -> f64 = 0., crate::page::style::crossfade(seconds,present,boolean);
    fn loom_style_markdown(enabled:bool,links:bool,custom:bool) -> u8 = 0, crate::page::style::markdown(enabled,links,custom);
    fn loom_style_scalar(id:u16,n:f64) -> f64 = f64::NAN, crate::page::style::scalar(id,n);
    fn loom_style_choice(id:u16,text:*const u8,len:usize) -> u8 = 0, code_text(text,len,0,|s|crate::page::style::choice(id,s));
    fn loom_style_short_choice(id:u16,head:u64,tail:u64,len:usize) -> u8 = 0, crate::page::style::short_text(head,tail,len,|name|crate::page::style::choice(id,name));
    fn loom_style_invalidate(subtree:bool,root:bool) -> crate::page::style::Invalidation = crate::page::style::invalidate(true,true), crate::page::style::invalidate(subtree,root);
    fn loom_style_place_child(kind:u8,hidden:bool) -> u8 = 0, crate::page::style::place_child(kind,hidden);
    fn loom_style_page_distance(height:f64,top:f64,bottom:f64) -> f64 = 1.0, (height-top-bottom-24.0).max(1.0);
    fn loom_style_scrolls(kind:u8,pager:bool,disabled:bool,width:f64,height:f64,content_width:f64,content_height:f64) -> bool = false, crate::page::style::scrolls(kind,pager,disabled,width,height,content_width,content_height);
    fn loom_style_page_index(value:f64,count:usize) -> usize = 0, loom_runtime::layout::tree::Tree::page_index(value,count);
    fn loom_style_order_rows(indices:*const i64,count:usize,order:*mut usize) -> bool = false, {
        if overlaps(indices,count,order,count) { return false; }
        lend(indices,count,|data|lend_written(order,count,|out|Some(crate::page::style::order_rows(data?,out?)))).unwrap_or(false)
    };
    fn loom_style_rtl_align(value:u8,natural:bool) -> u8 = value, crate::page::style::rtl_align(value,natural);
    fn loom_style_toggle(key:u16,missing:bool,enabled:bool) -> bool = false, crate::page::style::toggle(key,missing,enabled);
    fn loom_style_layers(enabled:bool,in_scroll:bool) -> u8 = 0, crate::page::style::layers(enabled,in_scroll);
    fn loom_style_radius(numeric:bool,value:f64,missing:bool,truth:bool) -> f64 = -1.0, crate::page::style::radius(numeric,value,missing,truth);
    fn loom_style_extent(text:*const u8,len:usize) -> crate::page::style::Extent = Default::default(), code_text(text,len,Default::default(),crate::page::style::extent);
    fn loom_style_short_extent(head:u64,tail:u64,len:usize) -> crate::page::style::Extent = Default::default(), crate::page::style::short_text(head,tail,len,crate::page::style::extent);
    fn loom_style_coordinate(value:f64,length:bool) -> f64 = f64::NAN, crate::page::style::coordinate(value,length);
    fn loom_style_drop_kinds(input:*const u8,len:usize) -> u8 = 7, lend(input,len,|b| b.map_or(7,crate::page::style::drop_kinds));
    fn loom_style_node(name:*const u8,len:usize) -> u8 = u8::MAX, code_text(name,len,u8::MAX,crate::page::style::node);
    fn loom_style_property(name:*const u8,len:usize) -> u16 = u16::MAX, code_text(name,len,u16::MAX,crate::page::style::property);
    fn loom_style_kind_flags(id:u8) -> u16 = 0, crate::page::style::kind_flags(id);
    fn loom_style_property_flags(id:u16) -> u8 = 0, crate::page::style::property_flags(id);
    fn loom_style_anchor(name:*const u8,len:usize,rtl:bool) -> u8 = 5, code_text(name,len,5,|s|crate::page::style::anchor(s,rtl));
}

#[cfg(test)]
mod callers;
#[cfg(test)]
mod markdown;
#[cfg(test)]
mod portable_png;
#[cfg(test)]
mod text_selection;
mod frame_clock;
mod inline_media;
mod image_cache;
mod ink;
mod inspection;
mod matrix;
mod prelude;
#[cfg(test)]
mod sections;
use crate::clock::ParsedCurve;

control_calls! {
    fn loom_overlay_path(flight:crate::overlay::LoomOverlayFlight) -> crate::overlay::LoomOverlayPath = Default::default(), crate::overlay::path(flight);
    fn loom_mask_strips(band:loom_runtime::display::MaskBand,bounds:crate::dust::Strip,scale:f64,by:f64,from:f64,out:*mut crate::dust::Strip,capacity:usize) -> usize = 0, {
        lend_mut(out, capacity, |out| out.map_or(0, |out| crate::dust::strips(band, bounds, scale, by, from, out)))
    };
    fn loom_mask_sample(name:*const u8,count:usize,width:f64,time:f64,band:f64,alpha:f64,period:f64) -> loom_runtime::display::MaskBand = Default::default(), {
        code_text(name, count, Default::default(), |name| {
            loom_runtime::display::MaskOperand::moving(name, Some(band), Some(alpha), Some(period))
                .and_then(|mask| mask.at(width, time)).unwrap_or_default()
        })
    };
    fn loom_mask_alpha(band:loom_runtime::display::MaskBand,x:f64) -> f64 = 0., band.alpha(x);
    fn loom_dust_clock(state:dust_native::Clock,now:f64,frozen:bool) -> dust_native::Clock = state, state.sample(now,frozen);
    fn loom_dust_emitter(width:f64,height:f64) -> crate::dust::Emitter = Default::default(), crate::dust::emitter(width,height);
    fn loom_dust_births(width:f64,height:f64,density:f64,cap:f64,lifetime:f64) -> f64 = 0., dust_native::births(width,height,density,cap,lifetime);
    fn loom_dust_twinkle(age:f64) -> f64 = 0., loom_render::word_dust::twinkle(age);
    fn loom_dust_frozen(state:dust_native::Playback) -> bool = true, state.frozen();
    fn loom_dust_change(state:dust_native::Playback,action:u8,value:bool,animated:bool,generation:u64) -> crate::dust::Decision = Default::default(), {
        crate::dust::change(state,action,value,animated,generation)
    };
    fn loom_dust_words(state:dust_native::Update,words:*const DustWord,count:usize,rects:*const ControlRect,length:usize,rate:f64,clock:dust_native::Clock,out:*mut DustWord,capacity:usize) -> dust_native::Update = dust_native::Update { changed: false, ..state }, {
        lend(readable_empty(words,count),count,|prior| lend(readable_empty(rects,length),length,|rects| lend_mut(out,capacity,|out| {
            let (Some(prior),Some(rects),Some(out)) = (prior,rects,out) else {
                return dust_native::Update { changed: false, ..state };
            };
            state.replace(prior, rects.iter().map(|r| [r.x,r.y,r.width,r.height]), rate, clock, out)
        })))
    };
    fn loom_overlay_pose(flight:crate::overlay::LoomOverlayFlight,progress:f64,interpolated:bool) -> crate::overlay::LoomOverlayPose = Default::default(), {
        crate::overlay::pose(flight, progress, interpolated)
    };
    fn loom_overlay_plan(input:*const u8,count:usize,start:crate::scroll::ControlRect,target:crate::scroll::ControlRect,flies:bool,rtl:bool) -> crate::overlay::LoomOverlayPlan = Default::default(), {
        lend(input, count, |input| crate::overlay::prepare(input?, start, target, flies, rtl)).unwrap_or_default()
    };
    fn loom_overlay_frame(plan:crate::overlay::LoomOverlayPlan,time:f64) -> crate::scroll::ControlRect = Default::default(), {
        crate::overlay::frame(plan, time)
    };
    fn loom_overlay_limit(app:bool) -> usize = 0, {
        crate::overlay::limit(app)
    };
    fn loom_host_keyframes(input:*const u8,count:usize,out:*mut u8,capacity:usize) -> LoomBridgeAnswer = FAILED_ANSWER, {
        let Some(data) = lend(input, count, |input| crate::page::keyframes::frames(input?)) else { return REFUSED_ANSWER };
        let length = data.len();
        if length > capacity { return crate::bytes(|| Some(data)) }
        lend_mut(out, capacity, |out| {
            let Some(dest) = out.and_then(|v| v.get_mut(..length)) else { return FAILED_ANSWER };
            dest.copy_from_slice(&data);
            LoomBridgeAnswer { length, ..LoomBridgeAnswer::empty(DONE) }
        })
    };
    fn loom_match_timing(style:bool,seconds:f64,limit:f64,update:bool,duration:f64) -> loom_motion::layer_motion::MatchTiming = Default::default(),
        loom_motion::layer_motion::match_timing(style, seconds, limit, update, duration);
    fn loom_match_copy(id:u64) -> LoomBridgeAnswer = FAILED_ANSWER, clock::copy_matches(id);
    fn loom_match_begin(id:u64,leaving:bool) -> () = (), {
        clock::matches(id, |views| views.begin(leaving));
    };
    fn loom_match_add(id:u64,left:bool,key:*const u8,length:usize,link:u64,place:usize) -> bool = false,
        code_text(key, length, false, |name| clock::matches(id, |views| {
            if left { views.add_left(name,link,place); !name.is_empty() }
            else { views.note(name,link,place); true }
        }).unwrap_or(false));
    fn loom_match_take(id:u64,key:*const u8,length:usize,flags:*const u8,count:usize) -> clock::Selection = clock::Selection::default(),
        code_text(key, length, clock::Selection::default(), |name| lend(flags,count,|flags| {
            clock::matches(id, |views| views.take_with(name, |_, index| {
                flags.and_then(|items| items.get(index)).is_some_and(|&flag| flag != 0)
            })).flatten().map(|(index, retain)| clock::Selection { index: index + 1, retain }).unwrap_or_default()
        }));
    fn loom_match_taken(id:u64,link:u64) -> bool = false, clock::matches(id, |views| views.is_taken(link)).unwrap_or(false);
    fn loom_host_timing(name:*const u8,count:usize) -> clock::HostTiming = clock::HostTiming::default(),
        code_text(name, count, clock::HostTiming::default(), |text| clock::HostTiming {
            points: loom_motion::Timing::named(text).control_points(),
        });
    fn loom_timing_value(a:f64,b:f64,c:f64,d:f64,progress:f64) -> f64 = 0.,
        loom_motion::TimingCurve::new([a,b,c,d]).value(progress);
    fn loom_host_spring(omega:f64,damping:f64) -> loom_motion::SpringCurve = loom_motion::SpringCurve::new(0.,1.), loom_motion::SpringCurve::new(omega,damping);
    fn loom_host_settling_spring(mass:f64,stiffness:f64,damping:f64,duration:f64) -> loom_motion::SpringCurve = loom_motion::SpringCurve::new(0.,1.),
        loom_motion::SpringCurve::settling_in(mass,stiffness,damping,duration);
    fn loom_host_spring_remaining(spring:loom_motion::SpringCurve,time:f64) -> f64 = 0., spring.remaining(time);
    fn loom_curve_name(text:*const u8,count:usize,timing:bool) -> ParsedCurve = ParsedCurve::default(),
        lend_optional(text, count, |bytes| ParsedCurve::name(bytes, timing));
    fn loom_curve_value(data:*const u8,count:usize) -> ParsedCurve = ParsedCurve::default(),
        lend_optional(data, count, ParsedCurve::value);
    fn loom_curve_bezier(a:f64,b:f64,c:f64,d:f64) -> ParsedCurve = ParsedCurve::default(),
        ParsedCurve::bezier([a, b, c, d]);
    fn loom_curve_continue(curve:ParsedCurve,distance:f64,remaining:f64,next:f64) -> ParsedCurve = ParsedCurve::default(),
        curve.continuing(distance, remaining, next);
}

control_calls! {
    fn loom_inline_band(left:f64,right:f64,ascent:f64,descent:f64,x:f64,y:f64,emoji:bool,height:f64,fixed:bool,font_height:f64)
        -> paint::Bounds = paint::Bounds::default(), {
            use loom_render::inline::Band;
            Band { origin: [x, y], ascent, descent }.placement(left, right, emoji, fixed.then_some(height), font_height)
        };
}

use loom_runtime::controls::{editing, input_keys};
use std::ffi::{CStr, c_char};

control_calls! {
    fn loom_editor_command(mac:bool, windows:bool, code:u16, letter:u8, flags:u32) -> *const c_char = std::ptr::null(), {
        let system = if mac { input_keys::System::Mac } else if windows { input_keys::System::Windows } else { input_keys::System::Linux };
        let byte = [letter];
        input_keys::editor_selector(system, code, std::str::from_utf8(&byte).ok(), flags)
            .map_or(std::ptr::null(), CStr::as_ptr)
    };
    fn loom_field_key_count() -> usize = 0, editing::FIELD_KEYS.len();
    fn loom_field_key_selector(index:usize) -> *const c_char = c"".as_ptr(),
        editing::FIELD_KEYS.get(index).map_or(c"", |entry| entry.0).as_ptr();
    fn loom_field_key_value(index:usize) -> *const c_char = c"".as_ptr(),
        editing::FIELD_KEYS.get(index).map_or(c"", |entry| entry.1).as_ptr();
}

mod field_edit {
    mod geometry { include!("field_probe.rs"); }
    use super::{code_text, find, guard, lend, LoomBridgeAnswer, FAILED_ANSWER};
    use crate::page::interaction::field_rules;
    use loom_runtime::controls::field::{EditKind, EditResult, FieldEditor, FieldInput};
    use std::sync::{Arc, Mutex};

    type Editor = Mutex<Arc<FieldEditor>>;

    fn saved(id: u64) -> Option<Arc<FieldEditor>> {
        Some(find::<Editor>(id)?.lock().ok()?.clone())
    }

    #[repr(C)]
    #[derive(Clone, Copy)]
    struct Input {
        action: u32,
        multiline: bool,
        checked: bool,
        session: u64,
        limit: usize,
        start: i64,
        end: i64,
        position: i64,
        count: i64,
    }

    #[repr(C)]
    #[derive(Clone, Copy)]
    struct Output {
        text: LoomBridgeAnswer,
        anchor: usize,
        caret: usize,
        start: usize,
        end: usize,
        undo: usize,
        commits: u64,
        batch: usize,
        session: u64,
        typing: bool,
        deleting: bool,
        redo: bool,
        revertible: bool,
        accepted: bool,
        changed: bool,
        selected: bool,
        marked: bool,
        committed: bool,
        rejected: bool,
    }

    const FAILED: Output = Output {
        text: FAILED_ANSWER, anchor: 0, caret: 0, start: 0, end: 0, undo: 0, commits: 0, batch: 0, session: 0,
        typing: false, deleting: false, redo: false, revertible: false, accepted: false,
        changed: false, selected: false, marked: false, committed: false, rejected: true,
    };

    fn open(id: u64, text: &str, session: u64, context: u64) -> LoomBridgeAnswer {
        crate::keep(|_| 0, || {
            let load = |key, value: &str| {
                if key == 0 { Some(Arc::new(FieldEditor::new(value, false, 0, session))) }
                else { saved(key) }
            };
            let mut editor = load(id, text)?;
            if context != u64::MAX {
                let mut base = load(context, "")?;
                Arc::make_mut(&mut base).edit = Arc::unwrap_or_clone(editor).edit;
                editor = base;
            }
            Some(Mutex::new(editor))
        })
    }

    fn command(id: u64, input: Input, text: &str, allowed: &str, pairs: &[usize]) -> Option<Output> {
        let object = find::<Editor>(id)?;
        let mut state = object.lock().ok()?;
        let editor = Arc::make_mut(&mut state);
        let rules = field_rules(None);
        editor.edit.limit = input.limit;
        editor.edit.multiline = input.multiline;
        if editor.edit.allow != allowed {
            allowed.clone_into(&mut editor.edit.allow);
        }
        let previous = editor.edit.shared_text();
        let Input { start, end, position, count, session, action, .. } = input;
        let index = |x: i64| x.max(0) as usize;
        let range = || index(start)..index(end);
        let target = || (end >= 0).then(range);
        let mut accepted = true;
        let mut result = EditResult::default();
        match action {
            1 => editor.edit.select(index(start), index(end)),
            2 => editor.edit.reset(text),
            3..=5 => {
                let kind = [EditKind::Typing, EditKind::Deleting, EditKind::Other][(action - 3) as usize];
                accepted = editor.edit.replace_range(&rules, target(), text, kind).ok()?;
            }
            6 => accepted = editor.edit.drop_text(&rules, text, index(position), target()).ok()?,
            7 => editor.edit.mark_range(target(), text, (count >= 0).then(|| index(position)..index(count))),
            8 => editor.edit.compose(&rules, range()).ok()?,
            9 => editor.edit.unmark(&rules).ok()?,
            10 => editor.edit.cancel(),
            11 => editor.edit.delete(&pairs.chunks_exact(2).map(|p| p[0]..p[1]).collect::<Vec<_>>()),
            12 => editor.edit.undo(),
            13 => editor.edit.redo(),
            14 => editor.begin_session(&rules, session).ok()?,
            _ => {
                let event = match action {
                    15 => FieldInput::BeginBatch,
                    16 => FieldInput::EndBatch,
                    17 => FieldInput::Reset(text),
                    18 => FieldInput::Select { start, end },
                    19 => FieldInput::Compose { text, cursor: position },
                    20 => FieldInput::Commit { text, cursor: position },
                    21 => FieldInput::ComposeRegion { start, end },
                    22 => FieldInput::Replace { start, end, text, cursor: position },
                    23 | 24 => FieldInput::DeleteSurrounding { before: start, after: end, keeping_composition: action == 23 },
                    25 => FieldInput::DeleteCodePoints { before: start, after: end },
                    26 => FieldInput::FinishComposition,
                    27 => FieldInput::EndSession,
                    28 => FieldInput::Undo,
                    29 => FieldInput::Redo,
                    _ => return None,
                };
                result = editor.event(&rules, input.checked.then_some(session), event).ok()?;
            }
        }
        let edit = &editor.edit;
        let text = if previous.as_ref() == edit.text() {
            LoomBridgeAnswer::empty(crate::DONE)
        } else {
            crate::bytes(|| Some(edit.text().as_bytes().to_vec()))
        };
        let mark = edit.marked().unwrap_or(usize::MAX..usize::MAX);
        Some(Output {
            text, anchor: edit.anchor(), caret: edit.caret(), start: mark.start, end: mark.end,
            undo: edit.undo_depth(), commits: editor.commit_count, batch: editor.batch_depth(), session: editor.session,
            typing: edit.is_typing(), deleting: edit.is_deleting(), redo: edit.can_redo(), revertible: edit.revertible(),
            accepted, changed: result.text_changed, selected: result.selection_changed, marked: result.marked_changed,
            committed: result.committed, rejected: result.rejected,
        })
    }

    fn equal(a: u64, b: u64, full: bool) -> Option<bool> {
        let (first, second) = (saved(a)?, saved(b)?);
        Some(if full { first == second } else { first.edit == second.edit })
    }

    control_calls! {
        fn loom_field_edit_open(id: u64, text: *const u8, len: usize, session: u64, context: u64) -> LoomBridgeAnswer = FAILED_ANSWER,
            code_text(text, len, FAILED_ANSWER, |s| open(id, s, session, context));
        fn loom_field_edit_equal(a: u64, b: u64, full: bool) -> bool = false, a == b || equal(a, b, full).unwrap_or(false);
        fn loom_field_edit_committed(id: u64) -> LoomBridgeAnswer = FAILED_ANSWER,
            crate::bytes(|| Some(saved(id)?.edit.committed_text().as_bytes().to_vec()));
        fn loom_field_edit(id: u64, request: Input, text: *const u8, len: usize, allow: *const u8, size: usize, pairs: *const usize, count: usize) -> Output = FAILED,
            code_text(text, len, FAILED, |s| code_text(allow, size, FAILED, |a| lend(pairs, count, |p|
                p.and_then(|p| command(id, request, s, a, p)).unwrap_or(FAILED))));
    }
}

mod token_renderer {
    use super::{ControlRect, Number, fill_from_two, guard, readable_empty};
    use loom_runtime::controls::token_input::{self, Label, PreviousPart};

    #[repr(C)]
    #[derive(Clone, Copy, Default)]
    struct Slot {
        part: u32,
        frame: ControlRect,
        title: ControlRect,
        clear: ControlRect,
    }

    numbers!(PreviousPart Label Slot);

    #[repr(C)]
    #[derive(Default)]
    struct Strip {
        input: ControlRect,
        height: f64,
        last: u32,
        added: bool,
    }

    #[repr(C)]
    #[derive(Default)]
    struct Scroll {
        overflow: f64,
        origin: f64,
        reveal: f64,
    }

    control_calls! {
        fn loom_chip_strip(previous: *const PreviousPart, before: usize, labels: *const Label, count: usize,
                           last: u32, width: f64, mirrored: bool, output: *mut Slot, capacity: usize)
            -> Strip = Strip::default(), {
                if capacity != count { return Strip::default(); }
                let mut strip = Strip::default();
                let out = if count == 0 { std::ptr::NonNull::dangling().as_ptr() } else { output };
                fill_from_two((readable_empty(previous, before), before), (readable_empty(labels, count), count),
                              (out, capacity), |previous, labels, output| {
                    let placed = token_input::render_strip(previous, labels, last, width, mirrored, |i, part, frame, title, clear| {
                        output[i] = Slot { part, frame: frame.into(), title: title.into(), clear: clear.into() };
                    });
                    strip = Strip { input: placed.input.into(), height: placed.height, last: placed.last, added: placed.added };
                    true
                });
                strip
            };
        fn loom_chip_scroll(height: f64, padding: f64, top: f64, visible: f64, offset: f64, y: f64)
            -> Scroll = Scroll::default(), {
                let (offset, overflow) = token_input::scroll(height, padding, visible, offset);
                Scroll { overflow, origin: top - offset, reveal: token_input::reveal(offset, overflow, top, y, visible) }
            };
    }
}

control_calls! {
    fn loom_text_commit_window(old: *const u16, old_count: usize, new: *const u16, new_count: usize, start: usize, length: usize)
        -> text_tools::LoomTextWindow = text_tools::LoomTextWindow::default(), {
            let mark = (start != isize::MAX as usize).then_some(start..start.saturating_add(length));
            compare_text(old, old_count, new, new_count, |a, b| loom_text_tools::unit_window(a, b, mark))
        };
    fn loom_text_mark_ranges(total: usize, start: isize, length: isize, fallback: usize, count: usize, inserted: usize, clause: isize, span: isize)
        -> text_tools::LoomTextWindow = text_tools::LoomTextWindow::default(),
        text_tools::mark_ranges(total, (start, length), (fallback, count), inserted, (clause, span));
}


control_calls! {
    fn loom_glass_group_update(existing:f64,present:bool,spacing:f64,factory:bool,host:bool) -> loom_glass::group::Update = Default::default(),
        loom_glass::group::update(present.then_some(existing), spacing, factory, host);
}

use loom_runtime::span_storage::{SpanFields, span_plan};

numbers!(SpanFields);

control_calls! {
    fn loom_span_clip(from:isize,count:isize,location:isize,length:isize) -> loom_runtime::span_storage::SpanPart = loom_runtime::span_storage::SpanPart::default(),
        loom_runtime::span_storage::SpanPart { start: from, length: count }.clipped(location, length);
    fn loom_span_region(start:isize,length:isize,end:isize,limit:isize) -> u8 = 0,
        loom_runtime::span_storage::SpanPart { start, length }.action(end, limit);
    fn loom_markdown_marker(byte:u8) -> bool = false, loom_runtime::span_storage::marker(byte);
    fn loom_markdown_needs(text:*const u8,length:usize,bold:bool) -> bool = false,
        code_text(text,length,false,|text| loom_text_tools::needs_parsing(text, bold));
    fn loom_markdown_may_hold(text:*const u8,length:usize,rich:bool,bold:bool) -> bool = false,
        lend(text,length,|bytes| bytes.is_some_and(|bytes| crate::markdown::may_hold(bytes,rich,bold)));
    fn loom_span_plan(length:isize, marks:*const SpanFields, count:usize, output:*mut SpanFields, capacity:usize) -> usize = 0, {
        let mut written = None;
        let status = fill(marks, count, output, capacity, |marks, output| {
            written = span_plan(length, marks, output);
            written.is_some()
        });
        if status == DONE { written.unwrap_or(0) } else { 0 }
    };
}

control_calls! {
    fn loom_trackpad_new(edges:ScrollEdges, origin:f64, scale:f64, event:WheelSample) -> LoomBridgeAnswer = FAILED_ANSWER, scroll::trackpad(edges,origin,scale,event);
    fn loom_trackpad_velocity(id:u64) -> f64 = 0., scroll::observe(id, |g| g.release_velocity());
    fn loom_trackpad_receive(id:u64, event:WheelSample, momentum:bool) -> () = (), scroll::receive(id,event,momentum);
    fn loom_trackpad_step(id:u64, edges:ScrollEdges, origin:f64, lift:bool) -> WheelStep = WheelStep::stationary(origin), scroll::step(id,edges,origin,lift).unwrap_or(WheelStep::stationary(origin));
    fn loom_trackpad_freezes(id:u64, shown:f64) -> bool = false, scroll::freezes(id,shown);
    fn loom_wheel_distance(x:f64,y:f64,precise:bool,strip:bool,offset:f64,limit:f64,horizontal_only:bool,passes:bool,rtl:bool,pager:bool) -> f64 = 0., scroll::distance(x,y,precise,strip,offset,limit,horizontal_only,passes,rtl,pager);
    fn loom_stretch_advance(id:u64,tick:scroll::StretchTick) -> scroll::StretchStep = scroll::StretchStep::EMPTY, scroll::advance(id,tick);
    fn loom_stretch_plan(id:u64) -> scroll::StretchPlan = scroll::StretchPlan::EMPTY, scroll::snapshot(id);
    fn loom_stretch_settling(id:u64) -> bool = false, scroll::settling(id);
    fn loom_stretch_reaches(track:scroll::ScrollEdges,y:f64) -> bool = false, loom_runtime::controls::stretch::reaches(track.into(),y);
    fn loom_stretch_held(track:scroll::ScrollEdges,y:f64) -> f64 = y, loom_runtime::controls::stretch::held(track.into(),y);
    fn loom_glide_frame(target:f64,now:f64,period:f64) -> f64 = now, scroll::frame(target,now,period);
    fn loom_glide_new(time:f64,anchor:f64,velocity:f64,edges:ScrollEdges,scale:f64,phase:f64,period:f64) -> GlideResult = GlideResult::MISSING, scroll::glide(time,anchor,velocity,edges,scale,phase,period);
    fn loom_glide_translate(id:u64,delta:f64,limit:f64) -> GlideResult = GlideResult::MISSING, scroll::translate(id,delta,limit);
    fn loom_glide_offset(id:u64,time:f64) -> f64 = 0., crate::with::<GlidePlan,_>(id,|p|p.offset(time)).unwrap_or_default();
    fn loom_glide_speed(id:u64,time:f64) -> f64 = 0., crate::with::<GlidePlan,_>(id,|p|p.speed(time)).unwrap_or_default();
    fn loom_glide_momentum_end(id:u64,time:f64) -> f64 = time, crate::with::<GlidePlan,_>(id,|p|p.momentum_end_sample_time(time)).unwrap_or(time);
    fn loom_bar_strength(age:f64,hold:f64,fade:f64) -> f64 = 0., Scroller::strength(age,hold,fade);
}

#[unsafe(no_mangle)]
extern "C" fn loom_glide_read(id: u64, times: *mut f64, offsets: *mut f64, count: usize) -> bool {
    guard(false, || {
        let Some(s) = find::<GlideSamples>(id) else {
            return false;
        };
        if count != s.times.len()
            || count != s.offsets.len()
            || overlaps(times, count, offsets, count)
        {
            return false;
        }
        lend_written(times, count, |t| {
            lend_written(offsets, count, |o| {
                let (Some(t), Some(o)) = (t, o) else {
                    return false;
                };
                t.copy_from_slice(&s.times);
                o.copy_from_slice(&s.offsets);
                true
            })
        })
    })
}

#[cfg(test)]
mod drop_rules;
#[cfg(test)]
mod glide;
#[cfg(test)]
mod press_rules;
#[cfg(test)]
mod scroller;

mod glass_touch {
    use super::guard;
    use loom_runtime::controls::{Point, tab_feedback::Stretch};

    #[repr(C)]
    struct Pull {
        scale_x: f64,
        scale_y: f64,
        tx: f64,
        ty: f64,
    }

    const REST: Pull = Pull { scale_x: 1., scale_y: 1., tx: 0., ty: 0. };

    fn pull(stretch: Stretch) -> Pull {
        Pull {
            scale_x: stretch.scale.x,
            scale_y: stretch.scale.y,
            tx: stretch.translation.x,
            ty: stretch.translation.y,
        }
    }

    control_calls! {
        fn loom_glass_touch_stretch(width:f64, height:f64, x:f64, y:f64, lift:f64) -> Pull = REST,
            pull(Stretch::tracking(Point { x: width, y: height }, Point { x, y }, lift));
    }

    #[cfg(test)]
    mod tests {
        use super::loom_glass_touch_stretch;

        #[test]
        fn a_still_touch_lifts_evenly_and_a_sideways_drag_widens() {
            let still = loom_glass_touch_stretch(200., 50., 0., 0., 4.);
            assert_eq!([still.scale_x, still.scale_y, still.tx, still.ty], [1.02, 1.02, 0., 0.]);
            let right = loom_glass_touch_stretch(200., 50., 40., 0., 4.);
            assert!(right.scale_x > 1.02 && right.scale_y < 1.02 && right.tx > 0. && right.ty == 0.);
            let down = loom_glass_touch_stretch(200., 50., 0., 40., 4.);
            assert!(down.scale_x < 1.02 && down.scale_y > 1.02 && down.tx == 0. && down.ty > 0.);
        }

        #[test]
        fn stretch_has_uniform_scale_at_zero_delta() {
            let still = loom_glass_touch_stretch(200., 40., 0., 0., 4.);
            assert!((still.scale_x - 1.02).abs() <= 0.0001);
            assert!((still.scale_y - 1.02).abs() <= 0.0001);
            assert!(still.tx.abs() <= 0.0001);
            assert!(still.ty.abs() <= 0.0001);
        }

        #[test]
        fn stretch_follows_horizontal_and_vertical_drags() {
            let right = loom_glass_touch_stretch(100., 50., 40., 0., 4.);
            assert!(right.scale_x > right.scale_y);
            assert!(right.tx > 0.);
            assert!(right.ty.abs() <= 0.0001);

            let down = loom_glass_touch_stretch(100., 50., 0., 40., 4.);
            assert!(down.scale_y > down.scale_x);
            assert!(down.tx.abs() <= 0.0001);
            assert!(down.ty > 0.);
        }

        #[test]
        fn stretch_clamps_zero_size() {
            let still = loom_glass_touch_stretch(0., 0., 0., 0., 4.);
            assert!((still.scale_x - 5.).abs() <= 0.0001);
            assert!((still.scale_y - 5.).abs() <= 0.0001);
        }
    }
}

use loom_glass::{
    Size as GlassSize,
    segments::{SegmentSize, SegmentedLayout},
};

fn segment_named(bytes: &[u8]) -> Option<SegmentSize> {
    std::str::from_utf8(bytes).ok().and_then(SegmentSize::from_name)
}

control_calls! {
    fn loom_glass_segment_control(name:*const u8, length:usize, advances:*const f64, count:usize) -> GlassSize = GlassSize::default(), lend(name, length, |name| lend_optional(advances, count, |advances| {
        match (name.and_then(segment_named), advances) {
            (Some(size), Some(advances)) => SegmentedLayout::new(advances, size).control_size,
            _ => GlassSize::default(),
        }
    }));
}

#[cfg(test)]
mod segment_size_tests {
    use super::loom_glass_segment_control;

    fn height(name: &str) -> f64 {
        loom_glass_segment_control(name.as_ptr(), name.len(), std::ptr::null(), 0).height
    }

    #[test]
    fn a_control_without_labels_has_a_height_only_for_a_known_size() {
        for name in ["xl", "extraLarge", "x-large", "unified", "l", "large", "expanded", "r", "Regular", "compact", "unifiedCompact"] {
            assert!(height(name) > 0.0, "{name}");
        }
        for name in ["", "small", "mini", "xxl"] {
            assert_eq!(height(name), 0.0, "{name}");
        }
    }
}

use crate::{page::navigation, scroll::ControlRect};

control_calls! {
    fn loom_scroll_clamped(offset:f64,limit:f64) -> f64 = 0., loom_motion::clamped(offset,limit);
}

use crate::menu;
mod text_checking {
    use super::{FAILED_ANSWER, LoomBridgeAnswer, guard, lend, lend_optional, lend_written, spelling};
    use loom_runtime::controls::text_checking::{self as checking, CORRECTION, DASH, DOT, QUOTE, REPLACEMENT, Span};

    #[repr(C)]
    #[derive(Default)]
    struct Flags { count: usize, skips: bool, skipped: Span }

    #[repr(C)]
    #[derive(Default)]
    struct Dots { y: f64, size: f64, count: usize }

    control_calls! {
        fn loom_checking_clamp(range:Span,length:isize) -> Span = Span::default(), range.clamp(length);
        fn loom_checking_record(waits:bool,pending:Span,edited:Span,delta:isize,length:isize) -> Span = Span::default(),
            checking::record_edit(waits.then_some(pending), edited, delta, length);
        fn loom_checking_rechecks(skipped:Span,selection:Span) -> bool = false, checking::rechecks(skipped, selection);
        fn loom_checking_classify(rows:*mut isize,count:usize,typing:bool,caret:isize,length:isize) -> Flags = Flags::default(),
            lend_written(rows, count.saturating_mul(4), |rows| {
                let (count, skipped) = checking::classify(rows.unwrap_or_default(), typing.then_some(caret), length);
                Flags { count, skips: skipped.is_some(), skipped: skipped.unwrap_or_default() }
            });
        fn loom_checking_mark(state:isize) -> isize = 0, checking::mark(state);
        fn loom_checking_next(locations:*const isize,count:usize,selection:Span) -> isize = -1,
            lend_optional(locations, count, |locations| checking::next(locations?, selection))
                .and_then(|found| isize::try_from(found).ok()).unwrap_or(-1);
        fn loom_checking_dots(line_min_y:f64,line_max_y:f64,baseline:f64,min_x:f64,max_x:f64,inset:f64,origin_y:f64,places:*mut f64,count:usize)
            -> Dots = Dots::default(), lend_written(places, count, |places| {
                let (y, count) = checking::dots([line_min_y, line_max_y], baseline, [min_x, max_x], inset, origin_y, places.unwrap_or_default());
                Dots { y, size: DOT, count }
            });
        fn loom_typing_kinds(quote:bool,separator:bool,quotes:bool,dashes:bool,corrections:bool,replacements:bool) -> u32 = 0, {
            let settings = [(quotes, QUOTE), (dashes, DASH), (corrections, CORRECTION), (replacements, REPLACEMENT)];
            checking::typing_kinds(quote, separator, settings.iter().filter(|kind| kind.0).fold(0, |all, kind| all | kind.1))
        };
        fn loom_typing_plan(rows:*const isize,count:usize,caret:isize,typed:isize,order:*mut usize) -> usize = 0,
            lend_optional(rows, count.saturating_mul(3), |rows| lend_written(order, count, |order| {
                Some(checking::plan(rows?, caret, typed, order?))
            })).unwrap_or(0);
        fn loom_typing_caret(caret:isize,rows:*const isize,count:usize,length:isize) -> isize = caret,
            lend_optional(rows, count.saturating_mul(3), |rows| rows.map(|rows| checking::adjusted_caret(caret, rows, length))).unwrap_or(caret);
        fn loom_typing_substitutions(letters:*const u16,count:usize,shift:usize,quotes:bool,dashes:bool,marks:*const u16,marks_count:usize)
            -> LoomBridgeAnswer = FAILED_ANSWER, lend(letters, count, |letters| lend_optional(marks, marks_count, |marks| {
                spelling::substitutions(letters, shift, quotes, dashes, marks)
            }));
    }

    #[test]
    fn rows_are_read_in_place_and_null_buffers_only_count() {
        let mut rows = [1, 0, 2, 3, 2, 10, 1, 2, 1, 0, 30, 4, 7, 7, 7, 7];
        let found = loom_checking_classify(rows.as_mut_ptr(), 3, true, 31, 20);
        assert_eq!((found.count, found.skips, found.skipped), (2, true, Span::new(30, 4)));
        assert_eq!(rows[..8], [1, 2, 3, 0, 2, 11, 2, 0]);
        assert_eq!(rows[12..], [7, 7, 7, 7]);
        assert_eq!(loom_checking_classify(std::ptr::null_mut(), 2, false, 0, 20).count, 0);
        let counted = loom_checking_dots(10., 30., 14., 0., 20., 0., 0., std::ptr::null_mut(), 0);
        let mut places = [0.; 6];
        let filled = loom_checking_dots(10., 30., 14., 0., 20., 0., 0., places.as_mut_ptr(), 6);
        assert_eq!((counted.count, counted.y, counted.size), (5, 26., 2.5));
        assert_eq!((filled.count, places), (5, [0., 4., 8., 12., 16., 0.]));
        assert_eq!(loom_checking_next(std::ptr::null(), 0, Span::default()), -1);
        assert_eq!(loom_checking_next([5, 15].as_ptr(), 2, Span::new(18, 2)), 0);
        let mut order = [9; 3];
        let plan = [2, 0, 4, 0, 4, 1, 1, 2, 2];
        assert_eq!(loom_typing_plan(plan.as_ptr(), 3, 5, 1, order.as_mut_ptr()), 2);
        assert_eq!(order, [1, 0, 9]);
        assert_eq!(loom_typing_plan(std::ptr::null(), 3, 5, 1, order.as_mut_ptr()), 0);
        assert_eq!(loom_typing_caret(10, [0, 3, 5, 10, 2, 9].as_ptr(), 2, 99), 19);
        assert_eq!(loom_typing_kinds(false, true, true, true, true, false), 6);
    }
}

mod search_field {
    use super::{ControlRect, guard, lend_optional};
    use loom_runtime::controls::{
        Point,
        search::{self, Binding, CaretMove, Layout, Replacement, Search},
    };

    #[repr(C)]
    #[derive(Default)]
    struct Visibility { empty: bool, text: bool, spinner: bool, clear: bool, clears: bool }

    #[repr(C)]
    #[derive(Default)]
    struct Validation { at_start: bool, blank: bool, newline: bool, accepted: bool }

    #[repr(C)]
    #[derive(Default)]
    struct Changes { replaces: bool, closes: bool }

    #[repr(C)]
    #[derive(Default)]
    struct Span { start: usize, length: usize }

    #[repr(C)]
    struct Movement { location: usize, length: usize, head: usize, anchor: isize, moving: isize }

    #[repr(C)]
    struct Metrics {
        width: f64, height: f64, prompt_width: f64, prompt_height: f64,
        icon_width: f64, icon_height: f64, clear_width: f64, clear_height: f64,
        tokens: f64, leading: f64, trailing: f64, left: bool, bare: bool,
    }

    impl Metrics {
        fn layout(self) -> Layout {
            Layout {
                size: Point { x: self.width, y: self.height },
                placeholder_size: Point { x: self.prompt_width, y: self.prompt_height },
                image_size: Point { x: self.icon_width, y: self.icon_height },
                clear_size: Point { x: self.clear_width, y: self.clear_height },
                tokens_width: self.tokens,
                left: self.left,
                bare_insets: self.bare.then_some((self.leading, self.trailing)),
            }
        }
    }

    #[repr(C)]
    #[derive(Default)]
    struct Frames {
        holder: ControlRect, icon: ControlRect, prompt: ControlRect,
        input: ControlRect, spinner: ControlRect, inset: f64,
    }

    fn string<T: Default>(text: *const u8, count: usize, work: impl FnOnce(&str) -> T) -> T {
        lend_optional(text, count, |bytes| {
            bytes.and_then(|b| std::str::from_utf8(b).ok()).map(work).unwrap_or_default()
        })
    }

    control_calls! {
        fn loom_search_trim(text:*const u8,count:usize,single:bool,focused:bool) -> Span = Span::default(), string(text, count, |s| {
            let query = if single {
                search::single_line(s)
            } else {
                Search { focused, ..Search::default() }.reported(s, false).query
            };
            let start = if query.is_empty() { 0 } else { query.as_ptr().addr() - s.as_ptr().addr() };
            Span { start, length: query.len() }
        });
        fn loom_search_replacement(text:*const u8,count:usize,present:bool,start:usize,length:usize,empty:bool) -> Validation = Validation::default(), string(text, count, |s| {
            let r = Replacement::new(present.then_some(s), start..start.saturating_add(length), empty);
            Validation { at_start: r.at_start, blank: r.blank, newline: r.newline, accepted: r.accepted() }
        });
        fn loom_search_changes(matches:bool,empty:bool,focused:bool,responder:bool) -> Changes = Changes::default(), {
            let (replaces, closes) = Binding::changes(matches, empty, focused, responder);
            Changes { replaces, closes }
        };
        fn loom_search_step(text:*const u8,count:usize) -> u8 = 0, string(text, count, |s| {
            CaretMove::step(s).map_or(0, |(right, extending)| 1 + u8::from(right) + 2 * u8::from(extending))
        });
        fn loom_search_move(start:usize,length:usize,anchor:isize,forward:bool,extending:bool,neighbor:isize) -> Movement = Movement { location: start, length, head: start, anchor, moving: -1 }, {
            let mut moving = -1;
            let step = CaretMove::new(start..start.saturating_add(length), anchor.try_into().ok(), forward, extending, |index| {
                moving = index as isize;
                neighbor.try_into().ok()
            });
            Movement {
                location: step.selection.start, length: step.selection.len(), head: step.head,
                anchor: step.anchor.map_or(-1, |a| a as isize), moving,
            }
        };
        fn loom_search_visibility(flags:Search) -> Visibility = Visibility::default(), Visibility {
            empty: flags.empty(), text: flags.shows_text(), spinner: flags.spinner(), clear: flags.clear(),
            clears: flags.cancellation() == search::Cancellation::Clear,
        };
        fn loom_search_action(flags:Search,event:*const u8,count:usize,responder:bool) -> u8 = 0, string(event, count, |s| flags.editor_action(s, responder) as u8);
        fn loom_search_release(flags:Search,x:f64,y:f64,pressed:bool,responder:bool,metrics:Metrics,scale:f64) -> u8 = 0, flags.release(Point { x, y }, pressed, responder, metrics.layout(), scale) as u8;
        fn loom_search_frames(metrics:Metrics) -> Frames = Frames::default(), {
            let layout = metrics.layout();
            Frames {
                holder: layout.holder().into(), icon: layout.icon().into(), prompt: layout.placeholder().into(),
                input: layout.input().into(), spinner: layout.spinner().into(), inset: layout.inset(),
            }
        };
        fn loom_search_clear(metrics:Metrics,scale:f64,zone:bool) -> ControlRect = ControlRect::default(), {
            let layout = metrics.layout();
            if zone { layout.clear_zone(scale).into() } else { layout.clear(scale).into() }
        };
    }
}

control_calls! {
    fn loom_menu_route(stack:u64,code:u32,context:menu::Context,interacted:bool) -> menu::Route = menu::Route::default(), crate::menu_stack::route(stack,code,context,interacted);
    fn loom_menu_monitor(same:bool,drag:bool,up:bool) -> u32 = 0, menu::monitor(same,drag,up);
    fn loom_menu_activate(flags:u8,mouse:bool) -> u32 = 0, menu::activate(flags,mouse);
}

fn menu_rows<T>(rows: *const u8, count: usize, missing: T, work: impl FnOnce(&[u8]) -> T) -> T {
    if count > 200_000 { return missing; }
    lend(rows, count, |data| data.map_or(missing, work))
}

#[unsafe(no_mangle)]
extern "C" fn loom_menu_press(key: menu::Key, text: *const u8, size: usize, lengths: *const u32, count: usize) -> menu::Action {
    guard(menu::Action::PASS, || {
        if count > 3 * 65536 + 3 { return menu::Action::PASS; }
        shown_string(text, size, |s| {
            lend(lengths, count, |lengths| menu::press(key, s, lengths?))
        }).unwrap_or(menu::Action::PASS)
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_menu_size(width: f64, height: f64, min: f64, max: f64, screen_width: f64, screen_height: f64, limits: *const f64, count: usize) -> menu::Dimensions {
    guard(menu::Dimensions::default(), || {
        if count > 200_000 { return menu::Dimensions::default(); }
        lend(limits, count, |data| menu::size(width, height, min, max, screen_width, screen_height, data.unwrap_or_default()))
    })
}

mod menu_exports {
    use super::{LoomBridgeAnswer, Number, guard, lend, shown_string};
    use crate::menu_stack::{self, Arrival, Opening, PointerEvent, PointerSpot, RowText, Step, Stroke};
    use loom_runtime::controls::Point;

    numbers!(RowText PointerSpot);

    control_calls! {
        fn loom_menu_stack_rows(stack: u64, level: usize, parent: isize, submenus: bool, from: bool, x: f64, y: f64, keyboard: bool, rows: *const RowText, count: usize, text: *const u8, size: usize) -> Step = Step::NONE, {
            if count > 65536 { return Step::NONE; }
            let opening = Opening { level, parent, submenus, from: from.then_some(Point { x, y }), keyboard };
            shown_string(text, size, |text| {
                lend(rows, count, |rows| Some(menu_stack::rows(stack, opening, rows?, text)))
            }).unwrap_or(Step::NONE)
        };
        fn loom_menu_stack_select(stack: u64, level: usize, row: isize, reveals: bool) -> Step = Step::NONE, menu_stack::select(stack, level, row, reveals);
        fn loom_menu_stack_pointer(stack: u64, level: usize, event: PointerEvent) -> Step = Step::NONE, menu_stack::pointer(stack, level, event);
        fn loom_menu_stack_exited(stack: u64, level: usize, handles: bool, leaves: bool, inside: bool) -> Step = Step::NONE, menu_stack::exited(stack, level, handles, leaves, inside);
        fn loom_menu_stack_due(stack: u64, spots: *const PointerSpot, count: usize) -> Step = Step::NONE, {
            if count > 65536 { return Step::NONE; }
            lend(spots, count, |spots| Some(menu_stack::due(stack, spots?))).unwrap_or(Step::NONE)
        };
        fn loom_menu_stack_shortcut(stack: u64, level: usize, row: usize) -> Step = Step::NONE, menu_stack::shortcut(stack, level, row);
        fn loom_menu_stack_key(stack: u64, stroke: Stroke, text: *const u8, size: usize) -> Step = Step::NONE, {
            shown_string(text, size, |text| Some(menu_stack::key(stack, stroke, text))).unwrap_or(Step::NONE)
        };
        fn loom_menu_stack_child(stack: u64, level: usize, row: isize, empty: bool, can_load: bool, keyboard: bool) -> Step = Step::NONE, menu_stack::child(stack, level, row, empty, can_load, keyboard);
        fn loom_menu_stack_loaded(stack: u64, level: usize, row: isize, arrival: Arrival) -> Step = Step::NONE, menu_stack::loaded(stack, level, row, arrival);
    }
}

mod token_input {
    use super::{ControlRect, guard};
    use loom_runtime::controls::{Point, tokens::{self, Caret}};

    #[repr(C)]
    #[derive(Default)]
    struct Position { x: f64, y: f64, height: f64 }

    #[repr(C)]
    #[derive(Default)]
    struct Character { location: usize, length: usize }

    control_calls! {
        fn loom_token_advance(x:f64,y:f64,item:f64,next:f64,more:bool,width:f64) -> Position = Position::default(), {
            let end = tokens::advance(Point { x, y }, item, more.then_some(next), width);
            Position { x: end.x, y: end.y, height: tokens::content_height(end) }
        };
        fn loom_token_forward(previous:isize,start:usize) -> bool = false, {
            let mut caret = Caret::default();
            caret.moved(usize::try_from(previous).ok().map(|p| p..p), start..start);
            caret.forward
        };
        fn loom_token_character(forward:bool,start:usize,length:usize,focused:bool,count:usize) -> Character = Character::default(), {
            let range = Caret { forward }.character(start..start.saturating_add(length), focused, count);
            Character { location: range.start, length: range.len() }
        };
        fn loom_token_line(text:f64,width:f64,padding:f64) -> f64 = width, Caret::line_width(text, width, padding);
        fn loom_token_offset(character:ControlRect,padding:f64,from:f64,width:f64,line:f64) -> f64 = from, Caret::offset(character.into(), padding, from, width, line);
    }
}

use loom_runtime::controls::shown_text;

#[repr(C)]
#[derive(Clone, Copy)]
struct ShownRange {
    start: isize,
    end: isize,
}

const NO_RANGE: ShownRange = ShownRange { start: -1, end: -1 };

fn shown_string<T>(text: *const u8, length: usize, work: impl FnOnce(&str) -> Option<T>) -> Option<T> {
    if length > 16 * 1024 * 1024 { return None; }
    lend(text, length, |data| work(std::str::from_utf8(data?).ok()?))
}

#[unsafe(no_mangle)]
extern "C" fn loom_shown_range(text: *const u8, count: usize, offset: isize, utf16: bool, paragraph: bool) -> ShownRange {
    guard(NO_RANGE, || code_text(text, count, None, |s| {
        let range = if paragraph {
            shown_text::paragraph(s, offset.max(0) as usize, utf16)
        } else {
            if utf16 && offset < 0 { return None; }
            shown_text::word(s, offset.max(0) as usize, utf16)?
        };
        Some(ShownRange { start: range.start as isize, end: range.end as isize })
    }).unwrap_or(NO_RANGE))
}

#[unsafe(no_mangle)]
extern "C" fn loom_shown_copy(text: *const u8, count: usize, start: isize, end: isize, utf16: bool) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || crate::bytes(|| shown_string(text, count, |s| {
        let range = usize::try_from(start).ok()?..usize::try_from(end).ok()?;
        Some(shown_text::copy(s, range, utf16)?.as_bytes().to_vec())
    })))
}

use loom_render::text::{block_layout, stack as label_stack};

numbers!(block_layout::Block block_layout::Flow);

control_calls! {
    fn loom_block_begin(options:block_layout::Options, blocks:*const block_layout::Block, count:usize)
        -> block_layout::Flow = block_layout::Flow { done: true, ..Default::default() },
        lend(blocks, count, |items| block_layout::Flow::new(&options, items.unwrap_or_default()));
    fn loom_block_advance(flow:*mut block_layout::Flow, options:block_layout::Options,
                          blocks:*const block_layout::Block, count:usize, length:isize, width:f64, rtl:bool) -> bool = false,
        edit(blocks, count, flow, 1, |items, output| {
            output[0].advance(&options, items, length, width, rtl);
            true
        }) == DONE;
}

control_calls! {
    fn loom_label_line(clusters:*const line_fit::Shaped, count:usize, shaped:*const line_fit::Shaped, shapes:usize,
                       shaped_length:isize, parts:*const line_fit::Reading, readings:usize, length:isize, start:isize,
                       width:f64, wrap:bool, taken:isize, limit:usize, levels:*mut isize, directions:usize,
                       moved:*mut line_fit::Shaped, copies:usize, placed:*mut Placed, places:usize)
        -> Found = Found { line: Laid { kept: -1, ..Default::default() }, ..Default::default() }, {
        let apart = apart(&[span(clusters, count), span(shaped, shapes), span(parts, readings)],
                          &[span(levels, directions), span(moved, copies), span(placed, places)]);
        lend(parts, readings, |ps| {
            let ps = ps.unwrap_or_default();
            let reads_rtl = line_fit::Reading::right_to_left(ps, start);
            let refused = Found { line: Laid { kept: -1, reads_rtl, ..Default::default() }, ..Default::default() };
            if !apart { return refused; }
            lend(clusters, count, |cs| lend(shaped, shapes, |fresh| lend_written(levels, directions, |levels| {
                lend_written(moved, copies, |moved| lend_written(placed, places, |placed| {
                    let levels = levels.or_else(|| (directions == 0).then(Default::default))?;
                    let moved = moved.or_else(|| (copies == 0).then(Default::default))?;
                    let placed = placed.or_else(|| (places == 0).then(Default::default))?;
                    let text = line_geometry::Paragraph { clusters: cs?, parts: ps, length, shaped: fresh.unwrap_or_default(), shaped_length };
                    let asked = line_geometry::Asked { start, width, wrap, taken, limit };
                    Some(line_geometry::found(text, asked, levels, moved, placed))
                }))
            }))).unwrap_or(refused)
        })
    };
    fn loom_label_stack(stack:label_stack::Stack, alignment:u8, height:f64, spacing:f64, lift:f64)
        -> label_stack::Stacking = Default::default(),
        stack.stacking(alignment, height, spacing, lift);
    fn loom_label_lift(height:f64, spacing:f64, cap:f64, reference_height:f64, reference_cap:f64) -> f64 = 0.,
        label_stack::lift(height, spacing, cap, reference_height, reference_cap);
    fn loom_label_cut_width(width:f64, limit:f64, measured:f64, attempt:usize) -> f64 = 0.,
        label_stack::cut_width(width, limit, measured, attempt);
    fn loom_label_last(ink:f64, width:f64, room:f64, mark:f64) -> u32 = label_stack::FITS,
        label_stack::last_line(ink, width, room, mark);
    fn loom_label_clip(clusters:*const line_fit::Shaped, count:usize, levels:*const isize, directions:usize,
                       mark:*const line_fit::Shaped, marks:usize, styles:isize, room:f64, truncation:u8, rtl:bool,
                       location:isize, length:isize, kept:*mut line_fit::Shaped, order:*mut isize, capacity:usize,
                       placed:*mut Placed, places:usize)
        -> Clipped = Clipped { line: Laid { kept: -1, ..Default::default() }, ..Default::default() }, {
        let ordered = if directions == 0 { 0 } else { capacity };
        let apart = apart(&[span(clusters, count), span(levels, directions), span(mark, marks)],
                          &[span(kept, capacity), span(order, ordered), span(placed, places)]);
        let refused = Clipped { line: Laid { kept: -1, ..Default::default() }, ..Default::default() };
        if !apart { refused } else { lend(clusters, count, |cs| lend_optional(levels, directions, |levels| lend(mark, marks, |mark| {
            lend_written(kept, capacity, |kept| lend_written(order, ordered, |order| {
                lend_written(placed, places, |placed| {
                    line_geometry::cut(
                        line_geometry::Line { clusters: cs?, levels: levels?, rtl, location, length },
                        line_geometry::Mark { clusters: mark?, styles }, room, truncation,
                        line_geometry::Kept {
                            clusters: kept?,
                            levels: order.or_else(|| (ordered == 0).then(Default::default))?,
                            placed: placed.or_else(|| (places == 0).then(Default::default))?,
                        })
                })
            }))
        }))).unwrap_or(refused) }
    };
}

use loom_render::text::glyph_reuse;
use loom_render::text::line_geometry::{self, Caret, Clipped, Extent, Found, Hit, Laid, Placed, Run};
numbers!(Placed Run);

fn span<T>(data: *const T, count: usize) -> std::ops::Range<usize> {
    data.addr()..data.addr().saturating_add(count.saturating_mul(size_of::<T>()))
}

fn apart(inputs: &[std::ops::Range<usize>], outputs: &[std::ops::Range<usize>]) -> bool {
    outputs.iter().enumerate().all(|(i, output)| {
        inputs.iter().chain(&outputs[..i]).all(|other| other.start.max(output.start) >= other.end.min(output.end))
    })
}

control_calls! {
    fn loom_glyph_plain(unit:u16) -> bool = false, glyph_reuse::plain(unit);
    fn loom_glyph_reuse(text:*const u8, length:usize, borders:*const isize, count:usize) -> bool = false,
        lend(text, length, |bytes| lend(borders, count, |edges| {
            bytes.zip(edges).is_some_and(|(bytes, edges)| glyph_reuse::keeps_glyphs(bytes, edges))
        }));
    fn loom_label_caret(placed:*const Placed, count:usize, logical:usize, location:isize, length:isize, index:isize) -> Caret = Caret::default(),
        lend(placed, count, |gs| gs.map(|gs| line_geometry::caret(gs, logical, location, length, index)).unwrap_or_default());
    fn loom_label_character(placed:*const Placed, count:usize, x:f64, fallback:isize) -> Hit = Hit { character: fallback, ..Default::default() },
        lend(placed, count, |gs| line_geometry::hit(gs.unwrap_or_default(), x, fallback));
    fn loom_label_extent(placed:*const Placed, count:usize, location:isize, length:isize) -> Extent = Extent::default(),
        lend(placed, count, |gs| gs.map(|gs| line_geometry::extent(gs, location, length)).unwrap_or_default());
    fn loom_label_runs(placed:*const Placed, count:usize, runs:*mut Run) -> isize = -1, {
        let mut found = None;
        change((placed, count), (no_input(), 0), (no_input(), 0), (runs, count), |gs, _, _, runs| {
            found = line_geometry::runs(gs, runs);
            found.is_some()
        });
        found.map_or(-1, |found| found as isize)
    };
}

#[cfg(test)]
#[allow(clippy::too_many_arguments)]
fn exact_line(clusters: *const line_fit::Shaped, count: usize, location: isize, length: isize, parts: *const line_fit::Reading,
           readings: usize, levels: *mut isize, directions: usize, moved: *mut line_fit::Shaped, copies: usize,
           placed: *mut Placed, places: usize) -> Found {
    loom_label_line(clusters, count, std::ptr::null(), 0, -1, parts, readings, location.saturating_add(length), location, 0.,
                    false, length, 0, levels, directions, moved, copies, placed, places)
}

#[cfg(test)]
#[test]
fn loom_label_geometry_refuses_missing_and_short_buffers() {
    let cs = [(0, 4.), (1, 6.)].map(|(location, advance)| line_fit::Shaped { location, advance, length: 1, ..Default::default() });
    let mut placed = [Placed::default(); 2];
    let none = std::ptr::null();
    let place = |levels: &mut [isize], placed: *mut Placed| {
        exact_line(cs.as_ptr(), 2, 0, 2, [].as_ptr(), 0, levels.as_mut_ptr(), levels.len(), [].as_mut_ptr(), 0, placed, 2).line.kept
    };
    assert_eq!(place(&mut [], placed.as_mut_ptr()), 2);
    assert_eq!((placed[1].x, placed[1].logical), (4., 1));
    assert_eq!(place(&mut [], std::ptr::null_mut()), -1);
    assert_eq!(place(&mut [0], placed.as_mut_ptr()), -1);
    assert_eq!(loom_label_caret(placed.as_ptr(), 2, 2, 0, 2, 1), Caret { primary: 4., secondary: 4. });
    assert_eq!(loom_label_caret(placed.as_ptr(), 2, 9, 0, 2, 1), Caret::default());
    assert_eq!(loom_label_caret(none, 2, 2, 0, 2, 1), Caret::default());
    assert_eq!((loom_label_character(placed.as_ptr(), 2, 9., -1).character, loom_label_character(none, 2, 9., -7).character), (2, -7));
    assert_eq!((loom_label_character(placed.as_ptr(), 2, 3., -1), loom_label_character(none, 2, 3., -7)),
               (Hit { character: 1, location: 0, found: true }, Hit { character: -7, ..Default::default() }));
    assert_eq!(loom_label_extent(placed.as_ptr(), 2, 0, 2), Extent { min: 0., max: 10., found: true });
    assert_eq!(loom_label_extent(none, 2, 0, 2), Extent::default());
    let mut runs = [Run::default(); 2];
    assert_eq!((loom_label_runs(placed.as_ptr(), 2, runs.as_mut_ptr()), runs[0].max), (1, 10.));
    assert_eq!(loom_label_runs(placed.as_ptr(), 2, std::ptr::null_mut()), -1);
}

#[cfg(test)]
#[test]
fn loom_label_line_uses_only_the_requested_slice() {
    let cs = [(0, 5.), (1, 7.), (2, 8.), (3, 20.)]
        .map(|(location, advance)| line_fit::Shaped { location, advance, length: 1, ..Default::default() });
    let mut placed = [Placed::default(); 2];
    let measure = |location, placed: &mut [Placed]| {
        let mut levels = [0, 0];
        let parts = [line_fit::Reading { end: 4, level: 1, paragraph: 0 }];
        exact_line(cs.as_ptr(), cs.len(), location, 2, parts.as_ptr(), 1, levels.as_mut_ptr(), 2, [].as_mut_ptr(), 0,
                           placed.as_mut_ptr(), placed.len())
    };
    assert_eq!(measure(1, &mut placed).line.width, 15.);
    assert_eq!(placed.map(|g| g.advance), [8., 7.]);
    assert_eq!((measure(3, &mut placed).count, measure(3, &mut placed).line.width), (1, 20.));
    assert_eq!((measure(isize::MAX, &mut placed).count, measure(isize::MAX, &mut placed).line.width), (0, 0.));
    assert_eq!(measure(1, &mut placed[..1]).line, Laid { kept: -1, ..Default::default() });
    let plain = |directions, copies, places| {
        let none = std::ptr::null_mut();
        exact_line(cs.as_ptr(), cs.len(), 0, 2, [].as_ptr(), 0, none, directions, std::ptr::null_mut(), copies,
                           std::ptr::null_mut(), places).line
    };
    assert_eq!((plain(0, 0, 0).width, plain(0, 0, 0).kept), (12., 0));
    assert_eq!([plain(2, 0, 0).kept, plain(0, 2, 0).kept, plain(0, 0, 2).kept], [-1; 3]);
}

use loom_runtime::access::Role;

#[unsafe(no_mangle)]
extern "C" fn loom_access_named(name: *const u8, length: usize) -> u8 {
    guard(255, || {
        if length > 32 { return 255; }
        shown_string(name, length, Role::named).map_or(255, |r| r as u8)
    })
}

use crate::navigation::{self as nav, DragInput};
use loom_motion::pages::{PageMetrics, StageGeometry, SwipeTracker};

use loom_runtime::controls::text_drop::{self, Transfer};

control_calls! {
    fn loom_drop_local(flags:u32) -> text_drop::Offer = Default::default(), text_drop::Offer::local(flags);
    fn loom_drag_offer(within:bool,editable:bool) -> text_drop::DragOffer = Default::default(), text_drop::offer(within,editable);
    fn loom_drop_action(copy:bool,movable:bool,generic:bool,same:bool) -> u8 = 0, text_drop::Offer{copy,movable,generic}.action(same) as u8;
    fn loom_drop_inside(index:usize,start:isize,count:usize) -> bool = false, text_drop::inside(index,text_tools::dragged(start,count).as_ref());
    fn loom_drop_target(index:usize,start:isize,count:usize,same:bool) -> isize = -1,
        text_drop::target(index,text_tools::dragged(start,count).as_ref(),same).map_or(-1, |i| i as isize);
    fn loom_drop_removed(start:isize,count:usize,moved:bool,length:usize) -> bool = false,
        text_drop::removed(text_tools::dragged(start,count),moved,length).is_some();
    fn loom_drop_follow(start:usize,count:usize,location:usize,length:usize,delta:isize) -> isize = -1,
        text_tools::follow_drag(start,count,location,length,delta).unwrap_or(-1);
    fn loom_drop_begin(index:usize,start:isize,count:usize,moving:bool,length:usize) -> Transfer = Transfer{finished:true,..Default::default()},
        Transfer::new(index,text_drop::removed(text_tools::dragged(start,count),moving,length));
    fn loom_drop_reply(step:Transfer,accepted:bool) -> Transfer = Transfer{finished:true,..Default::default()}, step.reply(accepted);
    fn loom_text_service(sends:bool,send_ok:bool,returns:bool,return_ok:bool,selected:bool,editable:bool) -> bool = false,
        text_drop::service(sends.then_some(send_ok),returns.then_some(return_ok),selected,editable);
}

control_calls! {
    fn loom_route_width(stage:nav::Stage) -> f64 = 0., StageGeometry::from(stage).slot_width();
    fn loom_route_duration(stage:nav::Stage,base:f64) -> f64 = base, StageGeometry::from(stage).scaled(base);
    fn loom_route_x(x:f64,width:f64,container:f64,rtl:bool) -> f64 = x, StageGeometry::new(container).page_x(x,width,rtl);
    fn loom_swipe_begins(x:f64,y:f64) -> bool = false, SwipeTracker::begins(x,y);
    fn loom_swipe_delta(x:f64,inverted:bool,rtl:bool) -> f64 = 0., SwipeTracker::finger_delta(x,inverted,rtl);
    fn loom_swipe_track(state:nav::Sample,delta:f64,now:f64) -> nav::Sample = state, state.track(delta,now);
    fn loom_reveal_center(viewport:f64,top:f64,bottom:f64,content:f64,scale:f64,row:f64,height:f64) -> f64 = f64::NAN, nav::center(viewport,top,bottom,content,scale,row,height);
    fn loom_reorder_lift(drag:DragInput,x:f64,y:f64) -> bool = false, drag.lift(x,y);
    fn loom_reorder_hold(drag:DragInput,x:f64,y:f64) -> bool = false, drag.finish(x,y);
    fn loom_reorder_position(drag:DragInput,x:f64,y:f64,ox:f64,oy:f64,cx:f64,cy:f64,start:f64) -> ControlRect = ControlRect::default(), drag.position(x,y,ox,oy,cx,cy,start);
    fn loom_reorder_scroll(drag:DragInput,x:f64,y:f64,frame:ControlRect) -> f64 = 0., drag.scroll(x,y,frame);
}

use loom_render::text::line_fit;

numbers!(isize line_fit::Shaped line_fit::Scalar line_fit::Reading);

control_calls! {
    fn loom_cluster_prepare(clusters:*mut line_fit::Shaped, count:usize, kept_earlier:usize,
                            units:*const u16, length:usize, offset:isize, breaks:*const isize,
                            total:usize, fallback:*const line_fit::Scalar, scalars:usize,
                            parts:*const line_fit::Reading, readings:usize,
                            earlier:*const line_fit::Reading, earlier_readings:usize) -> line_fit::Prepared = Default::default(), {
        let mut prepared = None;
        let mut joined = count;
        lend(parts, readings, |now| lend(earlier, earlier_readings, |before| {
            let (Some(now), Some(before)) = (now, before) else { return };
            change((units, length), (breaks, total), (fallback, scalars), (clusters, count), |units, breaks, fallback, cs| {
                let Some((kept, held)) = line_fit::join(cs, kept_earlier, offset) else { return false };
                joined = held;
                let cs = &mut cs[..held];
                prepared = line_fit::prepare(cs, kept, units, offset, breaks, fallback).map(|plan| plan.prepared(cs, now, before));
                prepared.is_some()
            });
        }));
        prepared.unwrap_or(line_fit::Prepared { count: joined, ..Default::default() })
    };
    fn loom_text_span_font(data:*const u8,count:usize,scalar:bool,out:*mut u32,length:usize) -> usize = 0,
        if overlaps(data,count,out,length) { 0 } else {
            lend(data,count,|data|lend_mut(out,length,|out|data.zip(out).and_then(|(data,out)|crate::page::fonts::merge(data,scalar,out)).unwrap_or(0)))
        };
    fn loom_text_limits() -> loom_runtime::environment::TextLimits = Default::default(), loom_runtime::environment::LIMITS;
    fn loom_text_ink_scale(scale:f64) -> f64 = 0., loom_runtime::environment::ink_scale(scale).unwrap_or(0.);
    fn loom_text_width(width:f64) -> f64 = f64::MAX, loom_runtime::environment::positive_width(width).unwrap_or(f64::MAX);
    fn loom_text_limit(count:i64) -> i64 = 0, loom_runtime::environment::line_limit(count);
    fn loom_text_outline(x:f64,y:f64,width:f64,height:f64,scale:f64) -> loom_runtime::environment::InkBounds = Default::default(),
        loom_runtime::environment::outline(x, y, width, height, scale);
    fn loom_text_measurement(key:*const u8,length:usize,spans:bool,rendered:bool) -> loom_runtime::environment::TextMeasurement = Default::default(),
        code_text(key, length, Default::default(), |name| loom_runtime::environment::TextMeasurement::new(name, spans, rendered).unwrap_or_default());
    fn loom_text_answer_width(plan:loom_runtime::environment::TextMeasurement,width:f64,height:f64,lines:i64) -> f64 = -1.,
        plan.width(width, height, lines).unwrap_or(-1.);
    fn loom_text_font_size(n:f64) -> f64 = 13., crate::page::fonts::size(n);
    fn loom_text_font(n:f64,kern:f64,name:usize,style:usize,markdown:usize,design:*const u8,d:usize,truncation:*const u8,t:usize)
        -> crate::page::fonts::Font = Default::default(),
        lend(design,d,|a|lend(truncation,t,|b|crate::page::fonts::font(n,kern,name,style,markdown,a.unwrap_or_default(),b.unwrap_or_default())));
    fn loom_cluster_widths(clusters:*const line_fit::Shaped, count:usize, location:isize,
                           ends:*const isize, lines:usize, width:f64) -> line_fit::Widths = Default::default(),
        lend(clusters, count, |cs| lend(ends, lines, |ends| {
            cs.zip(ends).and_then(|(cs, ends)| line_fit::widths(cs, line_fit::index_at(cs, location), ends, width)).unwrap_or_default()
        }));
}

#[cfg(test)]
mod cluster_tests {
    use super::*;
    use std::ptr::null;

    #[test]
    fn loom_cluster_prepare_rejects_missing_or_overlapping_storage() {
        let mut cs = [line_fit::Shaped { length: 1, tab: 1, ..Default::default() }];
        let ptr = cs.as_mut_ptr();
        let fallback = [line_fit::Scalar::default()];
        let prepare = |input| loom_cluster_prepare(ptr, 1, 0, input, 1, 0, [1].as_ptr(), 1, fallback.as_ptr(), 0, [].as_ptr(), 0, [].as_ptr(), 0);
        assert!(!prepare(null()).tabs);
        assert!(!prepare(ptr.cast()).tabs);
        assert_eq!(cs[0].allowed, 0);
        assert!(prepare([9].as_ptr()).tabs);
        assert_eq!(cs[0].allowed, 1);
    }

    fn read(clusters: *const line_fit::Shaped, total: usize, location: isize, length: isize, parts: &[line_fit::Reading],
            levels: *mut isize, directions: usize) -> Laid {
        loom_label_line(clusters, total, std::ptr::null(), 0, -1, parts.as_ptr(), parts.len(), location + length, location, 0., false,
                        length, 0, levels, directions, std::ptr::null_mut(), 0, std::ptr::null_mut(), 0).line
    }

    #[test]
    fn loom_label_line_reads_the_direction_of_the_line_with_its_levels() {
        let cs = [0, 1, 2].map(|location| line_fit::Shaped { location, length: 1, ..Default::default() });
        let parts = [line_fit::Reading { end: 1, level: 0, paragraph: 0 }, line_fit::Reading { end: 3, level: 1, paragraph: 1 }];
        let mut levels = [9; 2];
        let found = read(cs.as_ptr(), 3, 0, 2, &parts, levels.as_mut_ptr(), 2);
        assert_eq!((found.reads_rtl, found.ordered, levels), (false, true, [0, 1]));
        assert!(read(cs.as_ptr(), 3, 1, 2, &parts, levels.as_mut_ptr(), 2).reads_rtl);
        let short = read(cs.as_ptr(), 3, 0, 2, &parts[..1], levels.as_mut_ptr(), 2);
        assert_eq!((short.reads_rtl, short.ordered, short.kept), (false, false, 0));
    }

    #[test]
    fn an_empty_line_of_a_right_to_left_paragraph_still_reads_right_to_left() {
        let cs = [0, 1, 2].map(|location| line_fit::Shaped { location, length: 1, ..Default::default() });
        let parts = [line_fit::Reading { end: 1, level: 0, paragraph: 0 }, line_fit::Reading { end: 3, level: 1, paragraph: 1 }];
        let mut levels = [9; 0];
        let empty = |clusters, total, location, levels| read(clusters, total, location, 0, &parts, levels, 0);
        assert!(empty(cs.as_ptr(), 3, 1, levels.as_mut_ptr()).reads_rtl);
        assert!(empty(cs.as_ptr(), 3, 2, levels.as_mut_ptr()).reads_rtl);
        assert!(empty(NonNull::dangling().as_ptr(), 0, 1, levels.as_mut_ptr()).reads_rtl);
        assert!(empty(std::ptr::null(), 3, 1, levels.as_mut_ptr()).reads_rtl);
        assert!(empty(std::ptr::null(), 0, 1, std::ptr::null_mut()).reads_rtl);
    }

    #[test]
    fn loom_label_clip_refuses_missing_short_and_overlapping_storage() {
        let mut cs = [0, 1].map(|location| line_fit::Shaped { location, length: 1, advance: 6., ..Default::default() });
        let mark = [line_fit::Shaped { length: 1, advance: 2., ..Default::default() }];
        let (mut kept, mut placed) = ([line_fit::Shaped::default(); 3], [Placed::default(); 3]);
        let (source, spots) = (cs.as_mut_ptr(), placed.as_mut_ptr());
        let mut none = [0; 0];
        let order = none.as_mut_ptr();
        let clip = |kept: *mut line_fit::Shaped, capacity| {
            loom_label_clip(source, 2, [].as_ptr(), 0, mark.as_ptr(), 1, 4, 6., 0, false, 0, 2, kept, order, capacity, spots, 3)
        };
        let cut = clip(kept.as_mut_ptr(), 3);
        assert_eq!((cut.count, cut.start, cut.end, cut.line.width, cut.line.kept), (2, 1, 2, 8., 1));
        assert_eq!((kept[1].style, kept[1].token), (4, 1));
        for refused in [clip(std::ptr::null_mut(), 3), clip(kept.as_mut_ptr(), 1), clip(source, 2)] {
            assert_eq!((refused.count, refused.line.kept), (0, -1));
        }
    }

    #[test]
    fn loom_cluster_reuse_requires_readable_clusters() {
        let cs = [line_fit::Shaped { length: 1, advance: 7., ..Default::default() }];
        let ends = [1];
        assert_eq!(loom_cluster_widths(cs.as_ptr(), 1, 0, null(), 1, 7.).upper, 0.);
        assert_eq!(loom_cluster_widths(cs.as_ptr(), 1, 0, ends.as_ptr(), 1, 7.).lower, 7.);
        let line = |limit| loom_label_line(cs.as_ptr(), 1, null(), 0, -1, NonNull::dangling().as_ptr(), 0, 1, 0, 100., true, -1, limit,
                                           std::ptr::null_mut(), 0, std::ptr::null_mut(), 0, std::ptr::null_mut(), 0).end;
        assert_eq!((line(usize::MAX), line(0)), (1, 0));
    }
}

use crate::find_text;

control_calls! {
    fn loom_shown_unit(clicks:isize,whole:bool) -> u8 = 0, find_text::unit(clicks,whole);
    fn loom_shown_extend(start:isize,end:isize,index:isize) -> ShownRange = NO_RANGE, if index < 0 {ShownRange{start,end}} else {ShownRange{start:start.min(index),end:end.max(index)}};
}

#[unsafe(no_mangle)]
extern "C" fn loom_access_flags(name:*const u8,length:usize) -> u8 {
    guard(1, || {
        if length>32 {return 0;}
        shown_string(name,length,|s|Some(match s {
            "none"=>1,
            "sensitive"=>2,
            _=>0,
        })).unwrap_or(1)
    })
}

use crate::flight;

use loom_render::word_dust::{HostedWord as DustWord, native as dust_native};
const _: () = assert!(size_of::<DustWord>() == 8 * size_of::<u64>());
numbers!(ControlRect DustWord crate::dust::Strip);

control_calls! {
    fn loom_reorder_offset(index:isize,delta:isize,low:isize,high:isize) -> isize = -1, nav::reorder_offset(index,delta,low,high);
    fn loom_reorder_spring(drag:DragInput,followed:bool) -> bool = false, drag.springs(followed);
}

control_calls! {
    fn loom_scroll_turn(view:scroll::Viewport,direction:u8) -> f64 = f64::NAN, view.turn(direction);
    fn loom_scroll_move(view:scroll::Viewport,delta:f64) -> scroll::ScrollPlacement = scroll::ScrollPlacement::UNCHANGED, view.motion(delta);
    fn loom_scroll_bottom(value:f64,limit:f64) -> bool = false, value>=limit-0.5;
    fn loom_glide_tick(id:u64,time:f64,current:f64,limit:f64,prepare:bool) -> scroll::GlideTick = scroll::GlideTick::new(current,true,current,limit,false), crate::with::<GlidePlan,_>(id,|p|scroll::GlideTick::at(p,time,current,limit,prepare)).unwrap_or_else(||scroll::GlideTick::new(current,true,current,limit,false));
}
control_calls! {
    fn loom_wheel_policy(phase:u64,momentum:u64,precise:bool,can_defer:bool,hold:bool) -> scroll::WheelPolicy = scroll::WheelPolicy::default(), scroll::WheelPolicy::event(phase,momentum,precise,can_defer,hold);
    fn loom_wheel_direct(period:f64,divisor:f64,elapsed:f64) -> bool = false, scroll::steps_directly(period,divisor,elapsed);
    fn loom_wheel_frame_end(active:bool,queued:bool,dirty:bool,tracking:bool,gliding:bool,rendered:bool,elapsed:f64,gesture:f64,idle:f64) -> u8 = 0, scroll::frame_end(active,queued,dirty,tracking,gliding,rendered,elapsed,gesture,idle);
    fn loom_wheel_autoscroll(rendered:bool,limit:f64,y:f64,top:f64,height:f64) -> f64 = 0., scroll::autoscroll(rendered,limit,y,top,height);
    fn loom_wheel_sync(dirty:bool,rendered:bool) -> u8 = 0, if dirty { 1 + u8::from(rendered) } else { 0 };
}

control_calls! {
    fn loom_scroll_spring(duration:f64,settle:f64) -> ControlRect = ControlRect::default(), scroll::spring_parameters(duration,settle);
    fn loom_scroll_leading(value:f64,limit:f64,horizontal:bool,rtl:bool,pager:bool) -> f64 = value, if horizontal && rtl && !pager {limit-value} else {value};
}

control_calls! {
    fn loom_indicator_width(style:scroll::IndicatorStyle,hover:bool) -> f64 = 3., style.width(hover);
    fn loom_indicator_radius(style:scroll::IndicatorStyle,width:f64,hover:bool) -> f64 = 0., style.radius(width,hover);
    fn loom_indicator_track(style:scroll::IndicatorStyle,height:f64,content:f64,top:f64,bottom:f64,chrome_top:f64,chrome_bottom:f64,margin:f64,minimum:f64) -> scroll::Track = scroll::Track::default(), scroll::indicator_track(style,height,content,top,bottom,chrome_top,chrome_bottom,margin,minimum);
    fn loom_indicator_frame(knob:scroll::Knob,expanded:bool,scale:f64) -> ControlRect = ControlRect::default(), knob.frame(expanded,scale);
    fn loom_indicator_contains(knob:scroll::Knob,x:f64,y:f64,top:f64,length:f64) -> bool = false, knob.contains(x,y,top,length);
    fn loom_indicator_drag(knob:scroll::Knob,y:f64,grab:f64,scale:f64) -> f64 = 0., knob.drag(y,grab,scale);
}

use loom_motion::menu as placement;

control_calls! {
    fn loom_menu_fit(at:f64,length:f64,limit:f64,margin:f64) -> f64 = at, placement::fit(at,length,limit,margin);
    fn loom_menu_place(place:placement::Place) -> placement::Placed = placement::Placed::default(), place.placed();
}

control_calls! {
    fn loom_menu_width(screen:f64,minimum:f64) -> f64 = f64::NAN, loom_runtime::controls::submenu::width_limit(screen,minimum).unwrap_or(f64::NAN);
}

#[unsafe(no_mangle)]
extern "C" fn loom_access_tree(id: u64, sensitive: bool, surface: crate::page::SpokenSurface, x: f64, y: f64, focus: u64, recited: *const u32, count: usize, shown: *const u8, length: usize) -> LoomBridgeAnswer {
    guard(FAILED_ANSWER, || lend(recited, count, |recited| lend(shown, length, |shown| crate::page::recited_tree(id, sensitive, surface, x, y, focus, recited.unwrap_or_default(), shown.unwrap_or_default()))))
}

control_calls! {
    fn loom_access_bounds(item:crate::page::SpokenPlace,surface:crate::page::SpokenSurface,clipped:bool,part:ControlRect) -> ControlRect = ControlRect::default(), crate::page::spoken_bounds(item,surface,clipped,part).unwrap_or_default();
}

#[unsafe(no_mangle)]
extern "C" fn loom_menu_match(rows:*const u8,count:usize,kind:u8,selected:isize,repeat:bool,plain:bool)->isize {
    guard(-1, || menu_rows(rows,count,-1,|bits| menu::match_index(bits,kind,selected,repeat,plain)))
}

control_calls! {
    fn loom_route_wheel(p:u64,m:u64,t:bool,r:bool,coasting:bool,c:bool,hit:i8) -> scroll::WheelRoute = scroll::WheelRoute::default(), scroll::route(p,m,t,r,coasting,c,hit);
    fn loom_wheel_delta_x(x:f64,rtl:bool) -> f64 = x, if rtl {-x} else {x};
    fn loom_scroll_decision(order:navigation::Order,key:*const u8,count:usize) -> navigation::Decision = navigation::Decision::default(), lend(key,count,|bytes| bytes.map(|key| navigation::decide(order,key)).unwrap_or_default());
    fn loom_scroll_install(ticket:navigation::Ticket,before:f64,placed:f64,limit:f64,scale:f64,now:f64) -> navigation::Frame = navigation::Frame::default(), navigation::install(ticket,before,placed,limit,scale,now);
    fn loom_scroll_rate(rate:isize,present:bool) -> isize = 60, if present {rate} else {60};
    fn loom_scroll_area(view:scroll::Viewport,scroll:bool,pager:bool) -> scroll::ScrollArea = scroll::ScrollArea::default(), view.area(scroll,pager);
    fn loom_scroll_elastic(value:f64,limit:f64) -> f64 = 0., value-loom_motion::clamped(value,limit);
    fn loom_scroll_settle(view:scroll::Viewport) -> i8 = -1, { let mut p=view.position(); if p.horizontal {-1} else { p.settle(p.value); i8::from(p.sticks_to_bottom) } };
}

control_calls! {
    fn loom_pin_steps(span:f64) -> usize = 1, loom_runtime::controls::track::pin_steps(span);
    fn loom_pin_time(begin:f64,span:f64,i:usize,count:usize) -> f64 = begin, begin+span*i as f64/count as f64;
    fn loom_pin_offset(from:f64,progress:f64) -> f64 = 0., -from*(1.-progress);
    fn loom_trail_match(t:f64,old:f64,y:f64,position:f64,base:f64) -> bool = false, !((t-old).abs()>0.000001 || (y+base-position).abs()>0.001);
    fn loom_trail_span(last:f64,first:f64) -> f64 = 0., (last-first).max(1./240.);
    fn loom_trail_step(base:f64,previous:f64) -> f64 = 0., previous-base;
}

control_calls! {
}

control_calls! {
}

control_calls! {
    fn loom_nav_change(attached:bool,motion:bool,push:bool,swiping:bool,remove:bool,inset:f64) -> nav::Stack = nav::Stack::default(), nav::change(attached,motion,push,swiping,remove,inset);
    fn loom_nav_target(close:bool,empty:bool,index:isize,specified:bool,depth:isize,locked:bool,at_root:bool) -> isize = -1, nav::target(close,empty,index,specified,depth,locked,at_root);
    fn loom_nav_key(locked:bool,covered:bool,depth:isize) -> nav::KeyRoute = nav::KeyRoute::default(), nav::key_route(locked,covered,depth);
    fn loom_nav_frame(input:nav::Layout) -> nav::PageFrame = nav::PageFrame::default(), input.frame();
    fn loom_nav_initial(frame:ControlRect,left:f64,top:f64) -> ControlRect = ControlRect::default(), nav::initial(frame,left,top);
    fn loom_nav_columns(w:f64,l:f64,t:f64,k:f64,rtl:bool,own:f64,host:f64,reserved:bool,hosted:bool) -> nav::Columns = nav::Columns::default(), nav::columns(w,l,t,k,rtl,own,host,reserved,hosted);
    fn loom_nav_advance(sample:nav::Sample,phase:u8,event:u64,x:f64,y:f64,time:f64,inverted:bool,rtl:bool,width:f64,flings:bool) -> nav::SwipeUpdate = nav::SwipeUpdate::default(), nav::advance(sample,phase,event,x,y,time,inverted,rtl,width,flings);
    fn loom_nav_swipe(back:bool,phase:u8,previous:u8,answer:bool) -> u8 = 0, nav::navigate(back,phase,previous,answer);
    fn loom_nav_backward(delta:f64,time:f64) -> bool = false, nav::backward(delta,time);
    fn loom_nav_moved(phase:u8) -> bool = false, nav::moved(phase);
    fn loom_nav_settle(sample:nav::Sample,phase:u8,distance:f64) -> f64 = 0., nav::settle(sample,phase,distance);
    fn loom_nav_end(sample:nav::Sample,phase:u8,width:f64,time:f64,cancelled:bool,flings:bool) -> u8 = 4, nav::end(sample,phase,width,time,cancelled,flings);
}

control_calls! {
    fn loom_nav_step(current:ControlRect,target:ControlRect,animated:bool,layer:bool) -> u8 = 0, nav::frame_step(current,target,animated,layer);
    fn loom_nav_resize(y:f64,shown:ControlRect,placed_y:f64,placed:ControlRect) -> u8 = 0, nav::frame_change(y,shown,placed_y,placed);
}

control_calls! {
    fn loom_nav_header(reserved:f64,bottom:f64,height:f64,real:f64) -> nav::Header = nav::Header::default(), nav::header(reserved,bottom,height,real);
    fn loom_nav_moves(w:f64,h:f64) -> bool = false, loom_motion::modal::ModalMorphRun::moves_content(loom_motion::Size{width:w,height:h});
}

#[unsafe(no_mangle)]
extern "C" fn loom_row_range(index:isize,count:isize,reach:isize,first:isize,rows:*const u8,n:usize,lazy:bool,headers:*const usize,h:usize)->nav::RowRange {
    guard(nav::NO_RANGE,||lend(rows,n,|rows|lend(headers,h,|headers|{
        let (Some(rows),Some(headers))=(rows,headers) else{return nav::NO_RANGE};
        nav::row_range(index,count,reach,first,rows,lazy.then_some(headers))
    })))
}

#[unsafe(no_mangle)]
extern "C" fn loom_row_target(x:f64,y:f64,mirror:f64,leading:f64,top:f64,horizontal:bool,grid:bool,lazy:bool,hole:isize,slots:*const ControlRect,n:usize)->nav::RowHit {
    guard(nav::NO_HIT,||lend(slots,n,|slots|slots.map_or(nav::NO_HIT,|slots|nav::row_target(x,y,mirror,leading,top,horizontal,grid,lazy,hole,slots))))
}

#[unsafe(no_mangle)]
extern "C" fn loom_lift_extent(slots:*const ControlRect,n:usize)->ControlRect {
    guard(ControlRect::default(),||lend(slots,n,|slots|slots.map_or_else(ControlRect::default,nav::lift_extent)))
}

control_calls! {
    fn loom_next_row(index:isize,hole:isize,low:isize,high:isize,lazy:bool) -> isize = hole, nav::next_row(index,hole,low,high,lazy);
    fn loom_row_fate(busy:bool,current:bool,phase:u8) -> u8 = 0, nav::row_fate(busy,current,phase);
    fn loom_row_emit(emit:bool,from:isize,to:isize,current:bool) -> bool = false, emit && from!=to && current;
    fn loom_lift_shift(x:f64,y:f64,dx:f64,dy:f64) -> ControlRect = ControlRect::default(), ControlRect{x:x-dx,y:y-dy,..ControlRect::default()};
}

control_calls! {
    fn loom_wheel_motion(policy:scroll::WheelPolicy,same:bool,ended:bool,direct:bool,can_defer:bool,holds:bool,tracking:bool,gliding:bool,primed:bool) -> scroll::WheelMotion = scroll::WheelMotion::default(), policy.motion(same,ended,direct,can_defer,holds,tracking,gliding,primed);
    fn loom_wheel_move(value:f64,limit:f64,delta:f64) -> scroll::WheelMove = scroll::WheelMove::default(), scroll::wheel_move(value,limit,delta);
    fn loom_wheel_place(value:f64,limit:f64,y:f64,force:bool) -> u8 = 0, if y==value && !force {0}else if y<0. || y>limit {2}else{1};
    fn loom_wheel_release(value:f64,limit:f64,v:f64) -> f64 = f64::NAN, scroll::release_bounce(value,limit,v);
    fn loom_scroll_placed(over:f64,old:f64,offset:f64,placed:f64) -> bool = false, (over-old).abs()<0.5 && (over!=0. || offset==placed);
    fn loom_scroll_bounce_speed(delta:f64,now:f64,last:f64) -> f64 = 0., scroll::bounce_speed(delta,now,last);
    fn loom_scroll_shown(value:f64,delta:f64,limit:f64) -> f64 = 0., loom_motion::clamped(value+delta,limit);
}

control_calls! {
}

control_calls! {
    fn loom_menu_pose(opened:f64,closed:f64,time:f64,still:bool,radius:f64,width:f64,height:f64) -> menu::Bubble = menu::Bubble::default(), menu::pose(opened,closed,time,still,radius,width,height);
}

numbers!(find_text::Mark);

#[unsafe(no_mangle)]
extern "C" fn loom_selection_marks(rects:*const ControlRect,count:usize,outer:f64,inner:f64,output:*mut find_text::Mark,capacity:usize)->usize{
    guard(0,||{
        if count>1_048_576 || capacity>4_194_304 || overlaps(rects,count,output,capacity) {return 0;}
        lend(rects,count,|input|lend_written(output,capacity,|out|{
            let (Some(input),Some(out))=(input,out) else{return 0;};
            let marks=find_text::block_corners(input,outer,inner);
            let Some(to)=out.get_mut(..marks.len()) else{return 0;};
            to.copy_from_slice(&marks);
            marks.len()
        }))
    })
}

control_calls! {
    fn loom_selection_radius(height:f64) -> f64 = 0., loom_render::selection_shape::radius(height);
    fn loom_selection_band(baseline:f64,height:f64,descent:f64,leading:f64) -> ControlRect = ControlRect::default(), find_text::selection_band(baseline,height,descent,leading);
}

#[unsafe(no_mangle)]
extern "C" fn loom_follow_samples(times:*const f64,offsets:*const f64,count:usize,origin:f64,kinks:*const f64,length:usize)->LoomBridgeAnswer{
    guard(FAILED_ANSWER,||{
        if count>1_048_576 || length>1_048_576 {return FAILED_ANSWER;}
        lend(times,count,|t|lend(offsets,count,|y|lend(kinks,length,|k|{
            let (Some(t),Some(y),Some(k))=(t,y,k) else{return FAILED_ANSWER;};
            scroll::follow(t,y,origin,k)
        })))
    })
}

control_calls! {
    fn loom_course_time(id:u64,from:f64,v:f64,top:f64,bottom:f64,height:f64,now:f64) -> f64 = f64::INFINITY, scroll::course(id,from,v,top,bottom,height,now);
    fn loom_follow_fraction(time:f64,start:f64,span:f64) -> f64 = 0., (time-start)/span;
}

#[unsafe(no_mangle)]
extern "C" fn loom_menu_purify(rows:*const u8,count:usize,kept:*mut u8)->bool {
    guard(false, || !overlaps(rows,count,kept,count) && menu_rows(rows,count,false,|bits| lend_mut(kept,count,|out|out.is_some_and(|out|menu::purify(bits,out)))))
}
control_calls! {
    fn loom_menu_title(length:usize,remove:bool) -> usize = 0, if remove && length>loom_runtime::controls::menu::TITLE_LIMIT {loom_runtime::controls::menu::TITLE_LIMIT} else {0};
    fn loom_menu_return(down:bool,key:u16) -> bool = false, down && matches!(key,36|76);
    fn loom_menu_command(first:u32,length:usize,key:u16,command:bool) -> u8 = 0, menu::command(first,length,key,command);
}

control_calls! {
    fn loom_slide_delta(current:f64,x:f64,y:f64,horizontal:bool,anchor:f64,top:f64,leading:f64) -> f64 = f64::NAN, scroll::slide_delta(current,x,y,horizontal,anchor,top,leading);
    fn loom_slide_request(distance:f64,bounce:f64) -> f64 = 0., scroll::slide_request(distance,bounce);
    fn loom_slide_wake(current:f64,limit:f64,distance:f64,shown:f64) -> f64 = f64::NAN, scroll::wake_offset(current,limit,distance,shown);
    fn loom_slide_adopt(offset:f64,overscroll:f64,vertical:bool) -> f64 = 0., scroll::slide_adopt(offset,overscroll,vertical);
    fn loom_glide_course(owned:bool,now:f64,finish:f64,tracking:bool,ended:bool,last:f64,delay:f64) -> u8 = 0, if owned {u8::from(now<finish)} else if tracking && !ended && now-last<delay {2} else {0};
    fn loom_glide_period(rate:f64) -> f64 = 1./60., 1./rate.max(1.);
    fn loom_glide_shift(current:f64,previous:f64) -> f64 = 0., current-previous;
}

use crate::editor_history::{self, State as HistoryState};

control_calls! {
    fn loom_history_new(limit:usize) -> u64 = 0, editor_history::new(limit);
    fn loom_history_continues(kind:u8,prior:u8,end:isize,start:usize,length:usize,empty:bool) -> bool = false,
        editor_history::continues(kind,prior,end,start,length,empty);
    fn loom_history_group(id:u64,begin:bool) -> HistoryState = HistoryState::default(), editor_history::update(id, |s| s.group(begin));
    fn loom_history_add(id:u64,owner:u64,action:u64) -> HistoryState = HistoryState::default(), editor_history::update(id, |s| s.add(owner,action));
    fn loom_history_remove(id:u64,owner:u64) -> HistoryState = HistoryState::default(), editor_history::update(id, |s| s.remove(owner));
    fn loom_history_start(id:u64,undo:bool) -> HistoryState = HistoryState::default(), editor_history::update(id, |s| s.start(undo));
    fn loom_history_next(id:u64) -> HistoryState = HistoryState::default(), editor_history::update(id, editor_history::Stack::next);
    fn loom_history_discarded(id:u64) -> u64 = 0, editor_history::update(id, |_| 0).discarded;
}

control_calls! {
    fn loom_text_menu_kind(text:bool,hidden:bool,local:bool,parent:bool,selectable:bool) -> u8 = 0, find_text::menu_kind(text,hidden,local,parent,selectable);
}

control_calls! {
    fn loom_flight_drop(scale:f64,duration:f64,fade:f64,spring:bool,elapsed:f64) -> flight::DropLook = flight::DropLook::default(), flight::drop_look(scale,duration,fade,spring,elapsed);
    fn loom_flight_visible(frame:ControlRect) -> bool = false, flight::visible(frame);
    fn loom_flight_wait(timeout:f64) -> f64 = 0.05, timeout.max(0.05);
    fn loom_flight_end(since:f64,hold:f64,timeout:f64) -> f64 = since, since+hold+timeout;
    fn loom_flight_poll(empty:bool,polling:bool) -> bool = false, !empty && !polling;
    fn loom_flight_due(now:f64,until:f64) -> bool = false, now>=until;
    fn loom_flight_snapshot(snapshot:bool,picture:bool) -> bool = false, snapshot || picture;
    fn loom_flight_same(id:bool,window:bool) -> bool = false, id && window;
    fn loom_flight_mask(radius:f64) -> bool = false, radius>0.;
    fn loom_flight_release(overlay:bool,animation:bool) -> bool = false, !overlay && !animation;
}

control_calls! {
    fn loom_row_group(row:u8,parent:u8,handler:bool) -> bool = false, handler && loom_runtime::controls::reorder::row_group(row,parent);
    fn loom_row_descend(kind:u8) -> bool = false, nav::descendant(kind);
    fn loom_row_horizontal(kind:u8) -> bool = false, nav::row_direction(kind);
    fn loom_row_slot(slot:ControlRect,frame:ControlRect,mirror:f64) -> ControlRect = slot, nav::row_slot(slot,frame,mirror);
    fn loom_row_empty(slot:ControlRect,end:f64,horizontal:bool) -> ControlRect = slot, nav::row_empty(slot,end,horizontal);
    fn loom_row_state(phase:u8,from:isize,hole:isize) -> nav::DragState = nav::DragState::default(), nav::drag_state(phase,from,hole);
    fn loom_row_grid(lazy:bool,grid:bool,count:usize) -> bool = false, lazy || grid && count==1;
    fn loom_row_current(parent:bool,index:isize,hole:isize,order:bool,root:bool) -> bool = false, parent && index==hole && order && root;
    fn loom_row_start(horizontal:bool,frame:ControlRect,x:f64,y:f64) -> f64 = 0., if horizontal {frame.x-x}else{frame.y-y};
    fn loom_row_corner(radius:f64,width:f64,height:f64) -> f64 = 0., radius.min(width/2.).min(height/2.);
}

control_calls! {
}

control_calls! {
    fn loom_wheel_batch(queued:f64,same:bool,dy:f64,deferred:bool,offset:f64,limit:f64) -> scroll::Batch = scroll::Batch::default(), scroll::batch(queued,same,dy,deferred,offset,limit);
    fn loom_wheel_activity(phase:u8,live:bool,handles:bool,same:bool,rest:f64) -> scroll::Activity = scroll::Activity::default(), scroll::activity(phase,live,handles,same,rest);
    fn loom_wheel_frame(queued:bool,dirty:bool,gliding:bool) -> bool = false, queued || dirty || gliding;
    fn loom_wheel_flush(rendered:bool,delta:f64) -> bool = false, rendered && delta!=0.;
    fn loom_wheel_track(horizontal:bool,shown:bool) -> bool = false, !horizontal && shown;
    fn loom_bar_down(knob:scroll::Knob,y:f64,top:f64,scale:f64,jumps:bool,page:f64) -> scroll::KnobPress = scroll::KnobPress::default(), knob.down(y,top,scale,jumps,page);
    fn loom_bar_drag(knob:scroll::Knob,y:f64,top:f64,scale:f64,grab:f64) -> f64 = 0., knob.drag(y-top,grab,scale.max(1.));
}

control_calls! {
    fn loom_glide_drift(owned:bool,same:bool,setting:bool,current:f64,previous:f64,delta:f64,explicit:bool,limit:f64,last_limit:f64) -> scroll::Drift = scroll::Drift::default(), scroll::drift(owned,same,setting,current,previous,delta,explicit,limit,last_limit);
    fn loom_glide_caught(current:f64,previous:f64,track:f64,tracked:bool,limit:f64) -> scroll::GlideTick = scroll::GlideTick::new(current,false,current,limit,false), scroll::sample_glide(current,previous,track,tracked,limit);
    fn loom_glide_recover(value:f64,limit:f64,touching:bool) -> f64 = f64::NAN, scroll::settle_after_stop(value,limit,touching);
    fn loom_glide_runs(finish:f64,now:f64) -> bool = false, finish>now;
}

control_calls! {
    fn loom_scroll_displayed(old:f64,residual:f64,start:f64,duration:f64,now:f64) -> scroll::LiveFlight = scroll::LiveFlight::default(), scroll::displayed(old,residual,start,duration,now);
    fn loom_scroll_jump_displacement(ticket:navigation::Ticket,current:f64,limit:f64) -> navigation::Frame = navigation::Frame::default(), navigation::displacement(ticket,current,limit);
}

#[unsafe(no_mangle)]
extern "C" fn loom_scroll_enqueue(page:u64, id:*const u8, count:usize, kind:u8, anchor:*const u8, length:usize, value:f64, animated:bool, queues:bool)->crate::page::ScrollJump{
    guard(crate::page::ScrollJump::default(), || shown_string(id,count,|name|shown_string(anchor,length,|a|{
        let (number, previous) = if matches!(kind, 5 | 6) {
            match crate::page::reveal_location(page, a, u32::MAX) {
                Some(row) => (row.frame.height, None),
                None => (0., (!a.is_empty()).then_some(a)),
            }
        } else { (value, None) };
        crate::page::request_scroll(page,scroll::request(name,kind,a,number,animated)?,previous,queues)
    })).unwrap_or_default())
}

control_calls! {
}

control_calls! {
}

#[unsafe(no_mangle)]
extern "C" fn loom_reveal_location(page:u64, id:*const u8, count:usize, scroll:u32)->crate::page::RevealLocation{
    guard(crate::page::RevealLocation::default(), || shown_string(id,count,|name|crate::page::reveal_location(page,name,scroll)).unwrap_or_default())
}

#[unsafe(no_mangle)]
extern "C" fn loom_reveal_ready(page:u64,id:*const u8,count:usize)->bool{
    guard(false, || shown_string(id,count,|name|crate::page::reveal_ready(page,name)).unwrap_or(false))
}

control_calls! {
    fn loom_reveal_pending(minimal:bool,same:bool,matching:bool,waiting:bool,answer:u8) -> u8 = 0, nav::pending(minimal,same,matching,waiting,answer);
    fn loom_reveal_due(minimal:bool,waiting:bool) -> bool = false, minimal && !waiting;
}

control_calls! {
    fn loom_row_content(page:u64,instance:u32,slide:crate::page::Slide) -> ControlRect = ControlRect::default(), nav::row_content(page,instance,slide).unwrap_or(ControlRect{x:f64::NAN,..Default::default()});
    fn loom_row_gap(animated:bool,old:ControlRect,new:ControlRect) -> bool = false, animated && old.width==new.width && old.height==new.height;
    fn loom_row_timer(current:bool,phase:u8) -> bool = false, current && phase==0;
}

numbers!(scroll::PathFrame);
#[unsafe(no_mangle)]
extern "C" fn loom_path_at(stops:*const f64,length:usize,at:f64)->scroll::PathFrame {
    guard(scroll::PathFrame::default(),||{
        if length>5_242_880 {return scroll::PathFrame::default();}
        lend(stops,length,|s|s.and_then(|s|scroll::path_at(s,at))).unwrap_or_default()
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_path_run(stops:*const f64,length:usize,base:f64,times:*const f64,offsets:*const f64,count:usize,out:*mut scroll::PathFrame)->scroll::PathRun {
    guard(scroll::PathRun::default(), || {
        let mut run=scroll::PathRun::default();
        if length>5_242_880 || count>1_048_576 {return run;}
        let status=change((stops,length),(times,count),(offsets,count),(out,count),|stops,times,offsets,output|{
            let Some(result)=scroll::path_run(stops,base,times,offsets,output) else{return false;};
            run=result;
            true
        });
        if status==DONE {run} else {scroll::PathRun::default()}
    })
}

control_calls! {
    fn loom_multiple_fields(id:u64) -> bool = false, crate::page::multiple_fields(id).unwrap_or(false);
    fn loom_wheel_blocked(page:u64,x:f64,y:f64,paging:bool,slide:crate::page::Slide) -> bool = false, crate::page::wheel_blocked(page,x,y,paging,slide).unwrap_or(false);
    fn loom_scroll_frame(page:u64,scroll:u32,slide:crate::page::Slide) -> ControlRect = ControlRect{x:f64::NAN,..Default::default()}, crate::page::scroll_frame(page,scroll,slide).unwrap_or(ControlRect{x:f64::NAN,..Default::default()});
    fn loom_wheel_hit(page:u64,x:f64,y:f64,horizontal:bool,bounce:bool,slide:crate::page::Slide) -> isize = -1, crate::page::wheel_hit(page,x,y,horizontal,bounce,slide).unwrap_or(-1);
    fn loom_wheel_defer(holds:bool,frames:bool) -> bool = false, holds && frames;
    fn loom_wheel_catch(gesture:bool,owned:bool) -> bool = false, !gesture && owned;
}

#[unsafe(no_mangle)]
extern "C" fn loom_scroll_instance(page:u64,id:*const u8,count:usize,named:bool)->isize{
    guard(-1, || shown_string(id,count,|name|crate::page::scroll_instance(page,named.then_some(name))).unwrap_or(-1))
}

#[unsafe(no_mangle)]
extern "C" fn loom_menu_rows(page:u64,rows:*const u8,count:usize,x:f64,y:f64,highlight:bool)->menu::HitRow {
    guard(menu::HitRow::EMPTY, || menu_rows(rows,count,menu::HitRow::EMPTY,|bits|menu::live_rows(page,bits,x,y,highlight)))
}

control_calls! {
    fn loom_scroll_event(phase:u8,vertical:bool,follows:bool,current:bool,offset:f64,previous:f64) -> u8 = 0, scroll::live_event(phase,vertical,follows,current,offset,previous);
}

control_calls! {
}

control_calls! {
    fn loom_horizontal_open() -> LoomBridgeAnswer = REFUSED_ANSWER, scroll::router();
    fn loom_horizontal_lookup(id:u64,phase:u64,momentum:u64) -> bool = false, scroll::lookup(id,phase,momentum).unwrap_or(false);
    fn loom_horizontal_turn(id:u64,event:scroll::TurnInput) -> scroll::TurnStep = scroll::TurnStep::default(), scroll::turn(id,event).unwrap_or_default();
}

control_calls! {
    fn loom_segment_turn(page:u64,x:f64,y:f64,slide:crate::page::Slide,phase:u64,momentum:u64,dx:f64,dy:f64,shift:bool,continuing:bool) -> crate::page::SegmentStep = Default::default(), crate::page::turn_segments(page,x,y,slide,phase,momentum,dx,dy,shift,continuing).unwrap_or_default();
}


control_calls! {
    fn loom_paging_open(id:u64) -> LoomBridgeAnswer = FAILED_ANSWER, scroll::paging_open(id);
    fn loom_paging_handle(id:u64,phase:u64,momentum:u64,dx:f64,dy:f64,time:f64,inverted:bool,answer:u8,frame:scroll::PagingFrame) -> scroll::PagingStep = Default::default(), scroll::paging_handle(id,phase,momentum,dx,dy,time,inverted,answer,frame);
    fn loom_paging_record(id:u64,now:f64,selected:i64,previous:f64,offset:f64) -> i64 = -1, scroll::paging_record(id,now,selected,previous,offset);
    fn loom_paging_release(id:u64,now:f64,frame:scroll::PagingFrame) -> i64 = frame.selected, scroll::paging_release(id,now,frame);
    fn loom_paging_offset(current:f64,delta:f64,selected:i64,count:i64,width:f64) -> scroll::PagingTravel = scroll::PagingTravel::rest(current), scroll::paging_offset(current,delta,selected,count,width);
    fn loom_paging_target(selected:i64,offset:f64,width:f64,speed:f64) -> i64 = selected, loom_runtime::controls::paging::target(selected,offset,width,speed);
    fn loom_swipe_open(id:u64) -> LoomBridgeAnswer = FAILED_ANSWER, scroll::swipe_open(id);
    fn loom_swipe_parameters(id:u64) -> scroll::SwipeConfig = Default::default(), scroll::swipe_parameters(id);
    fn loom_swipe_info(id:u64) -> scroll::SwipeInfo = Default::default(), scroll::swipe_info(id);
}

impl Number for scroll::SwipeLabel {}
#[unsafe(no_mangle)]
extern "C" fn loom_swipe_layout(p:scroll::SwipePlacement,labels:*const scroll::SwipeLabel,count:usize)->LoomBridgeAnswer{
    guard(FAILED_ANSWER, || {
        if count>16384{return REFUSED_ANSWER;}
        lend(labels,count,|rows|rows.map_or(REFUSED_ANSWER,|rows|scroll::swipe_layout(p,rows)))
    })
}

control_calls! {
    fn loom_swipe_header(layout:u64,motion:u64) -> scroll::SwipeHeader = Default::default(), scroll::swipe_header(layout,motion).unwrap_or_default();
    fn loom_swipe_button(layout:u64,motion:u64,index:usize,distance:f64) -> scroll::SwipeButtonFrame = Default::default(), scroll::swipe_button(layout,motion,index,distance).unwrap_or_default();
    fn loom_swipe_icon(layout:u64,motion:u64,index:usize,playing:bool) -> bool = false, scroll::swipe_icon(layout,motion,index,playing).unwrap_or(false);
}

control_calls! {
    fn loom_wheel_handler(page:u64,x:f64,y:f64,slide:crate::page::Slide) -> u64 = u64::MAX, crate::page::wheel_target(page,x,y,None,slide).unwrap_or(u64::MAX);
    fn loom_pinch_handler(page:u64,x:f64,y:f64,rotate:bool,slide:crate::page::Slide) -> u64 = u64::MAX, crate::page::pinch_handler(page,x,y,rotate,slide).unwrap_or(u64::MAX);
    fn loom_swipe_target(page:u64,x:f64,y:f64,row:bool,slide:crate::page::Slide) -> u64 = u64::MAX, crate::page::swipe_target(page,x,y,row,slide).unwrap_or(u64::MAX);
}

control_calls! {
    fn loom_view_swipe(phase:u64,dx:f64,dy:f64,distance:f64,active:bool,enabled:bool,rtl:bool) -> scroll::ViewSwipe = scroll::ViewSwipe::default(), scroll::view_swipe(phase,dx,dy,distance,active,enabled,rtl);
}

numbers!(find_text::Line);

#[unsafe(no_mangle)]
extern "C" fn loom_selection_lines(input:*const find_text::Line,count:usize,width:f64,join:f64,side:f64,top:f64,bottom:f64,output:*mut ControlRect) -> bool {
    guard(false, || {
        if count>1_048_576 || overlaps(input,count,output,count) {return false;}
        lend(input,count,|input|lend_written(output,count,|out|{
            let (Some(lines),Some(rects))=(input,out) else{return false;};
            find_text::line_rects(lines,rects,width,join,side,top,bottom);
            true
        }))
    })
}

control_calls! {
    fn loom_menu_slider(low:f64,high:f64,value:f64,has_mid:bool,mid:f64) -> menu::SliderBounds = menu::SliderBounds::default(), menu::slider(low,high,value,has_mid,mid);
    fn loom_menu_tile_size(size:f64) -> f64 = 26., if size.is_finite() && size > 0. { size } else { 26. };
    fn loom_menu_element_opens(has_menu:bool,disabled:bool) -> bool = false, has_menu && !disabled;
    fn loom_menu_point(frame:ControlRect,has_local:bool,lx:f64,ly:f64) -> ControlRect = ControlRect::default(), menu::menu_point(frame,has_local,lx,ly);
}

#[unsafe(no_mangle)]
extern "C" fn loom_menu_segment(x:f64,frames:*const ControlRect,count:usize)->isize {
    guard(-1, || if count > 65_536 { -1 } else { lend(frames, count, |f| f.map_or(-1, |f| menu::segment_slot(x, f))) })
}

#[unsafe(no_mangle)]
extern "C" fn loom_menu_typed(text:*const u8,count:usize)->menu::Span {
    guard(menu::Span::default(), || if count > 1_048_576 { menu::Span::default() } else { shown_string(text, count, |s| Some(menu::typed_span(s))).unwrap_or_default() })
}

numbers!(split::LoomSplitInsets split::LoomSplitAct);

control_calls! {
    fn loom_split_new() -> LoomBridgeAnswer = FAILED_ANSWER, split::new();
    fn loom_split_tokens(id:u64,names:*const u8,length:usize,sizes:*const usize,values:*const f64,count:usize) -> () = (),
        lend(names, length, |names| lend(sizes, count, |sizes| lend(values, count, |values| split::set_tokens(id, names, sizes, values))));
    fn loom_split_tell(id:u64,page:u64,host:split::LoomSplitHost,ask:split::LoomSplitAsk,panes:*const split::LoomSplitInsets,count:usize) -> split::LoomSplitPlan = Default::default(),
        lend(panes, count, |panes| split::tell(id, page, host, ask, panes));
    fn loom_split_acts(id:u64,acts:*mut split::LoomSplitAct,count:usize) -> bool = false, lend_written(acts, count, |acts| split::take_acts(id, acts));
    fn loom_split_can_show(id:u64,width:f64,minimum:f64) -> bool = false, split::with(id, |split| split.can_show_trailing(width,minimum));
}

use loom_runtime::controls::editor_menu;

#[repr(C)]
#[derive(Clone, Copy, Default)]
struct EditorSelection {
    start: usize,
    end: usize,
    update_typing: bool,
}

control_calls! {
    fn loom_editor_guess_count(count:usize) -> usize = 0, count.min(editor_menu::MAX_GUESSES);
    fn loom_editor_run_end(start:usize,prefix:usize) -> usize = start, editor_menu::mapped_run(start,prefix).end;
}

#[unsafe(no_mangle)]
extern "C" fn loom_editor_allows(name: *const u8, length: usize, editable: bool, text_length: usize, speaking: bool) -> i8 {
    guard(-1, || shown_string(name, length, |s| Some(editor_menu::allows(s, editable, text_length, speaking).map_or(-1, i8::from))).unwrap_or(-1))
}

#[unsafe(no_mangle)]
extern "C" fn loom_editor_valid_lookup(text: *const u8, length: usize) -> bool {
    guard(false, || shown_string(text, length, |s| Some(editor_menu::valid_lookup(s))).unwrap_or(false))
}

#[unsafe(no_mangle)]
extern "C" fn loom_editor_replacement_order(pairs: *const usize, count: usize, scope_start: usize, scope_length: usize, out: *mut u32) -> usize {
    guard(0, || {
        if count > 1 << 24 || overlaps(pairs, count.saturating_mul(2), out, count) { return 0; }
        lend_optional(pairs, count * 2, |pairs| {
            lend_mut(out, count, |out| {
                let (Some(pairs), Some(out)) = (pairs, out) else { return 0 };
                let ranges: Vec<_> = pairs.chunks_exact(2).map(|p| p[0]..p[0].saturating_add(p[1])).collect();
                let mut order = Vec::new();
                editor_menu::replacement_order(&ranges, scope_start..scope_start.saturating_add(scope_length), &mut order);
                for (slot, index) in out.iter_mut().zip(&order) { *slot = *index as u32; }
                order.len().min(out.len())
            })
        })
    })
}

#[unsafe(no_mangle)]
extern "C" fn loom_editor_selection(initial_start: usize, initial_length: usize, scope_start: usize, scope_length: usize, edits: *const usize, count: usize) -> EditorSelection {
    guard(EditorSelection::default(), || {
        if count > 1 << 24 { return EditorSelection::default(); }
        lend_optional(edits, count * 3, |edits| {
            let Some(edits) = edits else { return EditorSelection::default() };
            let chosen = editor_menu::adjusted(
                initial_start..initial_start.saturating_add(initial_length),
                scope_start..scope_start.saturating_add(scope_length),
                edits.chunks_exact(3).map(|e| (e[0]..e[0].saturating_add(e[1]), e[2])),
            );
            EditorSelection { start: chosen.range.start, end: chosen.range.end, update_typing: chosen.update_typing }
        })
    })
}

#[cfg(test)]
#[test]
fn warmed_2d_steps_do_not_grow_world_storage() {
    use loom_physics_2d::{
        admission::WorldDef, geometry::Geometry, math::V2, types::{BodyDef, BodyType, ShapeDef}, world::World,
    };
    let mut world = World::new(WorldDef::default());
    let ground = world.create_body(&BodyDef::new(BodyType::Static, V2::ZERO));
    let floor = Geometry::Box {
        half_width: 40., half_height: 0.5, center: V2::new(0., -0.5), angle: 0., radius: 0.,
    };
    assert!(world.add_shape(ground, &floor, &ShapeDef::default()) >= 0);
    for row in 0..10 {
        let count = 10 - row;
        for i in 0..count {
            let x = (i as f32 - (count - 1) as f32 / 2.) * 1.05;
            let id = world.create_body(&BodyDef::new(BodyType::Dynamic, V2::new(x, 0.5 + row as f32)));
            assert!(world.add_shape(id, &Geometry::rectangle(1., 1.), &ShapeDef::default()) >= 0);
        }
    }
    for _ in 0..5 { world.step(1. / 60., 4); }
    let before = world.memory_report();
    for step in 0..60 {
        world.step(1. / 60., 4);
        assert_eq!(world.memory_report(), before, "step {step}");
    }
}
