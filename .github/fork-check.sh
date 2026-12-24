# os: windows-latest
# commit: 8b1d8e53643e4e037305a2d05cebc2c604984b97
# Tests of Loom on machines of GitHub. Copy to out/ci/Loom-<branch>.sh and change only the commit and the settings below.
#   PARTS   "root" (the Loom package), "desktop" (Devkit/desktop with its Rust library), or both, in the order to run
#   FILTER  a regular expression for Module.Class/test, for example 'LoomDesktopTests\.(PageTests|CardTests)/'
#   MINUTES when to stop and report what is known so far. The job is cancelled after 60 minutes, and then nothing is known.
#           On Windows both parts don't fit: run "desktop" and "root" from two branches.
# The first ten new failures are annotations of the job, which can be read without a login as soon as the job ends:
#   https://api.github.com/repos/<owner>/Loom/commits/<commit>/check-runs, then /check-runs/<id>/annotations
# Only failures that are not in KNOWN make the run red. A failed test runs a second time alone: if it passes then, it is listed as unstable.
PARTS="root"
FILTER='.'
MINUTES=50
KNOWN='
'
set -uo pipefail
export PARTS FILTER KNOWN MINUTES ROOT=$PWD OUT=${RUNNER_TEMP:-/tmp}/ci-loom
mkdir -p "$OUT"
case "$(uname -s)" in
Darwin) export SYSTEM=macos ;;
Linux) export SYSTEM=linux ;;
*) export SYSTEM=windows ;;
esac
case $SYSTEM in
macos)
    sudo xcode-select --switch /Applications/Xcode_26.2.app
    case $PARTS in *desktop*) xcrun -f metal > /dev/null 2>&1 || xcodebuild -downloadComponent MetalToolchain > "$OUT/metal.log" 2>&1 ;; esac
    ;;
linux)
    sudo apt-get update -qq
    sudo apt-get install -y -qq libasound2-dev libfontconfig-dev libwayland-dev libx11-xcb-dev libxcb-randr0-dev libxcb-xfixes0-dev libxkbcommon-dev libxkbcommon-x11-dev mesa-vulkan-drivers pkg-config xvfb > "$OUT/apt.log" 2>&1
    ;;
esac
swift --version 2>&1 | head -1

library() {
    local name link=()
    case $SYSTEM in
    macos) name=libloom_gpui.dylib link=(-- -C "link-arg=-Wl,-install_name,@rpath/libloom_gpui.dylib") ;;
    linux) name=libloom_gpui.so link=(-- -C "link-arg=-Wl,-soname,libloom_gpui.so") ;;
    windows) name=loom_gpui.dll ;;
    esac
    cd "$ROOT/Devkit/gpui" || return 1
    LOOM_HOST_LIBRARY=$(CARGO_PROFILE_RELEASE_LTO=off cargo rustc --release --locked --lib --crate-type cdylib --features capture --message-format=json-render-diagnostics ${link[@]+"${link[@]}"} 2> "$OUT/rust.log" | python3 ../desktop/package-library.py "$name") || return 1
    if [ $SYSTEM = windows ]; then
        LOOM_HOST_LIBRARY=$(cygpath -m "$LOOM_HOST_LIBRARY")
        cp "$LOOM_HOST_LIBRARY/loom_gpui.dll.lib" "$LOOM_HOST_LIBRARY/loom_gpui.lib"
        PATH="$(cygpath -u "$LOOM_HOST_LIBRARY"):$(cygpath -u "${FFMPEG_BIN:-C:/}"):$PATH"
    fi
    export LOOM_HOST_LIBRARY PATH
    cd "$ROOT" || return 1
}
case $PARTS in
*desktop*)
    echo "=== Rust library ($SECONDS s)"
    library || { tail -40 "$OUT/rust.log"; echo "::error title=$SYSTEM: the Rust library doesn't build::$(grep -m1 -E '^error' "$OUT/rust.log" | head -c 300)"; exit 1; }
    ;;
esac

cat > "$OUT/run.py" <<'PY'
import collections, os, queue, re, signal, subprocess, sys, threading, time

ROOT, OUT, SYSTEM = (os.environ[k] for k in ("ROOT", "OUT", "SYSTEM"))
WANTED = re.compile(os.environ["FILTER"])
KNOWN = {line.split()[1] for line in os.environ["KNOWN"].splitlines() if len(line.split()) > 1 and line.split()[0] == SYSTEM}
if SYSTEM == "windows":
    ROOT = subprocess.check_output(["cygpath", "-m", ROOT], text=True).strip()
    OUT = subprocess.check_output(["cygpath", "-m", OUT], text=True).strip()
