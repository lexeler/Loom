from pathlib import Path
import subprocess
import sys
import tempfile

from pixels import page, visible
from replay import prepare


def check(swift, native):
    with tempfile.TemporaryDirectory() as temp:
        root = Path(temp)
        source = root / "spans.loom"
        source.write_text('''state status = nil
on finish() { status = "Ready" }

VStack {
    Text {
        Span("Loom").fontWeight(.medium)
        Span("  ")
        Span(status).color(.secondary)
    }.font(size: 13).lineLimit(1).lineBreak(.middle)
    Text(spans: [nil, "A", ["text": nil], ["text": 42], true, ["text": "Z", "design": "app"]])
    VStack {
        Text { Span("a "); Span("pill").pill("#ffcc00"); Span(" here") }.font(size: 13)
        Text { Span("pill").pill("#ffcc00"); Span(" large") }.font(size: 21)
        Text { Span("pill").pill("#ffcc00") }.font(size: 13).lineHeight(1.6)
    }.color("#101010").background("#ffffff")
}
''')
        bundle = root / "bundles/0"
        folder = root / "projection/0"
        folder.mkdir(parents=True)
        subprocess.run([swift, "prepare", source, bundle], check=True)
        row = dict(page=str(source), recorded=True, bundle=str(bundle))
        prepare(swift, row, folder, root / "telegram/profile")
        result = page(row, swift, native, 120, root)
        if result["status"] != "equal" or not visible(result):
            raise ValueError(result)


if __name__ == "__main__":
    check(*map(Path, sys.argv[1:]))
