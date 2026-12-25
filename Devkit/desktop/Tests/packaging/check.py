import os
import platform
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

LIBRARY = "libloom_gpui.dylib" if sys.platform == "darwin" else "libloom_gpui.so"
TWICE = (sys.platform, platform.machine()) == ("linux", "x86_64")
WEBKIT = sys.platform == "linux" and shutil.which("pkg-config") is not None and subprocess.run(["pkg-config", "--atleast-version=2.40", "webkit2gtk-4.1"]).returncode == 0
ZONES = Path(__file__).resolve().parents[2] / "zoneinfo"
ZONE_FILES = {"zoneinfo64.res", "metaZones.res", "timezoneTypes.res", "windowsZones.res"}


def check(root: Path, env: dict[str, str], release: Path) -> None:
    desktop = root / "desktop"
    env = env.copy()
    env["PATH"] = f"{root}{os.pathsep}{env['PATH']}"
    env["EXPECTED_LIBRARY"] = str(release)
    subprocess.run(["bash", desktop / "package.sh"], env=env, check=True)
    packaged = desktop / "dist" / "LoomDesktop" / LIBRARY
    library = packaged.read_bytes()
    if library != (release / LIBRARY).read_bytes() or b"with-avx2" in library:
        raise AssertionError(packaged)
    copies = packaged.with_name("glibc-hwcaps")
    if not TWICE or env.get("LOOM_HOST_AVX2") == "0":
        if copies.exists():
            raise AssertionError(copies)
    elif b"with-avx2" not in (copies / "x86-64-v3" / LIBRARY).read_bytes():
        raise AssertionError(copies)
    if packaged.with_name("loom-webkit").exists() != WEBKIT:
        raise AssertionError("loom-webkit")
    if packaged.with_name("Phosphor-license.txt").exists() == (sys.platform == "darwin"):
        raise AssertionError("Phosphor-license.txt")
    zones = {file.name for file in packaged.parent.glob("zoneinfo/*.res")}
    if zones != (set() if sys.platform == "darwin" else ZONE_FILES):
        raise AssertionError(zones)


def main() -> None:
    if sys.platform not in ("darwin", "linux"):
        sys.exit("This check supports macOS and Linux.")

    with tempfile.TemporaryDirectory() as work:
        root = Path(work).resolve()
        env = os.environ.copy()
        for key in (
            "CARGO_BUILD_TARGET",
            "CARGO_BUILD_TARGET_DIR",
            "CARGO_TARGET_DIR",
            "LOOM_HOST_AVX2",
            "LOOM_HOST_LIBRARY",
            "RUSTFLAGS",
        ):
            env.pop(key, None)
        env["CARGO_HOME"] = str(root / "cargo-home")
        env["CDPATH"] = "."
        for folder in ("desktop/demo", "desktop/fixtures", "gpui/src", "gpui/fonts", "gpui/symbols", "webkit/src"):
            (root / folder).mkdir(parents=True)
        for name in ("package.sh", "package-library.py"):
            shutil.copy(Path(__file__).resolve().parents[2] / name, root / "desktop")
        shutil.copytree(ZONES, root / "desktop/zoneinfo")
        (root / "desktop/README.md").touch()
        (root / "gpui/fonts/license.txt").touch()
        (root / "gpui/symbols/license.txt").touch()
        (root / "gpui/unicode-license.txt").touch()
        (root / "gpui/src/lib.rs").write_text(
            '#[used]\nstatic BUILT: [u8; 9] = if cfg!(target_feature = "avx2") '
            '{ *b"with-avx2" } else { *b"for-every" };\n'
        )
        (root / "gpui/Cargo.toml").write_text(
            '[package]\nname = "loom-gpui"\nversion = "0.1.0"\nedition = "2024"\n'
            "[features]\ncapture = []\ndesktop = []\npipewire-camera = []\n"
        )
        (root / "webkit/src/main.rs").write_text("fn main() {}\n")
        (root / "webkit/Cargo.toml").write_text(
            '[package]\nname = "loom-webkit"\nversion = "0.1.0"\nedition = "2024"\n'
        )
        for crate in ("gpui", "webkit"):
            subprocess.run(
                ["cargo", "generate-lockfile", "--offline"],
                cwd=root / crate,
                env=env,
                check=True,
            )
        swift = root / "swift"
        swift.write_text(
            "#!/bin/sh\nset -eu\n"
            'test "${LOOM_HOST_LIBRARY:-$PWD/../gpui/target/release}" -ef "$EXPECTED_LIBRARY"\n'
            "touch LoomDesktop\npwd\n"
        )
        swift.chmod(0o755)
        gpui = root / "gpui"
        default = gpui / "target/release"
        check(root, env, default)
        check(root, env | {"LOOM_HOST_AVX2": "0"}, default)
        (default / LIBRARY).write_bytes(b"stale")
        for target in (str(root / "external target"), "relative target"):
            check(root, env | {"CARGO_TARGET_DIR": target}, gpui / target / "release")

        config = gpui / ".cargo/config.toml"
        config.parent.mkdir()
        config.write_text('[build]\ntarget-dir = "configured target"\n')
        output = gpui / "configured target"
        check(root, env, output / "release")
        (output / "release" / LIBRARY).write_bytes(b"stale")
        version = subprocess.check_output(["rustc", "-vV"], env=env, text=True)
        host = next(line.split()[1] for line in version.splitlines() if line.startswith("host: "))
        target_env = env | {"CARGO_BUILD_TARGET": host}
        check(root, target_env, output / host / "release")
        check(root, target_env, output / host / "release")


if __name__ == "__main__":
    main()
