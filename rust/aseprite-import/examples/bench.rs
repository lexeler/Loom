use loom_aseprite_import::{Layout, parse};
use std::hint::black_box;
use std::time::Instant;

fn peak_megabytes() -> f64 {
    let text = std::fs::read_to_string("/proc/self/status").unwrap_or_default();
    text.lines()
        .find_map(|line| line.strip_prefix("VmHWM:"))
        .and_then(|rest| rest.split_whitespace().next()?.parse::<f64>().ok())
        .map_or(0.0, |kilobytes| kilobytes / 1024.0)
}

fn faults() -> u64 {
    let text = std::fs::read_to_string("/proc/self/stat").unwrap_or_default();
    text.rsplit_once(')')
        .and_then(|(_, rest)| rest.split_whitespace().nth(7)?.parse().ok())
        .unwrap_or(0)
}

fn parse_only(bytes: &[u8]) -> Result<(), String> {
    black_box(parse(bytes)?);
    Ok(())
}

fn run_stage(stage: &str, document: &loom_aseprite_import::Document<'_>) -> Result<(), String> {
    match stage {
        "compose" => document.compose_frames(|index, canvas| {
            black_box((index, canvas));
        }),
        _ => {
            black_box(document.make_sprite_sheet("bench", Layout::default())?);
            Ok(())
        }
    }
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut arguments = std::env::args().skip(1);
    let path = arguments.next().ok_or("file")?;
    let runs: usize = arguments.next().ok_or("runs")?.parse()?;
    let stage = arguments.next().ok_or("stage")?;
    let bytes = std::fs::read(&path)?;
    let mut times = Vec::with_capacity(runs);
    let before = faults();
    let document = parse(&bytes)?;
    for _ in 0..runs {
        let start = Instant::now();
        if stage == "parse" {
            parse_only(black_box(&bytes))?;
        } else {
            run_stage(&stage, black_box(&document))?;
        }
        times.push(start.elapsed().as_secs_f64());
    }
    let each = (faults() - before) / runs as u64;
    times.sort_by(f64::total_cmp);
    println!(
        "runs {runs} | median {:.4} ms | best {:.4} ms | worst {:.4} ms | peak {:.1} MB | faults {each}",
        times[runs / 2] * 1000.0,
        times[0] * 1000.0,
        times[runs - 1] * 1000.0,
        peak_megabytes()
    );
    Ok(())
}
