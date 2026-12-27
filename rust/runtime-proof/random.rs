#![forbid(unsafe_code)]

#[path = "random/check.rs"]
mod check;
#[path = "random/fixture.rs"]
mod fixture;
#[path = "random/host.rs"]
mod host;
#[path = "random/steps.rs"]
mod steps;
#[path = "random/wire.rs"]
mod wire;

use host::{LoadedPage, SharedResources, load_page};
use std::{
    collections::BTreeMap,
    fs::OpenOptions,
    io::Write,
    path::{Path, PathBuf},
    process::ExitCode,
    sync::{
        Arc, Mutex,
        atomic::{AtomicUsize, Ordering},
    },
    time::Instant,
};
use steps::{
    Action, Fault, RunOptions, check_memory_growth, generate_actions, install_panic_hook,
    minimize_sequence, run_sequence,
};
use wire::parse_json;

const PRIORITY_PREFIXES: &[&str] = &[
    "main.shell",
    "chatlist.",
    "chat.screen",
    "chat.history.",
    "chat.input.",
    "navigation.bar",
    "settings.",
    "peer.info.",
    "modal.chrome",
    "alerts.",
    "contacts.",
    "main.tabs",
];

fn is_priority(name: &str) -> bool {
    PRIORITY_PREFIXES.iter().any(|p| name.starts_with(p))
}

#[derive(Clone)]
struct ManifestEntry {
    page_name: String,
    bundle_dir: PathBuf,
    proj_dir: Option<PathBuf>,
    priority: bool,
}

fn load_manifest(path: &Path, filter: Option<&str>, priority_only: bool, rest_only: bool) -> Result<Vec<ManifestEntry>, String> {
    let text = std::fs::read_to_string(path).map_err(|e| format!("read manifest: {e}"))?;
    let mut seen = std::collections::BTreeSet::new();
    let mut prio = Vec::new();
    let mut rest = Vec::new();
    for line in text.lines() {
        if line.trim().is_empty() {
            continue;
        }
        let val = parse_json(line)?;
        let Some(page_path) = val.field("page").and_then(wire::Val::as_str) else {
            continue;
        };
        if !page_path.contains("/corpus/telegram/packages/") {
            continue;
        }
        let Some(bundle) = val.field("bundle").and_then(wire::Val::as_str) else {
            continue;
        };
        let bundle_dir = PathBuf::from(bundle);
        if !bundle_dir.join("page.loomb").exists() {
            continue;
        }
        let page_name = Path::new(page_path)
            .file_name()
            .and_then(|s| s.to_str())
            .unwrap_or(page_path)
            .to_owned();
        if !seen.insert(page_path.to_owned()) {
            continue;
        }
        if let Some(f) = filter
            && !page_name.contains(f)
            && !page_path.contains(f)
        {
            continue;
        }
        let recorded = val.field("recorded").and_then(wire::Val::as_bool).unwrap_or(false);
        let proj_dir = if recorded {
            let candidate = bundle_dir
                .parent()
                .and_then(|p| p.parent())
                .map(|root| root.join("projection").join(bundle_dir.file_name().unwrap_or_default()));
            candidate.filter(|p| p.join("hosts").exists() && p.join("steps.gz").exists())
        } else {
            None
        };
        let is_prio = is_priority(&page_name);
        if priority_only && !is_prio {
            continue;
        }
        if rest_only && is_prio {
            continue;
        }
        let entry = ManifestEntry {
            page_name,
            bundle_dir,
            proj_dir,
            priority: is_prio,
        };
        if is_prio {
            prio.push(entry);
        } else {
            rest.push(entry);
        }
    }
    prio.sort_by(|a, b| a.page_name.cmp(&b.page_name));
    rest.sort_by(|a, b| a.page_name.cmp(&b.page_name));
    prio.extend(rest);
    Ok(prio)
}

fn format_actions(actions: &[Action]) -> String {
    actions
        .iter()
        .map(Action::short)
        .collect::<Vec<_>>()
        .join("; ")
}

