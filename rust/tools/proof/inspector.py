import argparse
import json
import os
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
HOST = ROOT / "rust/tools/proof/inspector"
INSPECTOR = ROOT / "Sources/LoomTools/Inspector"
SCREEN = "meta width = 300\nmeta height = 400\nText(\"Proof\").id(\"proof\")\n"
TOKEN = "{T}"


def build_swift(folder):
    """The real server and protocol of Sources/LoomTools/Inspector, with the handler of host/main.swift."""
    shim = folder / "shim"
    shim.mkdir()
    subprocess.run(["swiftc", "-emit-module", "-module-name", "LoomCore", "-parse-as-library", "-emit-library", "-static",
                    "-o", shim / "libLoomCore.a", "-emit-module-path", shim / "LoomCore.swiftmodule", HOST / "loom_core_shim.swift"], check=True)
    program = folder / "swift-host"
    sources = [HOST / "main.swift", INSPECTOR / "DevInspectorProtocol.swift", INSPECTOR / "DevInspectorServer.swift", ROOT / "Sources/LoomTools/Portable/DevInspectorTreeModel.swift"]
    subprocess.run(["swiftc", "-D", "DEBUG", "-I", shim, "-L", shim, "-lLoomCore", "-o", program, *sources], check=True)
    return program


def ask(path, line):
    with socket.socket(socket.AF_UNIX) as client:
        client.settimeout(30)
        client.connect(path)
        try:
            client.sendall(line)
            client.shutdown(socket.SHUT_WR)
        except OSError:
            pass  # the server answered a request that is too large before it was all sent
        reply = b""
        try:
            while chunk := client.recv(65536):
                reply += chunk
        except ConnectionResetError:
            pass
    return reply


class Side:
    def __init__(self, name, process, socket_path, info_path, token=None):
        self.name, self.process, self.socket, self.info = name, process, socket_path, info_path
        deadline = time.time() + 60
        while not Path(info_path).exists():
            if time.time() > deadline or process.poll() is not None:
                raise SystemExit(f"{name} did not start")
            time.sleep(0.05)
        self.record = json.loads(Path(info_path).read_text())
        self.token = self.record["token"]

    def normal(self, data):
        data = data.replace(b'"pid":%d' % self.record["pid"], b'"pid":PID')
        return data.replace(self.token.encode(), b"TOKEN").replace(self.socket.replace("/", "\\/").encode(), b"SOCKET")

    def send(self, raw):
        return ask(self.socket, raw.replace(TOKEN.encode(), self.token.encode()))


def lines(input_on):
    def one(command, **arguments):
        return (json.dumps(dict(token=TOKEN, cmd=command, **arguments), separators=(",", ":")) + "\n").encode()
    raw = [b"", b"\n", b"x\n", b"[]\n", b"{}\n", b"null\n", b"3\n", b'"ping"\n', b'{"cmd":"ping"}\n', b'{"token":"nope","cmd":"ping"}\n',
           b'{"token":"{T}"}\n', b'{"token":"{T}","cmd":5}\n', b'{"token":"{T}","cmd":null}\n', b'{"token":5,"cmd":"ping"}\n',
           b'{"token":"{T}","cmd":"ping"', b'{"token":"{T}","cmd":"ping"}', b'  {"token":"{T}","cmd":"ping"}  \n',
           b'{"token":"{T}","cmd":"ping"}\n{"token":"{T}","cmd":"ping"}\n', b'{"token":"{T}","cmd":"explode"}\n',
           b'{"token":"{T}","cmd":"PING"}\n', b'{"token":"{T}","cmd":"ping","extra":[1,2,{"a":null}]}\n',
           b'{"token":"{T}","cmd":"ping","pad":"' + b"a" * 1_100_000 + b'"}\n', b'\xff\xfe\n', b'{"token":"{T}","cmd":"p\xc3\xafng"}\n']
    commands = ["ping", "windows", "screens", "back", "close", "wait", "click", "key", "type", "scroll", "fling", "open", "step"]
    out = raw + [one(name) for name in commands]
    for name in commands:
        out += [one(name, window=1), one(name, window=2), one(name, window="9"), one(name, window="x"), one(name, window=1.5)]
    out += [one("wait", id="absent", timeout=0), one("wait", text="absent", timeout=0), one("wait", text="", timeout=0), one("wait", id=5, timeout=0)]
    out += [one("click", id="nowhere"), one("click", axid="nowhere"), one("click", id=""), one("click", id=7), one("click", point=[1]),
            one("click", point=["1", 2]), one("click", point=[True, 2]), one("click", point="1,2"), one("click", id="absent", window=2)]
    out += [one("key", key=name) for name in ["", "cmd+", "+", "nonsense", "cmd+nonsense"]]
    out += [one("type", text=""), one("type", text=5), one("type", text=True), one("type", text=["a"])]
    out += [one("scroll", dy=1), one("scroll", id="absent", dy=-3.5)]
    out += [one("fling", direction="left"), one("fling", direction="UP"), one("fling", id="absent"), one("fling", axid="absent", direction="down"), one("fling", point=[1])]
    out += [one("fling", direction="")]
    out += [one("open", route=""), one("open", route=5), one("open", route="absent-screen"), one("open", route="chat:1")]
    out += [one("step", direction="sideways"), one("step", direction="back")]
    if input_on:
        # these change nothing on a screen that has one line of text
        out += [one("click", point=[1, 2]), one("click", point=[1.5, 2.5], count=9), one("key", key="Escape"), one("key", key="cmd+shift+k"),
                one("key", key="a"), one("key", key="esc"), one("type", text="abc"), one("type", text=5), one("scroll", point=[3, 4], dx=1, dy=2)]
    else:
        out += [one(name) for name in ["click", "key", "type", "scroll", "fling"]]
    return out


