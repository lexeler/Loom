use android_activity::{AndroidApp, AndroidAppWaker};
use jni::{
    EnvUnowned, JavaVM, NativeMethod, jni_sig, jni_str,
    objects::{JClass, JIntArray, JLongArray, JObject, JString, JValue},
    refs::Global,
    sys::{jboolean, jint, jlong},
};
use safer_ffi::prelude::*;
use std::{
    cell::RefCell,
    collections::VecDeque,
    ffi::c_void,
    sync::{Arc, Mutex, OnceLock},
    time::Instant,
};

#[path = "caret.rs"]
pub(crate) mod caret;

thread_local! {
    static DISPATCH_TEXT: RefCell<Vec<u8>> = const { RefCell::new(Vec::new()) };
}

pub fn set_dispatch_text(text: &str) {
    DISPATCH_TEXT.with_borrow_mut(|buf| {
        buf.clear();
        buf.extend_from_slice(text.as_bytes());
    });
}

#[unsafe(no_mangle)]
pub extern "C" fn loom_android_ime_text_len() -> u32 {
    DISPATCH_TEXT.with_borrow(|buf| buf.len() as u32)
}

#[unsafe(no_mangle)]
pub extern "C" fn loom_android_ime_text_byte(index: u32) -> u8 {
    DISPATCH_TEXT.with_borrow(|buf| buf.get(index as usize).copied().unwrap_or(0))
}

pub enum ImeCommand {
    Batch {
        session: u64,
        begin: bool,
        seq: u64,
        at: Instant,
    },
    Compose {
        session: u64,
        text: String,
        cursor: i32,
        seq: u64,
        at: Instant,
    },
    Commit {
        session: u64,
        text: String,
        cursor: i32,
        seq: u64,
        at: Instant,
    },
    ComposeRegion {
        session: u64,
        start: i32,
        end: i32,
        seq: u64,
        at: Instant,
    },
    FinishCompose {
        session: u64,
        seq: u64,
        at: Instant,
    },
    Selection {
        session: u64,
        start: i32,
        end: i32,
        seq: u64,
        at: Instant,
    },
    Replace {
        session: u64,
        start: i32,
        end: i32,
        text: String,
        cursor: i32,
        seq: u64,
        at: Instant,
    },
    Delete {
        session: u64,
        before: i32,
        after: i32,
        code_points: bool,
        seq: u64,
        at: Instant,
    },
    Action {
        session: u64,
        action: u32,
        seq: u64,
        at: Instant,
    },
    Dismiss {
        session: u64,
        seq: u64,
        at: Instant,
    },
}

struct ImeShared {
    waker: Option<AndroidAppWaker>,
    activity: Option<Arc<Global<JObject<'static>>>>,
    active_session: u64,
    flags: u32,
    limit: usize,
    text: String,
    sel_start: usize,
    sel_end: usize,
    comp_start: i32,
    comp_end: i32,
    batch_depth: u32,
    commits: u64,
    edit_seq: u64,
    presented_seq: u64,
    last_edit_us: u64,
    last_submit_us: u64,
    stale_rejected: u64,
    queue: VecDeque<ImeCommand>,
}

impl Default for ImeShared {
    fn default() -> Self {
        Self {
            waker: None,
            activity: None,
            active_session: 0,
            flags: 0,
            limit: 0,
            text: String::new(),
            sel_start: 0,
            sel_end: 0,
            comp_start: -1,
            comp_end: -1,
            batch_depth: 0,
            commits: 0,
            edit_seq: 0,
            presented_seq: 0,
            last_edit_us: 0,
            last_submit_us: 0,
            stale_rejected: 0,
            queue: VecDeque::new(),
        }
    }
}

static STATE: OnceLock<Mutex<ImeShared>> = OnceLock::new();

fn state() -> &'static Mutex<ImeShared> {
    STATE.get_or_init(|| Mutex::new(ImeShared::default()))
}

fn utf16_len(text: &str) -> usize {
    text.encode_utf16().count()
}

fn is_cluster_extender(c: char) -> bool {
    let u = c as u32;
    matches!(
        u,
        0x0300..=0x036F
            | 0x1AB0..=0x1AFF
            | 0x1DC0..=0x1DFF
            | 0x20D0..=0x20FF
            | 0xFE00..=0xFE0F
            | 0xFE20..=0xFE2F
            | 0x1F3FB..=0x1F3FF
            | 0xE0100..=0xE01EF
            | 0x200D
    )
}

fn is_regional_indicator(c: char) -> bool {
    matches!(c as u32, 0x1F1E6..=0x1F1FF)
}

fn cluster_boundaries(text: &str) -> Vec<(usize, usize)> {
    let mut out = vec![(0, 0)];
    let chars: Vec<(usize, char)> = text.char_indices().collect();
    let mut i = 0;
    let mut u16_pos = 0;
    while i < chars.len() {
        let (_, first) = chars[i];
        u16_pos += first.len_utf16();
        i += 1;
        if is_regional_indicator(first) && i < chars.len() && is_regional_indicator(chars[i].1) {
            u16_pos += chars[i].1.len_utf16();
            i += 1;
        }
        while i < chars.len() {
            let next = chars[i].1;
            if next == '\u{200D}' {
                u16_pos += next.len_utf16();
                i += 1;
                if i < chars.len() {
                    u16_pos += chars[i].1.len_utf16();
                    i += 1;
                }
            } else if is_cluster_extender(next) {
                u16_pos += next.len_utf16();
                i += 1;
            } else {
                break;
            }
        }
        let byte_end = if i < chars.len() {
            chars[i].0
        } else {
            text.len()
        };
        out.push((byte_end, u16_pos));
    }
    out
}

