import gzip
import json
from pathlib import Path
import subprocess
import sys
import tempfile

from pixels import page


INK = '''import text

func origin(value) {
    let font = ["size": 200]
    let line = first(text.lines(value, font, 1024))
    let box = text.ink(value, font) ?? line.ink
    return [(256 - box[2]) / 2 - box[0], (256 - box[3]) / 2 - box[1] - line.baseline]
}

ZStack {
    let glyph = "🌻"
    let at = origin(glyph)
    ZStack(alignment: .topLeading) {
        Text(spans: [["text": glyph]]).font(size: 200).lineLimit(1).pixelSnap(false).offset(x: at[0], y: at[1])
    }.frame(width: 256, height: 256)
}
'''


def check(swift, native):
    render(swift, native, INK)
    render(swift, native, '''ZStack {
    Rect().fill("#ffffff").frame(width: 160, height: 120)
    HStack { Text("first"); Text("next") }
        .frame(width: 120, height: 40).replicate(count: 3, rotation: 30, delay: 0.1)
}
''')


def render(swift, native, body):
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        source = root / "ink-origin.loom"
        bundle = root / "bundle"
        source.write_text(body)
        subprocess.run([swift, "prepare", source, bundle], check=True)
        hosts = root / "hosts"
        hosts.touch()
        events = subprocess.check_output([swift, "project", bundle, hosts])
        (root / "steps.gz").write_bytes(gzip.compress(events))
        row = dict(recorded=True, page=str(source), bundle=str(bundle), projection=str(root))
        result = page(row, swift, native, 60, root)
        if result["status"] != "equal" or not all(result[str(scale)]["nonuniformFrames"] for scale in (1, 2)):
            raise ValueError(json.dumps(result))


if __name__ == "__main__":
    check(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve())