LIMIT = {"windows": 20000, "linux": 90000, "macos": 300000}[SYSTEM]
FLAGS = {"windows": ["-Xlinker", "/STACK:8388608"], "linux": [], "macos": ["-Xswiftc", "-Xfrontend", "-Xswiftc", "-disable-round-trip-debug-types"]}[SYSTEM]
QUIET, START = 600, time.time()
CASE = re.compile(r"Test [Cc]ase '(?:-\[(?:\w+\.)?(\w+) (\w+)\]|(?:\w+\.)?(\w+)\.(\w+))' (started|passed|failed|skipped)")
ERROR = re.compile(r"(\S+?):(\d+): error: (?:-\[(?:\w+\.)?(\w+) (\w+)\]|(?:\w+\.)?(\w+)\.(\w+)) : (.*)")

def hide(text):
    for path, name in ((ROOT, "."), (ROOT.replace("/", "\\"), "."), (os.path.expanduser("~"), "~")):
        text = text.replace(path, name)
    return text

END = START + 60 * float(os.environ["MINUTES"])

def annotate(kind, title, text):
    def safe(t): return t.replace("%", "%25").replace("\r", "").replace("\n", "%0A")
    print(f"::{kind} title={safe(title).replace(':', '%3A').replace(',', '%2C')}::{safe(text)}", flush=True)

def say(*words):
    print(*words, f"({int(time.time() - START)} s)", flush=True)

def stop(process):
    if SYSTEM == "windows":
        subprocess.run(["taskkill", "/T", "/F", "/PID", str(process.pid)], capture_output=True)
    else:
        try: os.killpg(process.pid, signal.SIGKILL)
        except ProcessLookupError: pass

def lines(command, folder):
    process = subprocess.Popen(command, cwd=folder, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, start_new_session=SYSTEM != "windows")
    waiting = queue.Queue()
    def read():
        for line in process.stdout: waiting.put(line.decode("utf-8", "replace").rstrip())
        waiting.put(None)
    threading.Thread(target=read, daemon=True).start()
    while True:
        try: line = waiting.get(timeout=max(1, min(QUIET, END - time.time())))
        except queue.Empty:
            stop(process)
            yield "CI: out of time, stopped" if time.time() >= END else "CI: no output for ten minutes, stopped"
            return
        if line is None: break
        yield line
    process.wait()

def pattern(tests, whole):
    classes = collections.defaultdict(list)
    for test in tests: classes[test.split("/")[0]].append(test.split("/")[1])
    full = [re.escape(c) for c, names in classes.items() if len(names) == whole[c]]
    parts = [re.escape(c) + "/(?:" + "|".join(names) + ")$" for c, names in classes.items() if len(names) != whole[c]]
    return "^(?:" + "|".join(([f"(?:{'|'.join(full)})/"] if full else []) + parts) + ")"

def run(command, folder, tests, whole, log):
    ended, notes, left = {}, {}, list(tests)
    while left:
        if time.time() >= END:
            for test in left: ended[test] = "not run"
            break
        names = {(t.split("/")[0].split(".")[-1], t.split("/")[1]): t for t in left}
        open_test, last, before = None, collections.deque(maxlen=25), len(left)
        for line in lines(command + ["--filter", pattern(left, whole)], folder):
            log.write(hide(line) + "\n")
            last.append(line)
            found = ERROR.search(line)
            if found:
                test = names.get((found[3] or found[5], found[4] or found[6]))
                if test: notes.setdefault(test, hide(f"{found[1].replace(chr(92), '/').split('/')[-1]}:{found[2]} {found[7]}")[:240])
            found = CASE.search(line)
            if not found: continue
            test = names.get((found[1] or found[3], found[2] or found[4]))
            if test is None: continue
            if found[5] == "started": open_test = test
            else: ended[test], open_test = found[5], None
        if open_test and time.time() < END:
            ended[open_test] = "crashed"
            notes[open_test] = hide(" / ".join(l for l in last if re.search("Fatal|fatal|signal|exited|stopped|overflow|Exception", l)))[:300] or "the process ended"
            say("  the process ended in", open_test)
        left = [t for t in left if t not in ended]
        if len(left) == before and time.time() < END:
            say("  nothing ran of", len(left), "tests, the last lines:")
            print(hide("\n".join(last)), flush=True)
            for test in left: ended[test] = "not run"
            break
    return ended, notes

