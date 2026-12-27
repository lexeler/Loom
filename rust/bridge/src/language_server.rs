#![forbid(unsafe_code)]

use loom_tools::lsp::launch::Launch;

pub(crate) fn run(_: u64, launch: &[u8], output: &mut [u8]) -> bool {
    let (Some(launch), [code]) = (Launch::read(launch), output) else {
        return false;
    };
    *code = launch.run();
    true
}
