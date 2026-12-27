import runpy
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

SCRIPT = Path(__file__).with_name("compare.py").resolve()
ROOT = SCRIPT.parents[2]
BLOB = "8e6ddd98d4175801ea9a0500df68fea9030390e0"
REVISION = "a161a3227a80528e7664168632847f24fd3495be:Sources/LoomWireBytes/JSONScanner.swift"


class CompilerReached(Exception):
    pass


class ReferenceTests(unittest.TestCase):
    def check_reference(self, use_tree, has_blob, has_history):
        with tempfile.TemporaryDirectory() as folder:
            out = Path(folder)
            other = out / "tree"
            source = other / "Sources/LoomWireBytes"
            source.mkdir(parents=True)
            (source / "JSONScanner.swift").write_bytes(b"not the pinned scanner")

            def run(command, *, cwd=None, check=False, **kwargs):
                if command[0] != "git":
                    raise CompilerReached()
                exists = ((cwd == other and command[1:] == ["cat-file", "blob", BLOB] and has_blob)
                          or (cwd == ROOT and command[1:] == ["show", REVISION] and has_history))
                result = subprocess.CompletedProcess(command, 0 if exists else 128, b"pinned scanner" if exists else b"")
                if check:
                    result.check_returncode()
                return result

            args = [str(SCRIPT), str(out)] + (["--swift-tree", str(other)] if use_tree else [])
            with patch.object(sys, "argv", args), patch.object(sys, "path", sys.path.copy()), patch("subprocess.run", side_effect=run), self.assertRaises(CompilerReached):
                runpy.run_path(str(SCRIPT))
            self.assertEqual((out / "JSONScanner.swift").read_bytes(), b"pinned scanner")

    def test_selected_tree_has_pinned_blob_without_current_history(self):
        self.check_reference(True, True, False)

    def test_selected_tree_has_only_a_different_scanner(self):
        self.check_reference(True, False, True)

    def test_default_uses_original_revision(self):
        self.check_reference(False, False, True)
