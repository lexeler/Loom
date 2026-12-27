import contextlib
import io
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import project


class ProjectProofTests(unittest.TestCase):
    def compare(self, replies):
        original = Path.write_text
        calls = []

        def write(path, content, encoding=None, **kwargs):
            return original(path, content, encoding=encoding or "cp1251", **kwargs)

        def run(args, **kwargs):
            game = Path(args[-1])
            calls.append(args)
            self.assertEqual((game / "nested/é.loom").read_bytes(), 'Text("🌍")'.encode("utf-8"))
            self.assertEqual((game / "test.loom").read_bytes(), b'Button("Save") { emit("saved") }.id("save")')
            self.assertEqual((game.parent / "other.loom").read_bytes(), b'Text("PRIVATE")')
            return subprocess.CompletedProcess(args, 0, replies[len(calls) - 1], b"")

        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            log = root / "diff"
            with patch.object(Path, "write_text", write), patch.object(project.subprocess, "run", run), contextlib.redirect_stdout(io.StringIO()):
                result = project.compare(root / "cli", root / "desktop", root / "rust", log)
            self.assertEqual(len(calls), 2)
            return result, log.read_text(encoding="utf-8")

    def test_unicode_fixture_uses_utf8_in_legacy_locale(self):
        result, log = self.compare([b'{"result":"saved"}\n'] * 2)
        self.assertTrue(result)
        self.assertEqual(log, "")

    def test_existing_output_checks_are_preserved(self):
        for reply in (b'{"result":"PRIVATE saved"}\n', b'{"result":"other"}\n'):
            with self.subTest(reply=reply):
                result, _ = self.compare([reply] * 2)
                self.assertFalse(result)
        result, log = self.compare([b'{"result":"saved"}\n', b'{"result":"different saved"}\n'])
        self.assertFalse(result)
        self.assertTrue(log)


if __name__ == "__main__":
    unittest.main()