struct Config {
    fixture: Option<PathBuf>,
    manifest: PathBuf,
    strings: Option<PathBuf>,
    locale_host: Option<PathBuf>,
    dyld: Option<PathBuf>,
    filter: Option<String>,
    priority_only: bool,
    rest_only: bool,
    seeds_priority: u64,
    seeds_other: u64,
    seed_start: u64,
    steps_per_seed: usize,
    jobs: usize,
    timing_ms: Option<u64>,
    check_quiet: bool,
    memory_check: bool,
    minimize: bool,
    max_faults_per_page: usize,
    tsv_out: Option<PathBuf>,
    stop_on_first: bool,
}

impl Default for Config {
    fn default() -> Self {
        let shared = PathBuf::from("/Users/r/farm/handover/loom-rust-tools/shared");
        Self {
            fixture: None,
            manifest: shared.join("drawing.jsonl"),
            strings: Some(shared.join("corpus/projection/strings")),
            locale_host: Some(shared.join("swift-sized")),
            dyld: Some(shared.join("lib6")),
            filter: None,
            priority_only: false,
            rest_only: false,
            seeds_priority: 200,
            seeds_other: 20,
            seed_start: 1,
            steps_per_seed: 120,
            jobs: 4,
            timing_ms: (!cfg!(debug_assertions)).then_some(100),
            check_quiet: true,
            memory_check: false,
            minimize: true,
            max_faults_per_page: 2,
            tsv_out: None,
            stop_on_first: false,
        }
    }
}

fn parse_args() -> Result<Config, String> {
    let mut cfg = Config::default();
    let args: Vec<String> = std::env::args().skip(1).collect();
    let mut i = 0;
    while i < args.len() {
        let next = |i: &mut usize| -> Result<String, String> {
            *i += 1;
            args.get(*i).cloned().ok_or_else(|| format!("missing value for {}", args[*i - 1]))
        };
        match args[i].as_str() {
            "--fixture" => cfg.fixture = Some(PathBuf::from(next(&mut i)?)),
            "--manifest" => cfg.manifest = PathBuf::from(next(&mut i)?),
            "--strings" => cfg.strings = Some(PathBuf::from(next(&mut i)?)),
            "--locale-host" => cfg.locale_host = Some(PathBuf::from(next(&mut i)?)),
            "--no-locale-host" => cfg.locale_host = None,
            "--dyld" => cfg.dyld = Some(PathBuf::from(next(&mut i)?)),
            "--page" => cfg.filter = Some(next(&mut i)?),
            "--priority-only" => cfg.priority_only = true,
            "--rest-only" => cfg.rest_only = true,
            "--seeds-priority" => cfg.seeds_priority = next(&mut i)?.parse().map_err(|_| "bad int")?,
            "--seeds-other" => cfg.seeds_other = next(&mut i)?.parse().map_err(|_| "bad int")?,
            "--seed" => {
                let s: u64 = next(&mut i)?.parse().map_err(|_| "bad seed")?;
                cfg.seed_start = s;
                cfg.seeds_priority = 1;
                cfg.seeds_other = 1;
            }
            "--seed-start" => cfg.seed_start = next(&mut i)?.parse().map_err(|_| "bad int")?,
            "--steps" => cfg.steps_per_seed = next(&mut i)?.parse().map_err(|_| "bad int")?,
            "--jobs" => cfg.jobs = next(&mut i)?.parse::<usize>().map_err(|_| "bad int")?.clamp(1, 6),
            "--timing-ms" => {
                let v: u64 = next(&mut i)?.parse().map_err(|_| "bad int")?;
                cfg.timing_ms = (v > 0).then_some(v);
            }
            "--no-quiet" => cfg.check_quiet = false,
            "--memory-check" => cfg.memory_check = true,
            "--no-minimize" => cfg.minimize = false,
            "--max-faults-per-page" => {
                cfg.max_faults_per_page = next(&mut i)?.parse().map_err(|_| "bad int")?;
            }
            "--tsv" => cfg.tsv_out = Some(PathBuf::from(next(&mut i)?)),
            "--stop-on-first" => cfg.stop_on_first = true,
            other => return Err(format!("unknown argument {other}")),
        }
        i += 1;
    }
    if cfg.memory_check {
        cfg.jobs = 1;
    }
    Ok(cfg)
}

