#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
if [ "${1:-}" = "--check" ]; then
    stamp="${2:-}"
    [ -z "$stamp" ] || rm -f "$stamp"
    library="${LOOM_RUST_LIBRARY:-$root/rust/target/release}/libloom_bridge.a"
    [ -f "$library" ] || { echo "The Rust library $library is missing: run \`bash Scripts/build-rust.sh\` once, then build again." >&2; exit 1; }
    changed="$(find "$root/rust" -path "$root/rust/target" -prune -o \( -name '*.rs' -o -name Cargo.toml -o -name Cargo.lock \) -newer "$library" -print | sed -n 1p)"
    [ -z "$changed" ] || { echo "The Rust library is older than ${changed#"$root"/}: run \`bash Scripts/build-rust.sh\`, then build again." >&2; exit 1; }
    [ -z "$stamp" ] || : > "$stamp"
    exit 0
fi
cd "$root/rust"
command -v cargo > /dev/null || { echo "cargo is not in the PATH: install Rust (https://rustup.rs) and run this script again." >&2; exit 1; }
if [ "$#" -eq 0 ]; then
    cargo build --release --locked -p loom-bridge
    touch target/release/libloom_bridge.a
else
    for target in "$@"; do
        cargo build --release --locked -p loom-bridge --target "$target"
        touch "target/$target/release/libloom_bridge.a"
    done
fi
