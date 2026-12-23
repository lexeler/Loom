set -euo pipefail
cd Devkit/gpui
rustup show active-toolchain || true
cargo test --locked --features capture desktop::text 2>&1 | tail -80
cargo test --locked --features capture desktop:: 2>&1 | tail -60
