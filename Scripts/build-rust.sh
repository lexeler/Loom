#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
if [ "${1:-}" = "--check" ]; then
    stamp="${2:-}"
    [ -z "$stamp" ] || rm -f "$stamp"
    folder="${LOOM_RUST_LIBRARY:-$root/rust/target/release}"
    library="$folder/libloom_bridge.a"
    for other in "$folder/libloom_bridge.dylib" "$folder/libloom_bridge.so"; do
        if [ ! -f "$library" ] && [ -f "$other" ]; then library="$other"; fi
    done
    [ -f "$library" ] || { echo "The Rust library $library is missing: run \`bash Scripts/build-rust.sh\` once, then build again." >&2; exit 1; }
    changed=""
    if [ -f "$folder/libloom_bridge.d" ]; then
        while IFS= read -r file; do
            if [ "$file" -nt "$library" ]; then changed="$file"; break; fi
        done < <(sed -e 's/^.*\.[a-z]*: //' -e 's/\\ /|/g' "$folder/libloom_bridge.d" | tr ' ' '\n' | tr '|' ' ')
    fi
    [ -z "$changed" ] || { echo "The Rust library is older than ${changed#"$root"/}: run \`bash Scripts/build-rust.sh\`, then build again." >&2; exit 1; }
    [ -z "$stamp" ] || : > "$stamp"
    exit 0
fi
cd "$root/rust"
command -v cargo > /dev/null || { echo "cargo is not in the PATH: install Rust (https://rustup.rs) and run this script again." >&2; exit 1; }
if [ "$#" -eq 0 ]; then
    cargo build --release --locked -p loom-bridge --features language-server
else
    for target in "$@"; do cargo build --release --locked -p loom-bridge --features language-server --target "$target"; done
fi
