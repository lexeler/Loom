from pathlib import Path
import json
import subprocess
import sys
import tempfile
from unittest.mock import patch

from pixels import page, visible
from replay import prepare


def check(swift, rust):
    with tempfile.TemporaryDirectory() as scratch:
        root = Path(scratch)
        source = root / "particles.loom"
        source.write_text('''Particles(birthRate: 8, lifetime: 2, velocity: 10, scale: 1,
    colors: ["#ff000000", "#ff0000", "#ff000000"], times: [0, 0.5, 1])
    .frame(width: 80, height: 80)
''')
        source.with_suffix(".mock.json").write_text(json.dumps(dict(
            width=80, height=80, actions=[dict(advance=500), dict(advance=250)])))
        bundle = root / "bundles/0"
        subprocess.run([swift, "prepare", source, bundle], check=True)
        row = dict(bundle=str(bundle), page=str(source), recorded=True)
        projection = root / "projection/0"
        projection.mkdir(parents=True)
        prepare(swift, row, projection, root / "telegram/profile")
        for active in (False, True):
            with patch.dict("os.environ", LOOM_PROOF_ACTIVE=str(int(active))):
                result = page(row, swift, rust, 60, root)
            if result["status"] != "equal" or bool(visible(result)) != active:
                raise ValueError(f"particle capture with active={active}: {result}")


if __name__ == "__main__":
    check(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve())