fn run_page(
    entry: &ManifestEntry,
    shared: &SharedResources,
    cfg: &Config,
) -> (usize, usize, Vec<(u64, Fault, String)>) {
    let page: LoadedPage = match load_page(&entry.bundle_dir, entry.proj_dir.as_deref()) {
        Ok(p) => p,
        Err(e) => {
            return (
                0,
                0,
                vec![(
                    0,
                    Fault {
                        kind: "load",
                        step_index: 0,
                        message: e,
                        location: String::new(),
                    },
                    String::new(),
                )],
            );
        }
    };
    let seeds = if entry.priority {
        cfg.seeds_priority
    } else {
        cfg.seeds_other
    };
    let opts = RunOptions {
        check_timing_ms: cfg.timing_ms,
        check_quiet: cfg.check_quiet,
    };
    let mut ran_seeds = 0usize;
    let mut ran_steps = 0usize;
    let mut faults = Vec::new();
    let mut seen_signatures = std::collections::HashSet::new();

    if cfg.memory_check {
        if let Err(f) = check_memory_growth(&page, shared, cfg.seed_start) {
            faults.push((cfg.seed_start, f, "memory-200x5".into()));
        }
        ran_steps += 1000;
    }

    for offset in 0..seeds {
        let seed = cfg.seed_start + offset;
        let (scenario_idx, actions) = generate_actions(&page, seed, cfg.steps_per_seed);
        ran_seeds += 1;
        ran_steps += actions.len();
        if let Err(fault) = run_sequence(&page, shared, scenario_idx, &actions, &opts) {
            let sig = format!("{}:{}", fault.kind, fault.location);
            let is_new = seen_signatures.insert(sig);
            let (min_steps_str, final_fault) = if cfg.minimize && is_new {
                let (min_actions, mf) =
                    minimize_sequence(&page, shared, scenario_idx, &actions, &opts, fault.kind);
                (
                    format!("sc={scenario_idx} | {}", format_actions(&min_actions)),
                    mf.unwrap_or(fault),
                )
            } else {
                (
                    format!(
                        "sc={scenario_idx} | {}",
                        format_actions(&actions[..fault.step_index.min(actions.len())])
                    ),
                    fault,
                )
            };
            faults.push((seed, final_fault, min_steps_str));
            if faults.len() >= cfg.max_faults_per_page {
                break;
            }
        }
    }
    (ran_seeds, ran_steps, faults)
}

