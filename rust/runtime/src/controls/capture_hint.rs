//! The notice shown while a game holds the pointer (`LoomCaptureHintPlan`):
//! how long it stays and how it fades.

pub const MINIMUM_WIDTH: f64 = 40.;
pub const VISIBLE_DURATION: f64 = 2.5;
pub const FADE_IN: f64 = 0.15;
pub const FADE_OUT: f64 = 0.3;

pub fn can_show(text: Option<&str>, width: f64) -> bool {
    text.is_some_and(|text| !text.is_empty()) && width > MINIMUM_WIDTH
}

pub fn opacity(elapsed: f64) -> f64 {
    (elapsed / FADE_IN).min(1.).min(1. - (elapsed - VISIBLE_DURATION) / FADE_OUT).max(0.)
}

pub fn is_visible(elapsed: f64) -> bool {
    elapsed <= FADE_IN || opacity(elapsed) > 0.
}

pub fn next_frame_delay(elapsed: f64) -> f64 {
    if opacity(elapsed) < 1. || elapsed >= VISIBLE_DURATION { 1. / 60. } else { VISIBLE_DURATION - elapsed }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_notice_fades_in_waits_and_leaves() {
        assert_eq!(next_frame_delay(0.1), 1. / 60.);
        assert!((next_frame_delay(1.) - 1.5).abs() < 0.001);
        assert_eq!(next_frame_delay(2.6), 1. / 60.);
        assert!(is_visible(0.1) && is_visible(2.6));
        assert!(!is_visible(2.9));
        assert_eq!(opacity(0.075), 0.5);
        assert_eq!(opacity(1.), 1.);
        assert!(can_show(Some("Esc"), 41.) && !can_show(Some("Esc"), 40.) && !can_show(Some(""), 200.) && !can_show(None, 200.));
    }
}
