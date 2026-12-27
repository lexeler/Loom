import json
from pathlib import Path
import subprocess
import sys
import tempfile

from pixels import page
from replay import prepare

BOX = '.color("#cc0000").frame(width: 60, height: 50)'
SEEN = {
    "a symbol": f'Image("sparkles").symbol(size: 24){BOX}',
    "a bold symbol": f'Image("checkmark").symbol(size: 24, weight: .bold){BOX}',
    "a small symbol": f'Image("sparkles").symbol(size: 12.6){BOX}',
    "a symbol with its own size": 'Image("camera").symbol(size: 30).color("#0000cc")',
    "a turned symbol": f'Image("camera").symbol(size: 30){BOX}.rotation(30)',
    "a fallback": f'Image("nosuch.symbol").symbol(size: 24, fallback: "sparkles"){BOX}',
    "a fallback with a tint": f'Image("nosuch.symbol").symbol(size: 24, fallback: "camera"){BOX}.tint("#00aa00")',
    "a fallback without a frame": 'Image("nosuch.symbol").symbol(size: 30, fallback: "camera").color("#0000cc")',
    "a fallback in a button": 'Button { Image("nosuch.symbol").symbol(size: 14, fallback: "xmark").color("#cc0000") }.frame(width: 40, height: 40)',
    "a fallback that isn't needed": f'Image("camera").symbol(size: 24, fallback: "sparkles"){BOX}',
}
UNSEEN = {"an unknown symbol": f'Image("nosuch.symbol").symbol(size: 24){BOX}'}


def check(swift, native):
    for views, is_seen in ((SEEN, True), (UNSEEN, False)):
        for name, view in views.items():
            results = replay(swift, native, view)
            for scale in ("1", "2"):
                frame = results[scale]
                shown = frame["steps"] if is_seen else 0
                if frame["status"] != "equal" or frame["steps"] == 0 or frame["nonuniformFrames"] != shown:
                    raise ValueError(f"{name} at {scale}x: {frame}")


def replay(swift, native, view):
    with tempfile.TemporaryDirectory() as temp:
        root = Path(temp)
        source = root / "symbol.loom"
        source.write_text(f'''ZStack {{
    Rect().fill("#ffffff").frame(width: 160, height: 80)
    {view}
}}.frame(width: 160, height: 80)
''')
        source.with_suffix(".mock.json").write_text(json.dumps(dict(width=160, height=80, actions=[{"advance": 50}])))
        bundle = root / "0"
        subprocess.run([swift, "prepare", source, bundle], check=True)
        row = dict(bundle=str(bundle), page=str(source), recorded=True)
        folder = root / "projection/0"
        folder.mkdir(parents=True)
        prepare(swift, row, folder, root / "telegram/profile")
        return page(row, swift, native, 60, root)


if __name__ == "__main__":
    check(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve())
