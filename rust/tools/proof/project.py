import argparse
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile


def messages():
    yield "bad json"
    yield {}
    yield {"jsonrpc":"2.0","method":"notifications/initialized"}
    yield {"jsonrpc":"2.0","id":True,"method":"ping"}
    for method,params in [("ping", {}), ("unknown", {}), ("tools/list", {}), ("initialize", {"protocolVersion":"2025-03-26"}), ("ping", [])]:
        yield dict(jsonrpc="2.0",id=1,method=method,params=params)
    for name, args in [("loom_drive", {"screen":"test.loom","steps":[{"press":{"role":"button","text":"Save"}}]}),
                       ("loom_drive", {"screen":"test.loom"}),
                       ("loom_drive", {"screen":"nested/é.loom"}),
                       ("loom_drive", {"screen":"../other.loom"}),
                       ("loom_drive", {"screen":"link.loom"}),
                       ("loom_drive", {"screen":"/private/other.loom"}),
                       ("loom_drive", {"screen":"test.loom","request":"../token"}),
                       ("loom_drive", {"screen":"test.loom","steps":"--all"}),
                       ("loom_drive", {"screen":"test.loom","strip":"attack.svg"}),
                       ("loom_survey", {"screens":["../other.loom"]}),
                       ("loom_survey", {"screens":[]}),
                       ("loom_survey", {"cases":[1]}), ("unknown", {})]:
        yield dict(jsonrpc="2.0",id=8,method="tools/call",params=dict(name=name,arguments=args))


def compare(cli, desktop, rust, diff):
    env = dict(os.environ, LOOM_DESKTOP=str(desktop.resolve()), SWIFT_DETERMINISTIC_HASHING="1")
    data = "".join((m if isinstance(m,str) else json.dumps(m)) + "\n" for m in messages()).encode()
    with tempfile.TemporaryDirectory() as tmp, diff.open("w", encoding="utf-8") as log:
        path = Path(tmp).resolve() / "game"
        (path / "nested").mkdir(parents=True)
        (path / "nested/é.loom").write_text('Text("🌍")', encoding="utf-8")
        (path / "test.loom").write_text('Button("Save") { emit("saved") }.id("save")', encoding="utf-8")
        private = path.parent / "other.loom"
        private.write_text('Text("PRIVATE")', encoding="utf-8")
        try:
            (path / "link.loom").symlink_to(private)
        except OSError:
            pass
        a,b=[subprocess.run([*cmd,"--mcp",path],capture_output=True,input=data,env=env,timeout=120)
             for cmd in ([sys.executable,"-I","-B",cli],[rust,"drive"])]
        left,right=a.stdout.splitlines(),b.stdout.splitlines()
        equal=sum(x==y for x,y in zip(left,right))
        for i in range(max(len(left),len(right))):
            x,y=[lines[i].decode() if i<len(lines) else "" for lines in (left,right)]
            if x!=y:
                log.write(json.dumps([i,x,y])+"\n")
        print(f"{equal}/{max(len(left),len(right))} equal project MCP replies")
        return (a.returncode==b.returncode==0 and a.stdout==b.stdout and a.stderr==b.stderr and
                b"PRIVATE" not in b.stdout and b"saved" in b.stdout)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    for key in ("cli", "desktop", "rust", "diff"):
        parser.add_argument(key, type=Path)
    args = parser.parse_args()
    raise SystemExit(not compare(**vars(args)))