red, report, marks = False, [], []
for part in os.environ["PARTS"].split():
    folder = os.path.join(ROOT, "Devkit", "desktop") if part == "desktop" else ROOT
    say("===", part, "builds")
    try:
        build = subprocess.run(["swift", "build", "--build-tests"] + FLAGS, cwd=folder, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=max(1, END - time.time()))
        code, text = build.returncode, hide(build.stdout.decode("utf-8", "replace"))
    except subprocess.TimeoutExpired as late:
        code, text = 1, hide((late.stdout or b"").decode("utf-8", "replace")) + "\nerror: the build ran out of time"
    open(os.path.join(OUT, part + "-build.log"), "w", encoding="utf-8").write(text)
    if code:
        errors = sorted({l for l in text.splitlines() if "error:" in l})[:40]
        print("\n".join(errors or text.splitlines()[-40:]), flush=True)
        report.append(f"{part}: does not build")
        marks += [(f"{SYSTEM} {part} does not build", e[:400]) for e in (errors or ["see the log"])[:3]]
        red = True
        continue
    listed = subprocess.run(["swift", "test", "list", "--skip-build"] + FLAGS, cwd=folder, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    every = [l.strip() for l in listed.stdout.decode("utf-8", "replace").splitlines() if re.fullmatch(r"\w+\.\w+/\w+", l.strip())]
    whole = collections.Counter(t.split("/")[0] for t in every)
    tests = [t for t in every if WANTED.search(t)]
    say("===", part, "has", len(every), "tests,", len(tests), "are wanted")
    if not tests:
        print(hide(listed.stderr.decode("utf-8", "replace"))[-3000:], flush=True)
        report.append(f"{part}: no tests found")
        marks.append((f"{SYSTEM} {part}", "no tests found"))
        red = True
        continue
    chunks, size = [[]], 0
    groups = collections.defaultdict(list)
    for test in tests: groups[test.split("/")[0]].append(test)
    for group in groups.values():
        weight = sum(len(t) + 1 for t in group)
        if chunks[-1] and (size + weight > LIMIT or chunks[-1][0].split(".")[0] != group[0].split(".")[0]):
            chunks.append([])
            size = 0
        chunks[-1] += group
        size += weight
    command = (["xvfb-run", "-a"] if SYSTEM == "linux" else []) + ["swift", "test", "--skip-build"] + FLAGS
    ended, notes = {}, {}
    with open(os.path.join(OUT, part + "-tests.log"), "w", encoding="utf-8") as log:
        for chunk in chunks:
            done, said = run(command, folder, chunk, whole, log)
            ended.update(done)
            notes.update(said)
            bad = sum(s in ("failed", "crashed", "not run") for s in done.values())
            say(f"  {chunk[0].split('.')[0]}: {len(done)} ended, {bad} bad")
        broken = [t for t, s in ended.items() if s in ("failed", "crashed")]
        again = run(command, folder, broken, whole, log)[0] if 0 < len(broken) <= 150 else {}
    unstable = sorted(t for t in broken if again.get(t) == "passed")
    skipped = [t for t, s in ended.items() if s == "not run"]
    failed = sorted(t for t, s in ended.items() if s in ("failed", "crashed") and t not in unstable)
    fresh = [t for t in failed if t not in KNOWN]
    red = red or bool(fresh or skipped)
    marks += [(t, f"{SYSTEM} {ended[t]}: {notes.get(t, '')}") for t in fresh]
    if skipped: marks.append((f"{SYSTEM} {part}", f"{len(skipped)} tests did not run, the first is {skipped[0]}"))
    count = collections.Counter(ended.values())
    report.append(f"{part}: {len(ended)} tests, {count['passed']} passed, {count['skipped']} skipped, {len(failed)} failed ({len(fresh)} new), {len(unstable)} unstable, {len(skipped)} not run")
    for title, some in (("FAILED", failed), ("UNSTABLE", unstable)):
        for test in some: report.append(f"  {title}{'' if test in fresh or title != 'FAILED' else ' (known)'} {SYSTEM} {test} [{ended[test]}] {notes.get(test, '')}")
    print("\n".join(report), flush=True)
print(f"\n=== RESULT {SYSTEM} ({int(time.time() - START)} s)\n" + "\n".join(report), flush=True)
for title, text in marks[:10]: annotate("error", title, text)
annotate("notice", f"RESULT {SYSTEM}", "\n".join(report)[:3500] + (f"\n{len(marks)} marks in all" if len(marks) > 10 else ""))
sys.exit(red)
PY
python3 -I -X utf8 "$OUT/run.py"
