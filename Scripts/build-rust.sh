#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../rust"
cargo build --release --locked -p loom-bridge "$@"