fn snap_cluster_byte(text: &str, target_u16: usize, round_up: bool) -> (usize, usize) {
    let bounds = cluster_boundaries(text);
    for window in bounds.windows(2) {
        let (b0, u0) = window[0];
        let (b1, u1) = window[1];
        if target_u16 <= u0 {
            return (b0, u0);
        }
        if target_u16 < u1 {
            return if round_up { (b1, u1) } else { (b0, u0) };
        }
    }
    *bounds.last().unwrap_or(&(0, 0))
}

fn sanitize_text(raw: &str, multiline: bool) -> String {
    raw.chars()
        .filter(|&c| c != '\r' && (c != '\n' || multiline))
        .collect()
}

fn fitting_prefix<'a>(text: &'a str, limit: usize, existing: &str, replacing_clusters: usize) -> &'a str {
    if limit == 0 {
        return text;
    }
    let existing_clusters = cluster_boundaries(existing).len().saturating_sub(1);
    let room = limit.saturating_sub(existing_clusters.saturating_sub(replacing_clusters));
    cluster_boundaries(text)
        .get(room)
        .map_or(text, |&(end, _)| &text[..end])
}

fn composing_span(shared: &ImeShared) -> Option<(usize, usize)> {
    if shared.comp_start >= 0 && shared.comp_end > shared.comp_start {
        Some((shared.comp_start as usize, shared.comp_end as usize))
    } else {
        None
    }
}

fn selected_range(shared: &ImeShared) -> (usize, usize) {
    (shared.sel_start.min(shared.sel_end), shared.sel_start.max(shared.sel_end))
}

fn composing_excess(shared: &ImeShared) -> Option<(usize, usize)> {
    let (start_u16, end_u16) = composing_span(shared)?;
    let (start_b, _) = snap_cluster_byte(&shared.text, start_u16, false);
    let (end_b, end_aligned) = snap_cluster_byte(&shared.text, end_u16, true);
    let composing = shared.text.get(start_b..end_b)?;
    let clusters = cluster_boundaries(composing).len().saturating_sub(1);
    let kept = fitting_prefix(composing, shared.limit, &shared.text, clusters).len();
    let excess = utf16_len(&composing[kept..]);
    (excess > 0).then(|| (end_aligned - excess, end_aligned))
}

fn offset_after_erasing(offset: usize, (start, end): (usize, usize)) -> usize {
    if offset >= end {
        offset - (end - start)
    } else {
        offset.min(start)
    }
}

fn erase_composing_excess(shared: &mut ImeShared, (start, end): (usize, usize)) {
    let (start_b, _) = snap_cluster_byte(&shared.text, start, false);
    let (end_b, _) = snap_cluster_byte(&shared.text, end, true);
    shared.text.replace_range(start_b..end_b, "");
    shared.sel_start = offset_after_erasing(shared.sel_start, (start, end));
    shared.sel_end = offset_after_erasing(shared.sel_end, (start, end));
    adjust_composing_for_delete(shared, start, end);
}

fn finish_composing_shadow(shared: &mut ImeShared) -> Option<(usize, usize)> {
    let excess = composing_excess(shared);
    if let Some(excess) = excess {
        erase_composing_excess(shared, excess);
    }
    shared.comp_start = -1;
    shared.comp_end = -1;
    excess
}

fn move_composing_shadow(shared: &mut ImeShared, start: usize, end: usize) {
    let leaves_text = composing_span(shared).is_some_and(|(old_start, old_end)| old_start < start || end < old_end);
    let excess = composing_excess(shared).filter(|_| leaves_text);
    shared.comp_start = start as i32;
    shared.comp_end = end as i32;
    if let Some(excess) = excess {
        erase_composing_excess(shared, excess);
    }
}

fn replace_range_shadow(shared: &mut ImeShared, start_u16: usize, end_u16: usize, raw: &str, cursor: i32, composing: bool) {
    let lo_u16 = start_u16.min(end_u16);
    let hi_u16 = start_u16.max(end_u16);
    let (start_b, start_aligned_u16) = snap_cluster_byte(&shared.text, lo_u16, false);
    let (end_b, _) = if lo_u16 == hi_u16 {
        (start_b, start_aligned_u16)
    } else {
        let (eb, eu) = snap_cluster_byte(&shared.text, hi_u16, true);
        (eb.max(start_b), eu.max(start_aligned_u16))
    };
    let replacing_clusters = cluster_boundaries(&shared.text[start_b..end_b]).len().saturating_sub(1);
    let multiline = (shared.flags & 1) != 0;
    let clean = sanitize_text(raw, multiline);
    let insert = if composing {
        &clean
    } else {
        fitting_prefix(&clean, shared.limit, &shared.text, replacing_clusters)
    };
    let insert_u16 = utf16_len(insert);
    shared.text.replace_range(start_b..end_b, insert);
    if composing && insert_u16 > 0 {
        shared.comp_start = start_aligned_u16 as i32;
        shared.comp_end = (start_aligned_u16 + insert_u16) as i32;
    } else {
        shared.comp_start = -1;
        shared.comp_end = -1;
    }
    let total_u16 = utf16_len(&shared.text);
    let end_actual_u16 = start_aligned_u16 + insert_u16;
    let desired = caret::after_edit(start_aligned_u16, end_actual_u16, cursor, total_u16);
    let (_, pos_u16) = snap_cluster_byte(&shared.text, desired, cursor > 1);
    shared.sel_start = pos_u16;
    shared.sel_end = pos_u16;
}

