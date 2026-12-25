import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[1] / "loom-check.sh"


class LoomCheck(unittest.TestCase):
    def test_find_failure_makes_the_check_fail(self) -> None:
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            for name, status in (("find", 2), ("loomc", 0)):
                command = root / name
                command.write_text(f"#!/bin/sh\nexit {status}\n", encoding="utf-8")
                command.chmod(0o755)
            environment = {
                **os.environ,
                "PATH": f"{root}{os.pathsep}{os.environ['PATH']}",
                "LOOMC": str(root / "loomc"),
            }
            result = subprocess.run(
                ["bash", str(SCRIPT), str(root)],
                env=environment,
                check=False,
            )
            self.assertNotEqual(result.returncode, 0)

    def test_linked_folder_runs_its_tests(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work).resolve()
            (root / "widget").mkdir()
            (root / "widget" / "counter.test.loom").touch()
            (root / "linked").symlink_to(root / "widget", target_is_directory=True)
            log = root / "commands"
            loomc = root / "loomc"
            loomc.write_text('#!/bin/sh\necho "$1 $2" >> "$LOOM_TEST_LOG"\n', encoding="utf-8")
            loomc.chmod(0o755)
            environment = {**os.environ, "LOOMC": str(loomc), "LOOM_TEST_LOG": str(log)}
            subprocess.run(["bash", str(SCRIPT), "linked"], cwd=root, env=environment, check=True)
            self.assertEqual(log.read_text().splitlines(),
                             [f"{command} {root / 'widget'}" for command in ("check", "test")])

    def test_relative_paths_given_to_loomc(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work).resolve()
            for folder in ("widget", "profile", "other/widget", "other/profile", "-widget", "-profile", "-"):
                (root / folder).mkdir(parents=True)
            for folder in ("widget", "-widget", "-"):
                (root / folder / "counter.test.loom").touch()
            for library in ("profile/host.json", "-profile/host.json", "-host.json", "-/host.json"):
                (root / library).touch()
            log = root / "args.jsonl"
            loomc = root / "loomc"
            loomc.write_text(
                "#!/usr/bin/env python3\n"
                "import json, os, sys\n"
                "with open(os.environ['LOOM_TEST_LOG'], 'a') as log:\n"
                "    log.write(json.dumps(sys.argv[1:]) + '\\n')\n"
            )
            loomc.chmod(0o755)
            environment = {
                **os.environ,
                "CDPATH": f"other{os.pathsep}.",
                "LOOMC": str(loomc),
                "LOOM_TEST_LOG": str(log),
            }
            for folder, profile, library in (
                ("widget", "profile", "profile/host.json"),
                ("-widget", "profile", "profile/host.json"),
                ("widget", "-profile", "profile/host.json"),
                ("widget", "profile", "-profile/host.json"),
                ("widget", "profile", "-host.json"),
                ("-", "-", "-/host.json"),
            ):
                with self.subTest(folder=folder, profile=profile, library=library):
                    log.write_text("")
                    subprocess.run(
                        ["bash", str(SCRIPT), folder, "--profile", profile,
                         "--library", library],
                        cwd=root, env=environment, check=True,
                    )
                    args = ["--profile", str(root / profile),
                            "--library", str(root / library), "--trust", "user"]
                    self.assertEqual(
                        [json.loads(line) for line in log.read_text().splitlines()],
                        [[command, str(root / folder), *args] for command in ("check", "test")],
                    )


if __name__ == "__main__":
    unittest.main()
