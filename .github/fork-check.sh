set -o pipefail
f='UserPrelude|Override|ModuleOverride'
if [ "$RUNNER_OS" = Windows ]; then export MSYS2_ARG_CONV_EXCL=/STACK; x="-Xlinker /STACK:8388608"; fi
swift build --build-tests --disable-index-store ${x:-} > b.log 2>&1 || { grep -E 'error' b.log | sort -u | head -40; exit 1; }
swift test --skip-build --disable-index-store ${x:-} --filter "$f" > t.log 2>&1; code=$?
grep -E "error:|failed" t.log | head -60
grep -E "Executed [0-9]+ tests" t.log | tail -2
exit $code