fn adjust_composing_for_delete(shared: &mut ImeShared, del_start: usize, del_end: usize) {
    if shared.comp_start < 0 || shared.comp_end < shared.comp_start {
        return;
    }
    let cs = shared.comp_start as usize;
    let ce = shared.comp_end as usize;
    let removed = del_end - del_start;
    let ns = if cs <= del_start {
        cs
    } else if cs < del_end {
        del_start
    } else {
        cs - removed
    };
    let ne = if ce <= del_start {
        ce
    } else if ce < del_end {
        del_start
    } else {
        ce - removed
    };
    if ns < ne {
        shared.comp_start = ns as i32;
        shared.comp_end = ne as i32;
    } else {
        shared.comp_start = -1;
        shared.comp_end = -1;
    }
}

fn apply_shadow_delete(shared: &mut ImeShared, before: usize, after: usize, code_points: bool) {
    let (lo, hi) = selected_range(shared);
    let kept = composing_span(shared).filter(|&(start, end)| start <= lo && hi <= end).unwrap_or((lo, hi));
    delete_around_shadow(shared, kept, before, after, code_points);
}

fn delete_around_shadow(shared: &mut ImeShared, (lo, hi): (usize, usize), before: usize, after: usize, code_points: bool) {
    if before == 0 && after == 0 {
        return;
    }
    let (lo_b, lo_u16) = snap_cluster_byte(&shared.text, lo, false);
    let (hi_b, hi_u16) = snap_cluster_byte(&shared.text, hi, true);
    let total_u16 = utf16_len(&shared.text);

    let (after_end_b, after_end_u16) = if after == 0 {
        (hi_b, hi_u16)
    } else if code_points {
        let mut remaining = after;
        let mut idx = hi_b;
        for ch in shared.text[hi_b..].chars() {
            if remaining == 0 {
                break;
            }
            idx += ch.len_utf8();
            remaining -= 1;
        }
        snap_cluster_byte(&shared.text, utf16_len(&shared.text[..idx]), true)
    } else {
        snap_cluster_byte(&shared.text, hi_u16.saturating_add(after).min(total_u16), true)
    };

    if after_end_b > hi_b {
        shared.text.replace_range(hi_b..after_end_b, "");
        adjust_composing_for_delete(shared, hi_u16, after_end_u16);
    }

    let (before_start_b, before_start_u16) = if before == 0 {
        (lo_b, lo_u16)
    } else if code_points {
        let mut remaining = before;
        let mut idx = lo_b;
        for (bi, _) in shared.text[..lo_b].char_indices().rev() {
            if remaining == 0 {
                break;
            }
            idx = bi;
            remaining -= 1;
        }
        snap_cluster_byte(&shared.text, utf16_len(&shared.text[..idx]), false)
    } else {
        snap_cluster_byte(&shared.text, lo_u16.saturating_sub(before), false)
    };

    if lo_b > before_start_b {
        shared.text.replace_range(before_start_b..lo_b, "");
        let removed_u16 = lo_u16 - before_start_u16;
        shared.sel_start = shared.sel_start.saturating_sub(removed_u16);
        shared.sel_end = shared.sel_end.saturating_sub(removed_u16);
        adjust_composing_for_delete(shared, before_start_u16, lo_u16);
    }
    let max_u16 = utf16_len(&shared.text);
    shared.sel_start = shared.sel_start.min(max_u16);
    shared.sel_end = shared.sel_end.min(max_u16);
}

fn replace_text_shadow(shared: &mut ImeShared, start: usize, end: usize, raw: &str, cursor: i32) {
    let (start, end) = match finish_composing_shadow(shared) {
        Some(excess) => (offset_after_erasing(start, excess), offset_after_erasing(end, excess)),
        None => (start, end),
    };
    replace_range_shadow(shared, start, end, raw, cursor, false);
}

fn perform_action_shadow(shared: &mut ImeShared, action: u32) {
    let (lo, hi) = selected_range(shared);
    match action {
        101 | 102 if lo < hi => replace_range_shadow(shared, lo, hi, "", 1, false),
        101 => delete_around_shadow(shared, (lo, hi), 1, 0, false),
        102 => delete_around_shadow(shared, (lo, hi), 0, 1, false),
        2..=4 | 6 | 100 => {
            finish_composing_shadow(shared);
            if action == 100 && (shared.flags & 1) != 0 && (shared.flags & 8) == 0 {
                let (lo, hi) = selected_range(shared);
                replace_range_shadow(shared, lo, hi, "\n", 1, false);
            }
        }
        _ => {}
    }
}

