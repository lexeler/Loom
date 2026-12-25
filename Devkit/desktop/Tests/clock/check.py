import pathlib
import subprocess
import sys
import threading

NEEDED = {"slept": 1, "tick": 10, "now": 10, "second": 10}


def main(app):
    program = pathlib.Path(app) / "LoomDesktop"
    screen = pathlib.Path(__file__).with_name("clock.loom")
    found = dict.fromkeys(NEEDED, 0)
    enough = threading.Event()

    def read(stream):
        for line in stream:
            if "event " in line:
                name = line.split("event ", 1)[1].split("(", 1)[0]
                if name in found:
                    found[name] += 1
                    if all(found[key] >= count for key, count in NEEDED.items()):
                        enough.set()

    process = subprocess.Popen([program, screen, "--verbose"], stderr=subprocess.PIPE, encoding="utf-8")
    reader = threading.Thread(target=read, args=(process.stderr,), daemon=True)
    reader.start()
    passed = enough.wait(30) and process.poll() is None
    process.kill()
    process.wait()
    reader.join(5)
    print("runs" if passed else "STANDS", *(f"{name}={count}" for name, count in found.items()))
    return not passed


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
