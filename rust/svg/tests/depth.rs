use loom_svg::{Limits, compile};

#[test]
fn the_deepest_document_is_read_on_a_small_stack() {
    let open = "<g>".repeat(55);
    let close = "</g>".repeat(55);
    let groups: String = (0..7)
        .map(|n| {
            format!(
                r##"<g id="u{n}">{open}<g filter="blur(1)" mask="url(#m)" opacity=".9"><use href="#u{}"/></g>{close}</g>"##,
                n + 1
            )
        })
        .collect();
    let source = format!(
        r##"<svg viewBox="0 0 9 9"><defs><mask id="m">{open}<rect width="9" height="9" fill="white"/>{close}</mask>{groups}<rect id="u7" width="1" height="1"/></defs><use href="#u0"/></svg>"##
    );
    let reader = std::thread::Builder::new()
        .stack_size(std::env::var("KB").map_or(512, |v| v.parse().unwrap()) * 1024)
        .spawn(move || compile(&source, &Limits::APP).map(|done| done.vector.nodes.len()))
        .unwrap();
    assert!(reader.join().unwrap().unwrap() > 0);
}
