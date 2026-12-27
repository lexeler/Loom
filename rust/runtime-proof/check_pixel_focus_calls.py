import json
from pathlib import Path
import subprocess
import sys
import tempfile

from pixels import page, visible
from replay import prepare


def check_offset(swift, native):
    with tempfile.TemporaryDirectory() as temp:
        root = Path(temp)
        source = root / "offset.loom"
        source.write_text('''ZStack(alignment: .topLeading) {
    Rect().fill("#194673").frame(width: 144, height: 76)
    Rect().fill("#ff5555").frame(width: 20, height: 20).onTap { emit("tap") }.id("first")
    VStack {
        Rect().fill("#ffffff").frame(width: 56, height: 24).onTap { emit("tap") }.id("next")
    }.offset(x: 50, y: 36)
}
''')
        source.with_suffix(".mock.json").write_text(json.dumps(dict(width=160, height=90)))
        source.with_suffix(".test.loom").write_text('''test "Tab follows the drawn position" {
    focus("first")
    key("tab")
}
''')
        compare(swift, native, source)


def check_disabled_time(swift, native):
    with tempfile.TemporaryDirectory() as temp:
        source = Path(temp) / "disabled-time.loom"
        source.write_text('''ZStack {
    Rect().fill("#194673").frame(width: 150, height: 70)
    TimePicker(time: ["hours": 9, "minutes": 30]).disabled(true).frame(width: 100, height: 26)
}
''')
        source.with_suffix(".mock.json").write_text(json.dumps(dict(width=160, height=80)))
        compare(swift, native, source)


def check(swift, native):
    check_offset(swift, native)
    check_disabled_time(swift, native)
    with tempfile.TemporaryDirectory() as temp:
        root = Path(temp)
        source = root / "focus.loom"
        source.write_text('''import api
state name = ""
on send() { api.save(1) }
VStack(spacing: 4) {
    Rect().fill(focusedField == "name" ? "#cc6633" : "#003399").frame(width: 60, height: 20)
    TextField("Name", text: $name).id("name").frame(width: 140, height: 24)
}.frame(width: 160, height: 60)
''')
        source.with_suffix(".libraries.json").write_text(json.dumps(dict(
            name="api", summary="API", functions=[dict(
                name="api.save", parameters=["id"], optional=0, kind="action",
                access="public", summary="Save")])))
        source.with_suffix(".mock.json").write_text(json.dumps(dict(
            width=160, height=60, libraries={"api.save": 1})))
        source.with_suffix(".test.loom").write_text('''test "a field takes the focus after a call" {
    handle("send")
    focus("name")
    expectCall("api.save", count: 1)
    expect(focusedField == "name")
}
''')
        compare(swift, native, source)


def compare(swift, native, source):
    root = source.parent
    bundle = root / "bundles/0"
    subprocess.run([swift, "prepare", source, bundle], check=True)
    row = dict(page=str(source), recorded=True, bundle=str(bundle))
    folder = root / "projection/0"
    folder.mkdir(parents=True)
    prepare(swift, row, folder, root / "telegram/profile")
    result = page(row, swift, native, 60, root)
    if result["status"] != "equal" or not visible(result):
        raise ValueError(result)


if __name__ == "__main__":
    check(*(Path(argument).resolve() for argument in sys.argv[1:]))
