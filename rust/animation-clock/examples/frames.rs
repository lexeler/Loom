use loom_animation_clock::{Change, Kind, LayerState, Output, Preset, Property, Timeline, Timing};
use std::time::Instant;

fn peak_kilobytes() -> u64 {
    let status = std::fs::read_to_string("/proc/self/status").unwrap_or_default();
    let line = status.lines().find(|line| line.starts_with("VmHWM"));
    line.and_then(|line| line.split_whitespace().nth(1)?.parse().ok()).unwrap_or(0)
}

fn main() {
    let tracks: usize = std::env::args().nth(1).and_then(|count| count.parse().ok()).unwrap_or(10);
    let frames = (4_000_000 / tracks.max(1) / 4).clamp(400, 50_000);
    let mut timeline = Timeline::new();
    let mut out = Output::default();
    let layers: Vec<_> = (0..tracks.max(1)).map(|_| timeline.make_layer(LayerState::default())).collect();
    let slow = Timing::new(Kind::Timing(Preset::Linear), 1e9, 0.0);
    let change = |layer, property, destination| Change { layer, property, destination, timing: Some(slow), frames: None, token: None };
    let changes: Vec<_> = layers.iter().take(tracks).map(|&layer| change(layer, Property::PositionX, 100.0)).collect();
    timeline.commit(0.0, &changes, &mut out);
    let mut advance = f64::INFINITY;
    for round in 0..5 {
        let base = (round * frames) as f64;
        let start = Instant::now();
        for frame in 1..=frames {
            out.clear();
            timeline.advance((base + frame as f64) / 120.0, &mut out);
        }
        advance = advance.min(start.elapsed().as_secs_f64() / frames as f64 * 1e9);
    }
    let start = Instant::now();
    for frame in 1..=frames / 2 {
        out.clear();
        let opacity = if frame % 2 == 0 { 0.25 } else { 0.75 };
        timeline.commit(1e6 + frame as f64 / 120.0, &[change(layers[0], Property::Opacity, opacity)], &mut out);
    }
    let commit = start.elapsed().as_secs_f64() / (frames / 2) as f64 * 1e9;
    println!("tracks {tracks:5}  advance {advance:9.0} ns  commit-one {commit:9.0} ns  peak {:6} kB", peak_kilobytes());
}
