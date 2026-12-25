#!/bin/sh
set -eu
root=$(cd "$(dirname "$0")/../.." && pwd)
bench=$root/Benchmarks/LoomCheckBench
swift build -c release --package-path "$bench" >&2
binary=$(swift build -c release --package-path "$bench" --show-bin-path)/loom-check-bench
cd "$root"
set -- Tests/Fixtures/demos/games/mossling.loom Sources/LoomLayoutPlans/Plans/ChromeLayout.loom \
    Sources/LoomCompiler/Docs/recipes/chat.recipe.loom Sources/LoomLayoutPlans/Plans/ModalLayout.loom \
    Sources/LoomCompiler/Docs/recipes/profile.recipe.loom Sources/LoomLayoutPlans/Plans/SplitLayout.loom \
    Tests/Fixtures/window-transition.loom Sources/LoomCompiler/Docs/recipes/media.recipe.loom \
    Tests/Fixtures/demos/showcase.loom Tests/Fixtures/demos/games/pebblemill.loom
out=$(mktemp)
ulimit -n 1024
for mode in compile check; do
    valgrind --tool=callgrind --callgrind-out-file="$out" "$binary" $mode "$@" >/dev/null 2>&1
    echo "$mode $(awk '/^summary:/ { print $2 }' "$out") instructions"
done
rm -f "$out"
