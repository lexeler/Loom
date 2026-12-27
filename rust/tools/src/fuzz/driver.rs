
use super::{Target, input};
use std::fs;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

#[derive(Debug, Clone)]
pub struct Failure {
    pub target: Target,
    pub seed: u64,
    pub iteration: i64,
    pub kind: String,
    pub input: Option<PathBuf>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Outcome {
    pub last: i64,
    pub finished: bool,
    pub failure: Option<String>,
}

pub fn child(target: Target, seed: u64, start: i64, count: i64) {
    let stdout = std::io::stdout();
    for i in start..start.saturating_add(count) {
        let mut out = stdout.lock();
        let _ = out.write_all(format!("{i}\n").as_bytes());
        let _ = out.flush();
        drop(out);
        super::run_case(target, seed, i);
    }
    let mut out = stdout.lock();
    let _ = out.write_all(b"done\n");
    let _ = out.flush();
}

#[allow(clippy::too_many_arguments)]
pub fn run(
    executable: &Path,
    extra_arguments: &[String],
    targets: &[Target],
    seconds: f64,
    seed: u64,
    out: &Path,
    case_timeout: f64,
    batch: i64,
    log: &mut dyn FnMut(&str),
) -> Vec<Failure> {
    let _ = fs::create_dir_all(out);
    let mut failures: Vec<Failure> = Vec::new();
    let share = seconds / targets.len().max(1) as f64;
    for &target in targets {
        let end = Instant::now() + Duration::from_secs_f64(share);
        let effective = match target {
            Target::ModelPayload => batch.max(5000),
            Target::Gltf => batch.max(1000),
            _ => batch,
        };
        let mut next: i64 = 0;
        let mut cases: i64 = 0;
        while Instant::now() < end {
            let mut arguments =
                vec!["fuzz-run".to_string(), target.name().to_string(), seed.to_string(), next.to_string(), effective.to_string()];
            arguments.extend(extra_arguments.iter().cloned());
            let outcome = spawn(executable, &arguments, case_timeout, end);
            if outcome.failure.as_deref() == Some("spawn") {
                failures.push(Failure { target, seed, iteration: next, kind: "spawn".into(), input: None });
                log(&format!("SPAWN {}: could not start {}", target.name(), executable.display()));
                return failures;
            }
            cases += (outcome.last - next + 1).max(0);
            if let Some(kind) = outcome.failure {
                let iteration = next.max(outcome.last);
                let input = save(target, seed, iteration, &kind, out);
                let saved = input.as_ref().map(|path| format!(" -> {}", path.display())).unwrap_or_default();
                log(&format!("{} {} seed {seed} iteration {iteration}{saved}", kind.to_uppercase(), target.name()));
                failures.push(Failure { target, seed, iteration, kind, input });
                next = iteration + 1;
            } else if outcome.finished {
                next += effective;
            } else {
                next = outcome.last + 1;
            }
        }
        let count = failures.iter().filter(|failure| failure.target == target).count();
        log(&format!("{}: {cases} cases, {count} failures", target.name()));
    }
    failures
}

struct Progress {
    last: i64,
    finished: bool,
    at: Instant,
}

fn record(line: &str, progress: &mut Progress) {
    let line = line.strip_suffix('\r').unwrap_or(line);
    if line == "done" {
        progress.finished = true;
    } else if let Ok(i) = line.parse::<i64>() {
        progress.last = i;
    }
}

pub fn spawn(executable: &Path, arguments: &[String], case_timeout: f64, until: Instant) -> Outcome {
    let start = arguments.get(3).and_then(|text| text.parse::<i64>().ok()).unwrap_or(0);
    let mut spawned = Err(std::io::Error::other("not started"));
    for _ in 0..50 {
        spawned = Command::new(executable).args(arguments).stdout(Stdio::piped()).stderr(Stdio::null()).spawn();
        if spawned.as_ref().is_err_and(|error| error.raw_os_error() != Some(26)) || spawned.is_ok() {
            break;
        }
        thread::sleep(Duration::from_millis(20));
    }
    let Ok(mut process) = spawned else {
        return Outcome { last: start - 1, finished: false, failure: Some("spawn".into()) };
    };
    let state = Arc::new(Mutex::new(Progress { last: start - 1, finished: false, at: Instant::now() }));
    let mut pipe = process.stdout.take().expect("the child's output is piped");
    let shared = Arc::clone(&state);
    let reader = thread::spawn(move || {
        let mut buffer: Vec<u8> = Vec::new();
        let mut chunk = [0u8; 4096];
        loop {
            let read = match pipe.read(&mut chunk) {
                Ok(0) | Err(_) => break,
                Ok(n) => n,
            };
            let mut progress = shared.lock().expect("the progress lock");
            buffer.extend_from_slice(&chunk[..read]);
            while let Some(newline) = buffer.iter().position(|&b| b == b'\n') {
                let text = String::from_utf8_lossy(&buffer[..newline]).into_owned();
                buffer.drain(..=newline);
                record(&text, &mut progress);
                progress.at = Instant::now();
            }
        }
        if !buffer.is_empty() {
            let mut progress = shared.lock().expect("the progress lock");
            for part in String::from_utf8_lossy(&buffer).split('\n').filter(|part| !part.is_empty()) {
                record(part, &mut progress);
            }
        }
    });
    let (mut hung, mut stopped) = (false, false);
    let status = loop {
        match process.try_wait() {
            Ok(Some(status)) => break Some(status),
            Ok(None) => {}
            Err(_) => break None,
        }
        thread::sleep(Duration::from_millis(20));
        let quiet = state.lock().expect("the progress lock").at.elapsed().as_secs_f64();
        if quiet > case_timeout {
            hung = true;
            let _ = process.kill();
            break process.wait().ok();
        }
        if Instant::now() > until + Duration::from_secs_f64(case_timeout) {
            stopped = true;
            let _ = process.kill();
            break process.wait().ok();
        }
    };
    let _ = reader.join();
    let progress = state.lock().expect("the progress lock");
    let clean = status.is_some_and(|status| status.success());
    let failure = if hung {
        Some("hang".to_string())
    } else if stopped || (progress.finished && clean) {
        None
    } else {
        Some("crash".to_string())
    };
    Outcome { last: progress.last, finished: progress.finished, failure }
}

pub fn save(target: Target, seed: u64, iteration: i64, kind: &str, out: &Path) -> Option<PathBuf> {
    let bytes = input(target, seed, iteration)?;
    let path = out.join(format!("{kind}-{}-{seed}-{iteration}.{}", target.name(), target.extension()));
    fs::write(&path, bytes).ok().map(|_| path)
}
