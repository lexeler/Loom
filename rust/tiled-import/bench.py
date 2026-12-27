import argparse
import base64
import gzip
import json
import os
import random
import re
import shutil
import statistics
import struct
import subprocess
import sys
import zlib
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "bridge"))
import swift_bridge

parser = argparse.ArgumentParser(description="Make Tiled maps of many shapes with a program, parse each with the Swift reader of before, with LoomTiled and with the crate alone in turns on one core, print the medians.")
parser.add_argument("out", type=Path, help="directory for build products and the map files")
parser.add_argument("--runs", type=int, default=3, help="rounds of the programs in turns")
parser.add_argument("--repeats", type=int, default=7, help="parses of one file in one program run")
parser.add_argument("--core", default=None, help="core for taskset (Linux only; default: the last one allowed)")
parser.add_argument("--only", help="regular expression for the names of the files")
parser.add_argument("--stat", default="median", choices=["median", "best"], help="which time of the parses in one program run goes into the table")
parser.add_argument("--before", type=Path, help="Rust bench program built from the base commit, adds a column")
parser.add_argument("--swift-tree", type=Path, help="tree with the Swift reader of before (default: taken from the git history)")
args = parser.parse_args()
LAST_SWIFT = "5b47eb369"
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)
crate = Path(__file__).resolve().parent
sources = crate.parents[1] / "Sources"
env = dict(os.environ, CARGO_TARGET_DIR=str(out / "target"))
swiftc = os.environ.get("SWIFTC", "swiftc")
swift_program = out / "swift-bench"
border_program = out / "border-bench"
old = args.swift_tree.resolve() if args.swift_tree else out / "history"
if not args.swift_tree:
    old.mkdir(exist_ok=True)
    archive = subprocess.run(["git", "-C", crate.parents[1], "archive", LAST_SWIFT, "Sources/LoomTiledImport"], check=True, capture_output=True).stdout
    subprocess.run(["tar", "-x", "-C", old], input=archive, check=True)
rust_program = out / "target" / "release" / "examples" / "tiled_bench"
flags = [swiftc, "-O", "-j", "6", "-package-name", "Loom", "-I", out, *swift_bridge.include(out / "target"), "-module-cache-path", str(out / "modules")]
if sys.platform == "darwin":
    flags += ["-Xfrontend", "-solver-expression-time-threshold=60", "-Xfrontend", "-solver-scope-threshold=100000000", "-Xfrontend", "-solver-memory-threshold=4000000000"]
objects = swift_bridge.build(out / "target", flags)
modules = ["LoomSIMD", "LoomWireBytes", "LoomGame"]
if sys.platform != "darwin":
    modules.insert(0, "LoomPortableSIMD")
for module in modules:
    files = sorted((sources / module).glob("*.swift"))
    if module == "LoomGame":
        files = [sources / module / name for name in ["Sprites.swift", "Tilemap.swift"]]
    obj = out / (module + ".o")
    subprocess.run([*flags, "-parse-as-library", "-whole-module-optimization", "-emit-object", "-emit-module", "-module-name", module,
                    "-emit-module-path", out / (module + ".swiftmodule"), *files, "-o", obj], check=True, cwd=out)
    objects.append(obj)
(out / "main.swift").write_text((crate / "bench.swift").read_text())
for tree, program in ((old / "Sources", swift_program), (sources, border_program)):
    subprocess.run([*flags, *sorted((tree / "LoomTiledImport").glob("*.swift")), out / "main.swift", *objects, "-o", program], check=True, cwd=out)
subprocess.run(["cargo", "build", "--release", "--offline", "-j", "6", "--manifest-path", crate / "Cargo.toml", "--example", "tiled_bench"], env=env, check=True)

LAYER_LIMIT = 16


def gids(rng, count):
    result, kind = [], 0
    while len(result) < count:
        run = rng.choice([1, 1, 2, 4, 8, 32, 120])
        if rng.random() < 0.3:
            kind = 0
        elif rng.random() < 0.5:
            kind = rng.randint(1, 400)
        else:
            kind = rng.randint(1, 400) | rng.choice([0, 0, 0x80000000, 0x40000000, 0x20000000])
        result.extend([kind] * run)
    return result[:count]


