from pathlib import Path
import os
import subprocess
import sys
import tempfile


def check(swift):
    with tempfile.TemporaryDirectory() as scratch:
        root = Path(scratch)
        source = root / "theme.loom"
        source.write_text('''import theme

state backing = 0 from theme.scale()
state colors = nil from theme.components([.text, .background])

Rect().fill(colors == nil ? "#ff0000" : "#2481cc").frame(width: 10 + backing, height: 10)
''')
        bundle = root / "bundle"
        subprocess.run([swift, "prepare", source, bundle], check=True)
        env = dict(os.environ, LOOM_CAPTURE_RETAIN_RESOURCES="1", SWIFT_DETERMINISTIC_HASHING="1")
        for scale in ("1", "2"):
            command = [swift, "pixels", bundle, scale]
            hosts = root / scale
            hosts.touch()
            original = subprocess.check_output(command, env=env)
            traced = subprocess.check_output([*command, hosts], env=env)
            if original != traced or not traced:
                raise ValueError(f"recording theme replies changed pixels at {scale}x")
            for name in (b"theme.scale", b"theme.components"):
                if name + b"\x05\x06\0\0\0source" not in hosts.read_bytes():
                    raise ValueError(f"missing drawing reply for {name} at {scale}x")


if __name__ == "__main__":
    check(Path(sys.argv[1]).resolve())