fn enqueue_command(session: jlong, build: impl FnOnce(&mut ImeShared, u64, u64, Instant) -> Option<ImeCommand>) -> bool {
    let waker = {
        let mut shared = state().lock().unwrap();
        let sid = session.max(0) as u64;
        if sid == 0 || sid != shared.active_session {
            shared.stale_rejected += 1;
            return false;
        }
        shared.edit_seq += 1;
        let seq = shared.edit_seq;
        let now = Instant::now();
        let Some(cmd) = build(&mut shared, sid, seq, now) else {
            shared.edit_seq -= 1;
            return false;
        };
        shared.queue.push_back(cmd);
        shared.waker.clone()
    };
    if let Some(waker) = waker {
        waker.wake();
    }
    true
}

extern "system" fn native_begin_batch<'local>(
    mut env: EnvUnowned<'local>,
    _class: JClass<'local>,
    session: jlong,
) -> jboolean {
    let outcome = env.with_env(|_env| -> jni::errors::Result<bool> {
        Ok(enqueue_command(session, |shared, sid, seq, at| {
            shared.batch_depth += 1;
            Some(ImeCommand::Batch {
                session: sid,
                begin: true,
                seq,
                at,
            })
        }))
    });
    matches!(outcome.into_outcome(), jni::Outcome::Ok(true))
}

extern "system" fn native_end_batch<'local>(
    mut env: EnvUnowned<'local>,
    _class: JClass<'local>,
    session: jlong,
) -> jboolean {
    let outcome = env.with_env(|_env| -> jni::errors::Result<bool> {
        Ok(enqueue_command(session, |shared, sid, seq, at| {
            shared.batch_depth = shared.batch_depth.saturating_sub(1);
            Some(ImeCommand::Batch {
                session: sid,
                begin: false,
                seq,
                at,
            })
        }))
    });
    matches!(outcome.into_outcome(), jni::Outcome::Ok(true))
}

extern "system" fn native_set_composing_text<'local>(
    mut env: EnvUnowned<'local>,
    _class: JClass<'local>,
    session: jlong,
    text: JString<'local>,
    cursor: jint,
) -> jboolean {
    let outcome = env.with_env(|_env| -> jni::errors::Result<bool> {
        let value = text.to_string();
        Ok(enqueue_command(session, |shared, sid, seq, at| {
            let (s, e) = if shared.comp_start >= 0 && shared.comp_end >= shared.comp_start {
                (shared.comp_start as usize, shared.comp_end as usize)
            } else {
                (shared.sel_start.min(shared.sel_end), shared.sel_start.max(shared.sel_end))
            };
            replace_range_shadow(shared, s, e, &value, cursor, true);
            Some(ImeCommand::Compose {
                session: sid,
                text: value,
                cursor,
                seq,
                at,
            })
        }))
    });
    matches!(outcome.into_outcome(), jni::Outcome::Ok(true))
}

extern "system" fn native_commit_text<'local>(
    mut env: EnvUnowned<'local>,
    _class: JClass<'local>,
    session: jlong,
    text: JString<'local>,
    cursor: jint,
) -> jboolean {
    let outcome = env.with_env(|_env| -> jni::errors::Result<bool> {
        let value = text.to_string();
        Ok(enqueue_command(session, |shared, sid, seq, at| {
            let (s, e) = if shared.comp_start >= 0 && shared.comp_end >= shared.comp_start {
                (shared.comp_start as usize, shared.comp_end as usize)
            } else {
                (shared.sel_start.min(shared.sel_end), shared.sel_start.max(shared.sel_end))
            };
            replace_range_shadow(shared, s, e, &value, cursor, false);
            Some(ImeCommand::Commit {
                session: sid,
                text: value,
                cursor,
                seq,
                at,
            })
        }))
    });
    matches!(outcome.into_outcome(), jni::Outcome::Ok(true))
}

extern "system" fn native_set_composing_region<'local>(
    mut env: EnvUnowned<'local>,
    _class: JClass<'local>,
    session: jlong,
    start: jint,
    end: jint,
) -> jboolean {
    let outcome = env.with_env(|_env| -> jni::errors::Result<bool> {
        Ok(enqueue_command(session, |shared, sid, seq, at| {
            let total = utf16_len(&shared.text);
            let a = start.max(0).min(total as i32) as usize;
            let b = end.max(0).min(total as i32) as usize;
            let lo = a.min(b);
            let hi = a.max(b);
            if lo == hi {
                finish_composing_shadow(shared);
            } else {
                let (_, s) = snap_cluster_byte(&shared.text, lo, false);
                let (_, e) = snap_cluster_byte(&shared.text, hi, true);
                move_composing_shadow(shared, s, e.max(s));
            }
            Some(ImeCommand::ComposeRegion {
                session: sid,
                start,
                end,
                seq,
                at,
            })
        }))
    });
    matches!(outcome.into_outcome(), jni::Outcome::Ok(true))
}

