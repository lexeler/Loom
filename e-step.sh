#!/bin/bash
cd /src; export CARGO_NET_OFFLINE=true
T() { local s=$(date +%s.%N); "$@"; local rc=$?; echo "   [$(awk -v a=$s -v b=$(date +%s.%N) 'BEGIN{printf "%.1f", b-a}') s, exit $rc]"; return 0; }
ls rust/target/release/libloom_bridge.a 2>&1 | tail -n 1
echo "== 1 fresh: swift build --product loomc"; T bash -c 'swift build --product loomc 2>&1 | grep -E "cargo|error|Compiling loom|Build complete|Finished" | head -n 6'
ls -la rust/target/release/libloom_bridge.a; nm rust/target/release/libloom_bridge.a | grep -c " T loom_physics"
echo "== 2 build again, nothing changed"; T bash -c 'swift build --product loomc 2>&1 | tail -n 2'
echo "== 3 only the step: cargo with nothing to do"; T bash -c 'cargo build --release --locked --manifest-path rust/Cargo.toml -p loom-bridge 2>&1 | tail -n 1'
echo "== 4 one .rs file changed"; sleep 1; touch rust/bridge/src/border.rs; T bash -c 'swift build --product loomc 2>&1 | grep -E "cargo|Compiling loom|Build complete|error" | head -n 5'
echo "== 5 cargo not in PATH"; T bash -c 'PATH=/usr/bin:/bin swift build --product loomc 2>&1 | grep -E "error|cargo" | head -n 4'
echo "== 6 two builds at once, own scratch folders"; T bash -c '(swift build --product loomc --scratch-path /tmp/s1 2>&1 | tail -n 1) & (swift build --product loomc --scratch-path /tmp/s2 2>&1 | tail -n 1) & wait'
echo "== 7 swift test --filter LoomBridgeTests"; T bash -c 'swift test --filter LoomBridgeTests 2>&1 | grep -E "Executed|error" | tail -n 3'