fn main() -> ExitCode {
    install_panic_hook();
    let cfg = match parse_args() {
        Ok(c) => Arc::new(c),
        Err(e) => {
            eprintln!("error: {e}");
            return ExitCode::FAILURE;
        }
    };
    if let Some(dir) = &cfg.fixture {
        if let Err(error) = fixture::write(dir, cfg.seed_start, cfg.steps_per_seed) {
            eprintln!("{}: {error}", dir.display());
            return ExitCode::FAILURE;
        }
        return ExitCode::SUCCESS;
    }
    let entries = match load_manifest(
        &cfg.manifest,
        cfg.filter.as_deref(),
        cfg.priority_only,
        cfg.rest_only,
    ) {
        Ok(e) => e,
        Err(e) => {
            eprintln!("manifest error: {e}");
            return ExitCode::FAILURE;
        }
    };
    let shared = match SharedResources::load(
        cfg.strings.as_deref(),
        cfg.locale_host.clone().filter(|p| p.exists()),
        cfg.dyld.clone().filter(|p| p.exists()),
    ) {
        Ok(s) => Arc::new(s),
        Err(e) => {
            eprintln!("resources error: {e}");
            return ExitCode::FAILURE;
        }
    };
    let mode = if cfg!(debug_assertions) {
        "debug+overflow"
    } else {
        "release"
    };
    eprintln!(
        "loom-runtime-random ({mode}): {} pages, jobs={}, seeds={}/{}, steps={}, timing={:?}ms, quiet={}, mem={}",
        entries.len(),
        cfg.jobs,
        cfg.seeds_priority,
        cfg.seeds_other,
        cfg.steps_per_seed,
        cfg.timing_ms,
        cfg.check_quiet,
        cfg.memory_check
    );

    let started = Instant::now();
    let next_idx = Arc::new(AtomicUsize::new(0));
    let done_pages = Arc::new(AtomicUsize::new(0));
    let total_seeds = Arc::new(AtomicUsize::new(0));
    let total_steps = Arc::new(AtomicUsize::new(0));
    let total_faults = Arc::new(AtomicUsize::new(0));
    let stop_flag = Arc::new(std::sync::atomic::AtomicBool::new(false));
    let tsv_lock = Arc::new(Mutex::new(()));
    let fault_by_kind = Arc::new(Mutex::new(BTreeMap::<String, usize>::new()));
    let entries = Arc::new(entries);

    if let Some(ref path) = cfg.tsv_out
        && !path.exists()
        && let Ok(mut file) = OpenOptions::new().create(true).write(true).open(path)
    {
        let _ = writeln!(file, "page\tseed\tsteps\twhat\tfile_and_line");
    }

    let mut handles = Vec::new();
    for _ in 0..cfg.jobs {
        let cfg = cfg.clone();
        let entries = entries.clone();
        let shared = shared.clone();
        let next_idx = next_idx.clone();
        let done_pages = done_pages.clone();
        let total_seeds = total_seeds.clone();
        let total_steps = total_steps.clone();
        let total_faults = total_faults.clone();
        let stop_flag = stop_flag.clone();
        let tsv_lock = tsv_lock.clone();
        let fault_by_kind = fault_by_kind.clone();
        handles.push(std::thread::spawn(move || {
            loop {
                if stop_flag.load(Ordering::Relaxed) {
                    break;
                }
                let idx = next_idx.fetch_add(1, Ordering::Relaxed);
                let Some(entry) = entries.get(idx) else {
                    break;
                };
                let (seeds, steps, faults) = run_page(entry, &shared, &cfg);
                total_seeds.fetch_add(seeds, Ordering::Relaxed);
                total_steps.fetch_add(steps, Ordering::Relaxed);
                let done = done_pages.fetch_add(1, Ordering::Relaxed) + 1;
                if !faults.is_empty() {
                    total_faults.fetch_add(faults.len(), Ordering::Relaxed);
                    let _g = tsv_lock.lock().unwrap();
                    for (seed, f, steps_str) in &faults {
                        *fault_by_kind
                            .lock()
                            .unwrap()
                            .entry(f.kind.to_owned())
                            .or_insert(0) += 1;
                        let clean_msg = f.message.replace(['\t', '\n', '\r'], " ");
                        let clean_steps = steps_str.replace(['\t', '\n', '\r'], " ");
                        println!(
                            "FAULT\t{}\tseed={}\tkind={}\tloc={}\tmsg={}\tsteps={}",
                            entry.page_name, seed, f.kind, f.location, clean_msg, clean_steps
                        );
                        if let Some(ref tsv_path) = cfg.tsv_out
                            && let Ok(mut file) = OpenOptions::new().create(true).append(true).open(tsv_path)
                        {
                            let _ = writeln!(
                                file,
                                "{}\t{}\t{}\t{}: {}\t{}",
                                entry.page_name, seed, clean_steps, f.kind, clean_msg, f.location
                            );
                        }
                    }
                    if cfg.stop_on_first {
                        stop_flag.store(true, Ordering::Relaxed);
                    }
                }
                if done.is_multiple_of(25) || done == entries.len() {
                    eprintln!(
                        "progress: {done}/{} pages, {} seeds, {} steps, {} faults ({:.1}s)",
                        entries.len(),
                        total_seeds.load(Ordering::Relaxed),
                        total_steps.load(Ordering::Relaxed),
                        total_faults.load(Ordering::Relaxed),
                        started.elapsed().as_secs_f64()
                    );
                }
            }
        }));
    }
    for h in handles {
        let _ = h.join();
    }
    let faults = total_faults.load(Ordering::Relaxed);
    let kinds = fault_by_kind.lock().unwrap();
    eprintln!(
        "DONE ({mode}): pages={}/{}, seeds={}, steps={}, faults={}, elapsed={:.1}s, kinds={:?}",
        done_pages.load(Ordering::Relaxed),
        entries.len(),
        total_seeds.load(Ordering::Relaxed),
        total_steps.load(Ordering::Relaxed),
        faults,
        started.elapsed().as_secs_f64(),
        *kinds
    );
    ExitCode::from(u8::from(faults > 0))
}