def tileset(tiles=64, polygons=0, columns=64):
    entries = []
    for i in range(tiles):
        entry = {"id": i}
        if i % 3 == 0:
            entry["properties"] = [{"name": "collision", "type": "string", "value": ["solid", "oneway", "slopeRight"][i % 3 + (i // 3) % 3 - i % 3]}]
        elif i % 7 == 0:
            entry["properties"] = [{"name": "trigger", "type": "string", "value": f"door{i}"}]
        if i < polygons:
            entry["objectgroup"] = {"objects": [{"id": 1, "x": 0, "y": 0, "polygon": [{"x": 0, "y": 0}, {"x": 16, "y": 0}, {"x": 16, "y": 6}, {"x": 6, "y": 6}, {"x": 6, "y": 16}, {"x": 0, "y": 16}]}]}
        entries.append(entry)
    return {"firstgid": 1, "name": "ground", "image": "tiles/ground.png", "imagewidth": columns * 16, "imageheight": (tiles // columns + 1) * 16,
            "tilewidth": 16, "tileheight": 16, "columns": columns, "tilecount": tiles, "tiles": entries}


def layer(rng, width, height, name, encoding):
    base = {"type": "tilelayer", "name": name, "width": width, "height": height, "x": 0, "y": 0, "visible": True, "opacity": 1}
    values = gids(rng, width * height)
    if encoding == "csv":
        return {**base, "data": values}
    raw = struct.pack(f"<{len(values)}I", *values)
    compression = {"base64": None, "zlib": zlib.compress, "gzip": gzip.compress}[encoding]
    return {**base, "encoding": "base64", **({"compression": encoding} if compression else {}), "data": base64.b64encode(compression(raw) if compression else raw).decode()}


def objects_layer(rng, count, properties, first=1):
    kinds = ["enemy", "coin", "door", "spawn", "trigger"]
    items = []
    for n in range(count):
        props = []
        for j in range(properties):
            kind = j % 4
            props.append({"name": f"key{j}", "type": ["string", "int", "float", "bool"][kind],
                          "value": [f"value-{n}-{j}", n * 7 + j, round(rng.uniform(-100, 100), 3), n % 2 == 0][kind]})
        items.append({"id": first + n, "name": f"object{n}", "type": kinds[n % 5], "x": rng.uniform(0, 4000), "y": rng.uniform(0, 4000),
                      "width": 16, "height": 16, "rotation": 0, "visible": True, "properties": props})
    return {"type": "objectgroup", "name": "objects", "draworder": "topdown", "objects": items}


def tilemap(width, height, layers, tilesets):
    return {"type": "map", "version": "1.10", "orientation": "orthogonal", "renderorder": "right-down", "infinite": False, "width": width, "height": height,
            "tilewidth": 16, "tileheight": 16, "tilesets": tilesets, "layers": layers}


def make():
    rng = random.Random(360)
    maps = {}
    maps["smallest"] = tilemap(1, 1, [], [])
    maps["ordinary 40x30, 3 layers, 30 objects"] = tilemap(40, 30, [layer(rng, 40, 30, n, "csv") for n in ("ground", "walls", "decor")] + [objects_layer(rng, 30, 3)], [tileset()])
    for encoding in ("csv", "base64", "zlib", "gzip"):
        maps[f"1000x1000 {encoding}"] = tilemap(1000, 1000, [layer(rng, 1000, 1000, "ground", encoding)], [tileset(400)])
    maps["16 layers 250x250 zlib"] = tilemap(250, 250, [layer(rng, 250, 250, f"layer{n}", "zlib") for n in range(LAYER_LIMIT)], [tileset(400)])
    maps["largest: 1000x1000 csv, 7-digit cells"] = tilemap(1000, 1000, [{"type": "tilelayer", "name": "ground", "data": [rng.randint(1000000, 9999999) for _ in range(1000000)]}], [tileset()])
    maps["4096 objects, 12 properties"] = tilemap(40, 30, [layer(rng, 40, 30, "ground", "csv"), objects_layer(rng, 4096, 12)], [tileset()])
    maps["8000 tiles with properties"] = tilemap(40, 30, [layer(rng, 40, 30, "ground", "csv")], [tileset(8000)])
    maps["3000 tiles with concave polygons"] = tilemap(40, 30, [layer(rng, 40, 30, "ground", "csv")], [tileset(3000, polygons=3000)])
    maps["refused: endless map with chunks"] = {**tilemap(1000, 1000, [], [tileset()]), "infinite": True,
                                                "layers": [{"type": "tilelayer", "name": "ground", "chunks": [{"x": x * 16, "y": y * 16, "width": 16, "height": 16, "data": gids(rng, 256)} for x in range(60) for y in range(60)]}]}
    maps["refused: 100 layers 100x100"] = tilemap(100, 100, [layer(rng, 100, 100, f"layer{n}", "csv") for n in range(100)], [tileset()])
    maps["refused: 10000 objects"] = tilemap(40, 30, [layer(rng, 40, 30, "ground", "csv"), objects_layer(rng, 10000, 2)], [tileset()])
    return maps


files = {}
for name, document in make().items():
    if args.only and not re.search(args.only, name):
        continue
    target = out / (re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-") + ".tmj")
    if not target.exists():
        target.write_text(json.dumps(document, separators=(",", ":")))
    files[name] = target


pin = []
if sys.platform.startswith("linux") and shutil.which("taskset"):
    pin = ["taskset", "-c", args.core or str(max(os.sched_getaffinity(0)))]
scale = 1 if sys.platform == "darwin" else 1024


def run(program, path):
    done = subprocess.run([*pin, program, path, str(args.repeats)], capture_output=True, text=True)
    if done.returncode:
        sys.exit(f"{program} {path}: {done.stderr}{done.stdout}")
    fields = {key: float(value) for key, value in re.findall(r"(median|best|worst) ([\d.]+)", done.stdout)}
    fields["result"] = done.stdout.strip().rsplit(" ", 1)[-1]
    return fields


def memory(program, path):
    peaks, faults = [], []
    for repeats in (0, 1):
        flag = "-l" if sys.platform == "darwin" else "-v"
        done = subprocess.run(["/usr/bin/time", flag, *pin, program, path, str(repeats)], capture_output=True, text=True)
        if done.returncode:
            sys.exit(f"{program} {path}: {done.stderr}")
        if sys.platform == "darwin":
            peak = int(re.search(r"(\d+)\s+maximum resident set size", done.stderr).group(1)) / 1048576
            count = int(re.search(r"(\d+)\s+page reclaims", done.stderr).group(1))
        else:
            peak = int(re.search(r"Maximum resident set size \(kbytes\): (\d+)", done.stderr).group(1)) / 1024
            count = int(re.search(r"Minor \(reclaiming a frame\) page faults: (\d+)", done.stderr).group(1))
        peaks.append(peak)
        faults.append(count)
    return {"peak": peaks[1], "faults": max(0, faults[1] - faults[0])}


systems = ["swift", "border", "rust"] + (["before"] if args.before else [])
programs = {"swift": swift_program, "border": border_program, "rust": rust_program, "before": args.before}
results = {key: {s: [] for s in systems} for key in files}
for _ in range(args.runs):
    print("load", " ".join(f"{v:.2f}" for v in os.getloadavg()), flush=True)
    for key, path in files.items():
        for system in systems:
            results[key][system].append({**run(programs[system], path), **memory(programs[system], path)})


def middle(key, system, field):
    return statistics.median(r[field] for r in results[key][system])


head = "| map | size MB | result | Swift ms | Swift peak MB | LoomTiled ms | LoomTiled peak MB |" + (" Rust before ms |" if args.before else "") + " crate ms | crate peak MB | Swift / LoomTiled |"
print(head)
print("|" + "---|" * (head.count("|") - 1))
for key, path in files.items():
    swift, border, rust = (middle(key, system, args.stat) for system in ("swift", "border", "rust"))
    agree = {r["result"] for s in systems for r in results[key][s]}
    before = f" {middle(key, 'before', args.stat):.2f} |" if args.before else ""
    print(f"| {key} | {path.stat().st_size / 1048576:.2f} | {'/'.join(sorted(agree))} | {swift:.3f} | {middle(key, 'swift', 'peak'):.1f} | {border:.3f} | {middle(key, 'border', 'peak'):.1f} |{before} "
          f"{rust:.3f} | {middle(key, 'rust', 'peak'):.1f} | {swift / border:.2f} |")