extern "system" fn native_finish_composing_text<'local>(
    mut env: EnvUnowned<'local>,
    _class: JClass<'local>,
    session: jlong,
) -> jboolean {
    let outcome = env.with_env(|_env| -> jni::errors::Result<bool> {
        Ok(enqueue_command(session, |shared, sid, seq, at| {
            finish_composing_shadow(shared);
            Some(ImeCommand::FinishCompose {
                session: sid,
                seq,
                at,
            })
        }))
    });
    matches!(outcome.into_outcome(), jni::Outcome::Ok(true))
}

extern "system" fn native_set_selection<'local>(
    mut env: EnvUnowned<'local>,
    _class: JClass<'local>,
    session: jlong,
    start: jint,
    end: jint,
) -> jboolean {
    let outcome = env.with_env(|_env| -> jni::errors::Result<bool> {
        Ok(enqueue_command(session, |shared, sid, seq, at| {
            let total = utf16_len(&shared.text);
            let a = start.max(0).min(total as i32) as usize;
            let b = end.max(0).min(total as i32) as usize;
            if a == b {
                let (_, p) = snap_cluster_byte(&shared.text, a, false);
                shared.sel_start = p;
                shared.sel_end = p;
            } else if a < b {
                let (_, s) = snap_cluster_byte(&shared.text, a, false);
                let (_, e) = snap_cluster_byte(&shared.text, b, true);
                shared.sel_start = s;
                shared.sel_end = e.max(s);
            } else {
                let (_, s) = snap_cluster_byte(&shared.text, b, false);
                let (_, e) = snap_cluster_byte(&shared.text, a, true);
                shared.sel_start = s;
                shared.sel_end = e.max(s);
            }
            Some(ImeCommand::Selection {
                session: sid,
                start,
                end,
                seq,
                at,
            })
        }))
    });
    matches!(outcome.into_outcome(), jni::Outcome::Ok(true))
}

extern "system" fn native_replace_text<'local>(
    mut env: EnvUnowned<'local>,
    _class: JClass<'local>,
    session: jlong,
    start: jint,
    end: jint,
    text: JString<'local>,
    cursor: jint,
) -> jboolean {
    let outcome = env.with_env(|_env| -> jni::errors::Result<bool> {
        let value = text.to_string();
        Ok(enqueue_command(session, |shared, sid, seq, at| {
            let total = utf16_len(&shared.text);
            let s = start.max(0).min(total as i32) as usize;
            let e = end.max(0).min(total as i32) as usize;
            replace_text_shadow(shared, s, e, &value, cursor);
            Some(ImeCommand::Replace {
                session: sid,
                start,
                end,
                text: value,
                cursor,
                seq,
                at,
            })
        }))
    });
    matches!(outcome.into_outcome(), jni::Outcome::Ok(true))
}

extern "system" fn native_delete_surrounding_text<'local>(
    mut env: EnvUnowned<'local>,
    _class: JClass<'local>,
    session: jlong,
    before: jint,
    after: jint,
    code_points: jboolean,
) -> jboolean {
    let outcome = env.with_env(|_env| -> jni::errors::Result<bool> {
        if before < 0 || after < 0 {
            return Ok(false);
        }
        Ok(enqueue_command(session, |shared, sid, seq, at| {
            apply_shadow_delete(shared, before as usize, after as usize, code_points);
            Some(ImeCommand::Delete {
                session: sid,
                before,
                after,
                code_points,
                seq,
                at,
            })
        }))
    });
    matches!(outcome.into_outcome(), jni::Outcome::Ok(true))
}

extern "system" fn native_perform_action<'local>(
    mut env: EnvUnowned<'local>,
    _class: JClass<'local>,
    session: jlong,
    action: jint,
) -> jboolean {
    let outcome = env.with_env(|_env| -> jni::errors::Result<bool> {
        Ok(enqueue_command(session, |shared, sid, seq, at| {
            let code = action.max(0) as u32;
            perform_action_shadow(shared, code);
            Some(ImeCommand::Action {
                session: sid,
                action: code,
                seq,
                at,
            })
        }))
    });
    matches!(outcome.into_outcome(), jni::Outcome::Ok(true))
}

extern "system" fn native_reject_stale<'local>(
    mut env: EnvUnowned<'local>,
    _class: JClass<'local>,
) {
    let _ = env.with_env(|_env| -> jni::errors::Result<()> {
        state().lock().unwrap().stale_rejected += 1;
        Ok(())
    });
}

extern "system" fn native_dismiss_keyboard<'local>(
    mut env: EnvUnowned<'local>,
    _class: JClass<'local>,
    session: jlong,
) {
    let _ = env.with_env(|_env| -> jni::errors::Result<()> {
        let _ = enqueue_command(session, |_shared, sid, seq, at| {
            Some(ImeCommand::Dismiss {
                session: sid,
                seq,
                at,
            })
        });
        Ok(())
    });
}

pub fn enqueue_hardware_action(action: u32) -> bool {
    let sid = { state().lock().unwrap().active_session };
    if sid == 0 {
        return false;
    }
    enqueue_command(sid as jlong, |_shared, session, seq, at| {
        Some(ImeCommand::Action {
            session,
            action,
            seq,
            at,
        })
    })
}

