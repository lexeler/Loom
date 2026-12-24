# os: windows-latest
# commit: 9c61d75b188f1a7c2558306df7141d940fa8320b
# LoomTests on Windows: first the tests of the JSON reader, then all of them. What fails is printed as annotations.
set -uo pipefail
cat > note.py <<'PY'
import re, sys
title, log = sys.argv[1], sys.argv[2]
text = open(log, encoding="utf-8", errors="replace").read()
errors = [m.group(0) for m in re.finditer(r"[^\\/\n]+\.swift:\d+(?::\d+)?: error: .*", text)]
failed = sorted(set(re.findall(r"Test Case '([\w.]+)' failed", text)))
started, ended = re.findall(r"Test Case '([\w.]+)' started", text), set(re.findall(r"Test Case '([\w.]+)' (?:passed|failed|skipped)", text))
opened = [t for t in started if t not in ended]
totals = re.findall(r"Executed \d+ tests?, with .*", text)
other = [l for l in text.splitlines() if re.search(r"Fatal error|exited with|unexpected signal|Exception Code|error: ", l) and ".swift:" not in l]
def say(kind, name, lines):
    body = "\n".join(l[:300] for l in lines)[:3500].replace("%", "%25").replace("\r", "").replace("\n", "%0A")
    print(f"::{kind} title={name}::{body}", flush=True)
bad = bool(errors or failed or opened or other or not totals and "build" not in title)
say("error" if bad else "notice", title, [totals[-1] if totals else "no totals", f"failed {len(failed)}: " + ", ".join(failed), "not ended: " + ", ".join(opened[:5])])
if errors or other: say("error", title + ", first errors", errors[:12] + other[:8])
if bad: say("error", title + ", last lines", text.splitlines()[-12:])
sys.exit(bad)
PY
printf '\npackage.targets.removeAll { $0.name.hasSuffix("Tests") && $0.name != "LoomTests" }\n' >> Package.swift
export MSYS2_ARG_CONV_EXCL=/STACK:
flags=(-Xlinker /STACK:8388608)
if ! swift build --build-tests "${flags[@]}" > build.log 2>&1; then python3 -X utf8 note.py "The build" build.log; exit 1; fi
tail -1 build.log
red=0
swift test --skip-build "${flags[@]}" --filter 'LoomTests\.(JSON|FlatJSON|DataParsing|RuntimeParser|Record)' > narrow.log 2>&1
grep -E "JSONReaderRandomTests.*(passed|failed)|Executed" narrow.log
python3 -X utf8 note.py "Tests of the JSON reader" narrow.log || red=1
swift test --skip-build "${flags[@]}" > full.log 2>&1
grep -E "error:|' failed|Executed [0-9]{4}" full.log | head -60
python3 -X utf8 note.py "All LoomTests" full.log || red=1
exit $red
