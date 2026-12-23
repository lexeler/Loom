#!/usr/bin/env bash
# LoomDesktop tests on a GitHub machine: FIRST must pass on its own, then all of LoomDesktopTests in groups.
set -uo pipefail
FIRST=${FIRST:-LoomDesktopTests.MatchedGeometryTests}
cd Devkit/desktop
flags=()
case "$(uname -s)" in
    Darwin) name=libloom_gpui.dylib; link=(-- -C "link-arg=-Wl,-install_name,@rpath/$name")
        xcrun -f metal >/dev/null 2>&1 || xcodebuild -downloadComponent MetalToolchain ;;
    Linux) name=libloom_gpui.so; link=(-- -C "link-arg=-Wl,-soname,$name") ;;
    *) name=loom_gpui.dll; link=(); export MSYS2_ARG_CONV_EXCL=/STACK:; flags=(-Xlinker /STACK:8388608) ;;
esac
library=$(cd ../gpui && cargo rustc --release --locked --lib --crate-type cdylib --features capture \
    --message-format=json-render-diagnostics ${link[@]+"${link[@]}"} | python3 ../desktop/package-library.py "$name") || { echo "CHECK host library failed"; exit 1; }
if [[ "$name" == *.dll ]]; then
    library=$(cygpath -m "$library")
    cp "$library/loom_gpui.dll.lib" "$library/loom_gpui.lib"
    export PATH="$(cygpath -u "$library"):$PATH"
fi
export LOOM_HOST_LIBRARY="$library" LD_LIBRARY_PATH="$library"
swift build --build-tests ${flags[@]+"${flags[@]}"} > build.log 2>&1 || { grep -E "error|undefined" build.log | sort -u | head -40; tail -20 build.log; echo "CHECK build failed"; exit 1; }
status=0
check() {
    swift test --skip-build ${flags[@]+"${flags[@]}"} --filter "$1" > test.log 2>&1
    local code=$?
    grep -E "error:|Fatal|Executed" test.log | sort -u | tail -60
    [[ $code == 0 ]] || { status=1; tail -15 test.log; }
    echo "CHECK $1 exit $code: $(grep Executed test.log | tail -1)"
}
check "$FIRST"
for group in A-B C D-F G-K L-M N-P Q-R S T U-Z; do check "LoomDesktopTests\.[$group]"; done
exit $status