extern "system" fn native_query_text<'local>(
    mut env: EnvUnowned<'local>,
    _class: JClass<'local>,
    session: jlong,
    kind: jint,
    arg1: jint,
    _arg2: jint,
) -> JString<'local> {
    let outcome = env.with_env(|env| -> jni::errors::Result<JString<'local>> {
        let result = {
            let shared = state().lock().unwrap();
            let sid = session.max(0) as u64;
            if sid == 0 || sid != shared.active_session {
                None
            } else {
                let lo = shared.sel_start.min(shared.sel_end);
                let hi = shared.sel_start.max(shared.sel_end);
                let (lo_b, _) = snap_cluster_byte(&shared.text, lo, false);
                let (hi_b, _) = snap_cluster_byte(&shared.text, hi, true);
                let hi_b = hi_b.max(lo_b);
                let slice = match kind {
                    0 => {
                        let n = arg1.max(0) as usize;
                        let (from, _) = snap_cluster_byte(&shared.text, lo.saturating_sub(n), true);
                        shared.text[from.min(lo_b)..lo_b].to_owned()
                    }
                    1 => {
                        let n = arg1.max(0) as usize;
                        let (to, _) = snap_cluster_byte(&shared.text, hi.saturating_add(n), false);
                        shared.text[hi_b..to.max(hi_b)].to_owned()
                    }
                    2 => shared.text[lo_b..hi_b].to_owned(),
                    _ => shared.text.clone(),
                };
                Some(slice)
            }
        };
        match result {
            Some(s) => env.new_string(s),
            None => Ok(JString::null()),
        }
    });
    match outcome.into_outcome() {
        jni::Outcome::Ok(s) => s,
        _ => JString::null(),
    }
}

extern "system" fn native_query_state<'local>(
    mut env: EnvUnowned<'local>,
    _class: JClass<'local>,
    session: jlong,
) -> JIntArray<'local> {
    let outcome = env.with_env(|env| -> jni::errors::Result<JIntArray<'local>> {
        let values = {
            let shared = state().lock().unwrap();
            let sid = session.max(0) as u64;
            if sid == 0 || sid != shared.active_session {
                [0, 0, 0, -1, -1, 0]
            } else {
                [
                    1,
                    shared.sel_start as jint,
                    shared.sel_end as jint,
                    shared.comp_start,
                    shared.comp_end,
                    utf16_len(&shared.text) as jint,
                ]
            }
        };
        let arr = env.new_int_array(values.len())?;
        arr.set_region(env, 0, &values)?;
        Ok(arr)
    });
    match outcome.into_outcome() {
        jni::Outcome::Ok(a) => a,
        _ => JIntArray::null(),
    }
}

extern "system" fn native_metrics<'local>(
    mut env: EnvUnowned<'local>,
    _class: JClass<'local>,
) -> JLongArray<'local> {
    let outcome = env.with_env(|env| -> jni::errors::Result<JLongArray<'local>> {
        let values = {
            let shared = state().lock().unwrap();
            [
                shared.active_session as jlong,
                shared.edit_seq as jlong,
                shared.presented_seq as jlong,
                shared.last_edit_us as jlong,
                shared.last_submit_us as jlong,
                shared.stale_rejected as jlong,
                shared.commits as jlong,
            ]
        };
        let arr = env.new_long_array(values.len())?;
        arr.set_region(env, 0, &values)?;
        Ok(arr)
    });
    match outcome.into_outcome() {
        jni::Outcome::Ok(a) => a,
        _ => JLongArray::null(),
    }
}

