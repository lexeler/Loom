# os: windows-latest macos-latest
# commit: 859197d462320ff1f44cdce249b8b71925795f19
# Tests of Loom on machines of GitHub. Copy to out/ci/Loom-<branch>.sh and change only the commit and the settings below.
#   PARTS   "root" (the Loom package), "desktop" (Devkit/desktop with its Rust library), or both, in the order to run
#   FILTER  a regular expression for Module.Class/test, for example 'LoomDesktopTests\.(PageTests|CardTests)/'
# Only failures that are not in KNOWN make the run red. A failed test runs a second time alone: if it passes then, it is listed as unstable.
PARTS="desktop"
FILTER='LoomDesktopTests\.(Glide|Pager|Segments|Swipe|ElasticEdge|ScrollBar|ScrollEvent|ScrollActions|LiveScroll|Wheel|WindowInput)Tests/'
KNOWN='
'
set -uo pipefail
export PARTS FILTER KNOWN ROOT=$PWD OUT=${RUNNER_TEMP:-/tmp}/ci-loom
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
    library || { tail -40 "$OUT/rust.log"; echo "=== RESULT $SYSTEM: the Rust library doesn't build"; exit 1; }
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
        try: line = waiting.get(timeout=QUIET)
        except queue.Empty:
            stop(process)
            yield "CI: no output, stopped"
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
        if open_test:
            ended[open_test] = "crashed"
            notes[open_test] = hide(" / ".join(l for l in last if re.search("Fatal|fatal|signal|exited|stopped|overflow|Exception", l)))[:300] or "the process ended"
            say("  the process ended in", open_test)
        left = [t for t in left if t not in ended]
        if len(left) == before:
            say("  nothing ran of", len(left), "tests, the last lines:")
            print(hide("\n".join(last)), flush=True)
            for test in left: ended[test] = "not run"
            break
    return ended, notes

red, report = False, []
for part in os.environ["PARTS"].split():
    folder = os.path.join(ROOT, "Devkit", "desktop") if part == "desktop" else ROOT
    say("===", part, "builds")
    build = subprocess.run(["swift", "build", "--build-tests"] + FLAGS, cwd=folder, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    text = hide(build.stdout.decode("utf-8", "replace"))
    open(os.path.join(OUT, part + "-build.log"), "w", encoding="utf-8").write(text)
    if build.returncode:
        errors = sorted({l for l in text.splitlines() if "error:" in l})[:40]
        print("\n".join(errors or text.splitlines()[-40:]), flush=True)
        report.append(f"{part}: does not build")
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
    failed = sorted(t for t, s in ended.items() if s in ("failed", "crashed", "not run") and t not in unstable)
    fresh = [t for t in failed if t not in KNOWN]
    red = red or bool(fresh)
    count = collections.Counter(ended.values())
    report.append(f"{part}: {len(ended)} tests, {count['passed']} passed, {count['skipped']} skipped, {len(failed)} failed ({len(fresh)} new), {len(unstable)} unstable")
    for title, some in (("FAILED", failed), ("UNSTABLE", unstable)):
        for test in some: report.append(f"  {title}{'' if test in fresh or title != 'FAILED' else ' (known)'} {SYSTEM} {test} [{ended[test]}] {notes.get(test, '')}")
    print("\n".join(report), flush=True)
print(f"\n=== RESULT {SYSTEM} ({int(time.time() - START)} s)\n" + "\n".join(report), flush=True)
sys.exit(red)
PY
echo "=== ScrollRouterChecks ($SECONDS s)"
checks=0
swiftc -O Devkit/desktop/Sources/LoomDesktop/ScrollRouter.swift Devkit/ScrollRouterChecks/main.swift -o "$OUT/checks.exe" || checks=1
for n in 1 2 3; do "$OUT/checks.exe" || checks=1; done
tests=0
python3 -I -X utf8 "$OUT/run.py" || tests=1
echo "=== Gesture in the program ($SECONDS s)"
cat > "$OUT/feed.loom" <<'LOOM'
state shown = true

ScrollView {
    VStack(spacing: 0, alignment: .leading) {
        Text("Close the folders").weight(.medium).padding(14).onTap { after(0.1) { shown = false } }
        if shown {
            ScrollView(.horizontal, wheel: "horizontal") {
                HStack(spacing: 8) {
                    for name in ["All chats", "Unread", "Personal", "Work", "Channels", "Bots", "Archive"] {
                        Text(name).padding(h: 14, v: 8).background(.card).cornerRadius(14)
                    }
                }.padding(h: 14, v: 8)
            }.fillWidth()
        }
        for i in range(24) { Text("Chat \(i + 1)").padding(h: 14, v: 11) }
    }
}
LOOM
program=$(ls Devkit/desktop/.build/*/debug/LoomDesktop.exe Devkit/desktop/.build/*/debug/LoomDesktop 2> /dev/null | head -1)
for scale in 1 2; do
    "$program" "$OUT/feed.loom" --size 300x420 --scale $scale --click 60,20 --scroll 150,60,-8,0 --scroll 150,60,-8,0 --wait 0.1 --scroll 150,60,-1,-12 --scroll 150,60,0,-12 --scroll 150,60,0,-12 --shot "$OUT/feed-$scale.png" --tree "$OUT/feed-$scale.json" || tests=1
    python3 -I -c 'import json, sys; print("scale", sys.argv[2], [e.get("frame") for e in json.load(open(sys.argv[1], encoding="utf-8")) if e.get("text") == "Chat 1"])' "$OUT/feed-$scale.json" $scale || tests=1
done
echo "=== checks $checks, tests $tests"
exit $((checks + tests))
