from pathlib import Path
import json
import struct
import subprocess
import sys
import tempfile

from pixels import page, visible
from replay import prepare


def triangle():
    header = struct.pack("<5I6f3I", 0x334D4754, 1, 1, 0, 1, 1, 0.25, 0.125, 1, 0, 0.5, 0xFFFFFFFF, 1, 1)
    mesh = struct.pack("<4I9f3I", 3, 1, 0, 0, -1, -1, 0, 1, -1, 0, 0, 1, 0, 0, 1, 2)
    return header + mesh


def check(swift, rust):
    with tempfile.TemporaryDirectory() as scratch:
        root = Path(scratch)
        source = root / "scene.loom"
        source.write_text('''Scene3D(camera: .perspective(fov: 45, position: [0, 0, 4], target: [0, 0, 0]),
    background: "#000000", shadows: false, contactShadows: false) {
    Light(.ambient, intensity: 1)
    Model("sample")
}.frame(width: 96, height: 96)
''')
        source.with_suffix(".mock.json").write_text(json.dumps(dict(width=96, height=96)))
        bundle = root / "bundles/0"
        subprocess.run([swift, "prepare", source, bundle], check=True)
        row = dict(bundle=str(bundle), page=str(source), recorded=True)
        projection = root / "projection/0"
        projection.mkdir(parents=True)
        prepare(swift, row, projection, root / "telegram/profile")
        (bundle / "sample.tgm").write_bytes(triangle())
        result = page(row, swift, rust, 60, root)
        if result["status"] != "equal" or not visible(result):
            raise ValueError(f"model capture: {result}")


if __name__ == "__main__":
    check(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve())
