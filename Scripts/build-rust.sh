#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../rust"
command -v cargo > /dev/null || { echo "cargo is not in the PATH: install Rust (https://rustup.rs) and run this script again." >&2; exit 1; }
if [ "$#" -eq 0 ]; then
    cargo build --release --locked -p loom-bridge
else
    for target in "$@"; do cargo build --release --locked -p loom-bridge --target "$target"; done
fi
