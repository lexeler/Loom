#!/bin/bash
cd /src; export CARGO_NET_OFFLINE=true
T() { local s=$(date +%s.%N); "$@"; local rc=$?; echo "   [$(awk -v a=$s -v b=$(date +%s.%N) 'BEGIN{printf "%.1f", b-a}') s, exit $rc]"; return 0; }
echo "== A build, nothing changed"; T bash -c 'swift build --product loomc 2>&1 | tail -n 4'
echo "== B build, nothing changed (again)"; T bash -c 'swift build --product loomc 2>&1 | tail -n 4'
echo "== C touch border.rs"; ls -la --time-style=full-iso rust/target/release/libloom_bridge.a | cut -c30-; sleep 1; touch rust/bridge/src/border.rs; T bash -c 'swift build --product loomc 2>&1 | tail -n 5'; ls -la --time-style=full-iso rust/target/release/libloom_bridge.a | cut -c30-
echo "== D verbose list of what ran in a no-change build"; T bash -c 'swift build --product loomc -v 2>&1 | grep -E "cargo|swiftc|swift-frontend|clang" | wc -l'
