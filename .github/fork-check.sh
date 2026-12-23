cd Devkit/gpui
export RUST_BACKTRACE=0
cargo test --locked --features capture --no-run 2>&1 | tail -2
cargo test --locked --features capture desktop::backdrop 2>&1 | grep -v "^test .*ok$" | cut -c1-400 | head -40
echo ==== single thread
cargo test --locked --features capture desktop:: -- --test-threads=1 2>&1 | grep -E "FAILED|panicked|test result|abort|exit code" | cut -c1-400 | head -40
