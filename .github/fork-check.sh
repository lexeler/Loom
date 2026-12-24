set -o pipefail
perl -pi -e 's/CGColor\(srgbRed: 1, green: 1, blue: 1, alpha: 1\)/CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [1, 1, 1, 1])!/' Sources/LoomUI/MetalLens.swift; git diff --stat
swift build --build-tests 2>&1 | grep -E 'error|Build complete' | sort -u | tail -40
swift test --skip-build --filter 'UserPrelude|Override|ModuleOverride' > t.log 2>&1; code=$?
grep -E "error:|failed" t.log | tail -60
grep -E "^Test Case.*passed" t.log | sed -E 's/ \([0-9.]+ seconds\)\.//' | sort | awk '{print "CHECK passed", $4, $5}' > p.log
wc -l < p.log | sed 's/^/CHECK passed tests: /'
grep -E "Executed [0-9]+ tests" t.log | tail -2
exit $code