pub fn init(app: &AndroidApp) {
    let waker = app.create_waker();
    {
        let mut shared = state().lock().unwrap();
        shared.waker = Some(waker);
    }
    let Ok(vm) = JavaVM::singleton() else {
        log::error!("JavaVM singleton unavailable");
        return;
    };
    let raw_activity = app.activity_as_ptr();
    let res = vm.attach_current_thread(|env| -> jni::errors::Result<()> {
        let local = unsafe { JObject::from_raw(env, raw_activity.cast()) };
        let global = env.new_global_ref(&local)?;
        let class = env.get_object_class(&local)?;
        let methods = unsafe {
            [
                NativeMethod::from_raw_parts(
                    jni_str!("nativeBeginBatch"),
                    jni_str!("(J)Z"),
                    native_begin_batch as *mut c_void,
                ),
                NativeMethod::from_raw_parts(
                    jni_str!("nativeEndBatch"),
                    jni_str!("(J)Z"),
                    native_end_batch as *mut c_void,
                ),
                NativeMethod::from_raw_parts(
                    jni_str!("nativeSetComposingText"),
                    jni_str!("(JLjava/lang/String;I)Z"),
                    native_set_composing_text as *mut c_void,
                ),
                NativeMethod::from_raw_parts(
                    jni_str!("nativeCommitText"),
                    jni_str!("(JLjava/lang/String;I)Z"),
                    native_commit_text as *mut c_void,
                ),
                NativeMethod::from_raw_parts(
                    jni_str!("nativeSetComposingRegion"),
                    jni_str!("(JII)Z"),
                    native_set_composing_region as *mut c_void,
                ),
                NativeMethod::from_raw_parts(
                    jni_str!("nativeFinishComposingText"),
                    jni_str!("(J)Z"),
                    native_finish_composing_text as *mut c_void,
                ),
                NativeMethod::from_raw_parts(
                    jni_str!("nativeSetSelection"),
                    jni_str!("(JII)Z"),
                    native_set_selection as *mut c_void,
                ),
                NativeMethod::from_raw_parts(
                    jni_str!("nativeReplaceText"),
                    jni_str!("(JIILjava/lang/String;I)Z"),
                    native_replace_text as *mut c_void,
                ),
                NativeMethod::from_raw_parts(
                    jni_str!("nativeDeleteSurroundingText"),
                    jni_str!("(JIIZ)Z"),
                    native_delete_surrounding_text as *mut c_void,
                ),
                NativeMethod::from_raw_parts(
                    jni_str!("nativePerformAction"),
                    jni_str!("(JI)Z"),
                    native_perform_action as *mut c_void,
                ),
                NativeMethod::from_raw_parts(
                    jni_str!("nativeDismissKeyboard"),
                    jni_str!("(J)V"),
                    native_dismiss_keyboard as *mut c_void,
                ),
                NativeMethod::from_raw_parts(
                    jni_str!("nativeRejectStale"),
                    jni_str!("()V"),
                    native_reject_stale as *mut c_void,
                ),
                NativeMethod::from_raw_parts(
                    jni_str!("nativeQueryText"),
                    jni_str!("(JIII)Ljava/lang/String;"),
                    native_query_text as *mut c_void,
                ),
                NativeMethod::from_raw_parts(
                    jni_str!("nativeQueryState"),
                    jni_str!("(J)[I"),
                    native_query_state as *mut c_void,
                ),
                NativeMethod::from_raw_parts(
                    jni_str!("nativeMetrics"),
                    jni_str!("()[J"),
                    native_metrics as *mut c_void,
                ),
            ]
        };
        unsafe { env.register_native_methods(&class, &methods)? };
        state().lock().unwrap().activity = Some(Arc::new(global));
        Ok(())
    });
    if let Err(err) = res {
        log::error!("IME init failed: {err:?}");
    }
}

pub fn drain() -> Vec<ImeCommand> {
    let mut shared = state().lock().unwrap();
    shared.queue.drain(..).collect()
}

pub fn record_presented(seq: u64, edit_us: u64, submit_us: u64) {
    let mut shared = state().lock().unwrap();
    if seq > shared.presented_seq {
        shared.presented_seq = seq;
    }
    shared.last_edit_us = edit_us;
    shared.last_submit_us = submit_us;
}

pub fn notify_action(action: &str) {
    let activity = { state().lock().unwrap().activity.clone() };
    let (Ok(vm), Some(activity)) = (JavaVM::singleton(), activity) else {
        return;
    };
    let _ = vm.attach_current_thread(|env| -> jni::errors::Result<()> {
        let jtext = env.new_string(action)?;
        env.call_method(
            activity.as_ref().as_ref(),
            jni_str!("notifyLastAction"),
            jni_sig!("(Ljava/lang/String;)V"),
            &[JValue::Object(&jtext)],
        )?;
        Ok(())
    });
}

fn push_to_java(
    session: u64,
    flags: u32,
    text: &str,
    sel_start: i32,
    sel_end: i32,
    comp_start: i32,
    comp_end: i32,
    commits: u64,
    restart_input: bool,
) {
    let activity = { state().lock().unwrap().activity.clone() };
    let (Ok(vm), Some(activity)) = (JavaVM::singleton(), activity) else {
        return;
    };
    let res = vm.attach_current_thread(|env| -> jni::errors::Result<()> {
        let jtext = env.new_string(text)?;
        let args = [
            JValue::Long(session as jlong),
            JValue::Int(flags as jint),
            JValue::Object(&jtext),
            JValue::Int(sel_start),
            JValue::Int(sel_end),
            JValue::Int(comp_start),
            JValue::Int(comp_end),
            JValue::Long(commits as jlong),
            JValue::Bool(restart_input),
        ];
        env.call_method(
            activity.as_ref().as_ref(),
            jni_str!("syncImeSession"),
            jni_sig!("(JILjava/lang/String;IIIIJZ)V"),
            &args,
        )?;
        Ok(())
    });
    if let Err(err) = res {
        log::warn!("syncImeSession failed: {err:?}");
    }
}