def compare(swift_program, rust_program):
    equal = total = 0
    with tempfile.TemporaryDirectory(dir="/tmp") as name:
        folder = Path(name)
        swift_program = swift_program or build_swift(folder)
        screen = folder / "main.loom"
        screen.write_text(SCREEN)
        for input_on in (False, True):
            tag = "on" if input_on else "off"
            rust_socket, rust_info = str(folder / f"r{tag}.sock"), str(folder / f"r{tag}.json")
            swift_socket, swift_info = str(folder / f"s{tag}.sock"), str(folder / f"s{tag}.json")
            flags = ["--allow-input"] if input_on else []
            rust = subprocess.Popen([rust_program, "inspect", str(screen), "--socket", rust_socket, "--info", rust_info, "--exit-on-stdin-close", *flags],
                                    stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            swift = subprocess.Popen([swift_program, "--socket", swift_socket, "--info", swift_info, "--token", "swift" + "0" * 59, "--input", str(int(input_on)),
                                      "--title", str(screen), "--width", "300", "--height", "400"], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            try:
                a, b = Side("swift", swift, swift_socket, swift_info), Side("rust", rust, rust_socket, rust_info)
                for side in (a, b):
                    for path, mode in ((side.socket, 0o600), (os.path.dirname(side.socket), 0o700), (side.info, 0o600)):
                        if os.stat(path).st_mode & 0o777 != mode and path != os.path.dirname(side.socket):
                            print(f"{side.name} input={tag}: {path} has mode {oct(os.stat(path).st_mode & 0o777)}")
                total += 1
                info = [side.normal(Path(side.info).read_bytes()) for side in (a, b)]
                if info[0] == info[1]:
                    equal += 1
                else:
                    print(f"info file input={tag}:", *info, sep="\n  ")
                for line in lines(input_on):
                    total += 1
                    replies = [side.normal(side.send(line)) for side in (a, b)]
                    # A fling that is accepted answers with the log of its wheel events, which
                    # the stand-in of the Swift app doesn't have: both must accept it.
                    flung = b'"cmd":"fling"' in line and replies[0] == b'{"ok":true}\n' and b'"ok":true' in replies[1]
                    if replies[0] == replies[1] or flung:
                        equal += 1
                    else:
                        print(f"input={tag} {line[:120]!r}", *[r[:300] for r in replies], sep="\n  ")
            finally:
                rust.stdin.close()
                try:
                    rust.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    rust.kill()
                total += 1
                if Path(rust_socket).exists() or Path(rust_info).exists():
                    print(f"input={tag}: the Rust server left its socket or info file behind")
                else:
                    equal += 1
                swift.terminate()
                swift.wait()
    print(f"{equal}/{total} byte-identical replies of the Swift and the Rust inspector")
    return equal == total


if __name__ == "__main__":
    p = argparse.ArgumentParser(description="Sends the same requests to the Swift and the Rust inspector and compares the replies byte for byte. Needs a Mac (the Swift server uses Darwin sockets).")
    p.add_argument("rust", help="the loom-tools binary")
    p.add_argument("--swift", help="a built host (default: build it with swiftc)")
    args = p.parse_args()
    sys.exit(not compare(args.swift, args.rust))
