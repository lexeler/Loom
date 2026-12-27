import argparse
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile


def compare(cli, desktop, rust, diff):
    env = dict(os.environ, LOOM_DESKTOP=str(desktop.resolve()))
    programs = [[sys.executable, "-B", cli.resolve()], [rust.resolve(), "drive"]]
    equal = same = total = 0
    with tempfile.TemporaryDirectory() as tmp, diff.open("w") as log:
        path = Path(tmp).resolve()
        (path / "simple.loom").write_text('Text("Title")')
        (path / "walk.loom").write_text("""
state show = true
VStack {
    Button("Change") { show = false }.id("change")
    if show { Button("First") { emit("first") }.id("first") }
    else { Button("Second") { emit("second") }.id("second") }
}
""")
        (path / "mock.loom").write_text('state loading = false\nstate error = ""\nText(error)')
        (path / "mock.mock.json").write_text('{"state":{"loading":false,"error":""},"scenarios":{"server":{"state":{"error":"R"}}}}')
        for flags in ([], ["--json"]):
            for cases in (["--all", "--cases", "default,long,loading"],
                          ["--all", "--open-only"],
                          ["--list", "mock.loom", "--cases", "loading,error,server"],
                          ["--list=simple.loom,walk.loom", "--cases=default", "--jobs", "1"],
                          ["--list", "simple.loom", "--cases", "loading,error,other"]):
                args = [*cases, *flags, "--duration", "100"]
                output = [subprocess.run(cmd + args, capture_output=True, env=env, cwd=path, timeout=120) for cmd in programs]
                raw = [(p.returncode, p.stdout.decode(), p.stderr.decode()) for p in output]
                def body(data):
                    code, text, err = data
                    prefix, _, last = text.rstrip("\n").rpartition("\n")
                    summary = json.loads(last)
                    summary.pop("seconds")
                    return code, prefix, summary, err
                total += 1
                equal += raw[0] == raw[1]
                if body(raw[0]) == body(raw[1]):
                    same += 1
                else:
                    log.write(json.dumps(dict(args=args, output=raw)) + "\n")
    print(f"{equal}/{total} identical, {same}/{total} equal excluding elapsed seconds")
    return same == total


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    for key in ("cli", "desktop", "rust", "diff"):
        parser.add_argument(key, type=Path)
    args = parser.parse_args()
    raise SystemExit(not compare(**vars(args)))