#[ffi_export]
pub fn loom_android_ime_state(
    session: u64,
    flags: u32,
    limit: i32,
    text: char_p::Ref<'_>,
    sel_start: i32,
    sel_end: i32,
    comp_start: i32,
    comp_end: i32,
    commits: u64,
    ack_seq: u64,
    restart: bool,
) {
    let text_str = text.to_str();
    let should_push = {
        let mut shared = state().lock().unwrap();
        let session_changed = session != shared.active_session;
        if session_changed || (ack_seq >= shared.edit_seq && shared.batch_depth == 0) {
            if session_changed {
                shared.queue.clear();
                shared.batch_depth = 0;
            }
            shared.active_session = session;
            shared.flags = flags;
            shared.limit = limit.max(0) as usize;
            shared.text.clear();
            shared.text.push_str(text_str);
            shared.sel_start = sel_start.max(0) as usize;
            shared.sel_end = sel_end.max(0) as usize;
            shared.comp_start = comp_start;
            shared.comp_end = comp_end;
            shared.commits = commits;
            true
        } else {
            false
        }
    };
    if should_push {
        push_to_java(
            session,
            flags,
            text_str,
            sel_start,
            sel_end,
            comp_start,
            comp_end,
            commits,
            restart,
        );
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn field(text: &str, caret: usize, limit: usize) -> ImeShared {
        ImeShared {
            text: text.to_owned(),
            sel_start: caret,
            sel_end: caret,
            limit,
            ..Default::default()
        }
    }

    fn snapshot(shared: &ImeShared) -> (&str, (usize, usize), Option<(usize, usize)>) {
        (&shared.text, selected_range(shared), composing_span(shared))
    }

    #[test]
    fn commit_cursor_uses_utf16_relative_to_the_insert() {
        for (cursor, expected) in [(0, 2), (-1, 1), (1, 4), (2, 6), (i32::MIN, 0), (i32::MAX, 7)] {
            let mut shared = field("ab🌙z", 2, 0);
            replace_range_shadow(&mut shared, 2, 2, "()", cursor, false);
            assert_eq!(snapshot(&shared), ("ab()🌙z", (expected, expected), None));
        }
    }

    #[test]
    fn composition_stays_whole_over_the_limit_until_commit() {
        let mut shared = field("ab", 2, 3);
        replace_range_shadow(&mut shared, 2, 2, "zhong", 1, true);
        assert_eq!(snapshot(&shared), ("abzhong", (7, 7), Some((2, 7))));
        replace_range_shadow(&mut shared, 2, 7, "中", 1, false);
        assert_eq!(snapshot(&shared), ("ab中", (3, 3), None));
    }

    #[test]
    fn finishing_at_capacity_trims_the_composition() {
        let mut shared = field("a", 1, 1);
        replace_range_shadow(&mut shared, 1, 1, "ni", 1, true);
        assert_eq!(snapshot(&shared), ("ani", (3, 3), Some((1, 3))));
        finish_composing_shadow(&mut shared);
        assert_eq!(snapshot(&shared), ("a", (1, 1), None));
    }

    #[test]
    fn moving_the_composition_trims_the_text_it_leaves() {
        let mut shared = field("abcd", 2, 5);
        replace_range_shadow(&mut shared, 2, 2, "zhong", 1, true);
        move_composing_shadow(&mut shared, 0, 7);
        assert_eq!(snapshot(&shared), ("abzhongcd", (7, 7), Some((0, 7))));
        move_composing_shadow(&mut shared, 7, 9);
        assert_eq!(snapshot(&shared), ("abzcd", (3, 3), Some((3, 5))));
    }

    #[test]
    fn replacement_keeps_its_target_when_the_composition_is_trimmed() {
        let mut shared = field("abcd", 2, 5);
        replace_range_shadow(&mut shared, 2, 2, "zhong", 1, true);
        replace_text_shadow(&mut shared, 7, 9, "x", 1);
        assert_eq!(snapshot(&shared), ("abzx", (4, 4), None));
    }

    #[test]
    fn only_actions_that_end_the_composition_trim_it() {
        for action in [5, 7, 103, 104, 105, 106, 107, 108, 109] {
            let mut shared = field("ab", 2, 3);
            replace_range_shadow(&mut shared, 2, 2, "zhong", 1, true);
            perform_action_shadow(&mut shared, action);
            assert_eq!(snapshot(&shared), ("abzhong", (7, 7), Some((2, 7))), "action {action}");
        }
        for action in [2, 3, 4, 6, 100] {
            let mut shared = field("ab", 2, 3);
            replace_range_shadow(&mut shared, 2, 2, "zhong", 1, true);
            perform_action_shadow(&mut shared, action);
            assert_eq!(snapshot(&shared), ("abz", (3, 3), None), "action {action}");
        }
    }

    #[test]
    fn surrounding_deletion_keeps_the_composition() {
        for code_points in [false, true] {
            let mut shared = field("hello !", 6, 0);
            replace_range_shadow(&mut shared, 6, 6, "wor", 1, true);
            apply_shadow_delete(&mut shared, 1, 1, code_points);
            assert_eq!(snapshot(&shared), ("hellowor", (8, 8), Some((5, 8))));
            perform_action_shadow(&mut shared, 101);
            assert_eq!(snapshot(&shared), ("hellowo", (7, 7), Some((5, 7))));
        }
    }

    #[test]
    fn return_ends_the_composition_and_adds_a_line() {
        let mut shared = field("ab", 2, 4);
        shared.flags = 1;
        replace_range_shadow(&mut shared, 2, 2, "z", 1, true);
        perform_action_shadow(&mut shared, 100);
        assert_eq!(snapshot(&shared), ("abz\n", (4, 4), None));
    }
}
