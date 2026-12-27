import contextlib
import io
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import survey


class SurveyTests(unittest.TestCase):
    def compare(self, field=None):
        calls = 0

        def run(*args, **kwargs):
            nonlocal calls
            side = calls % 2
            calls += 1
            summary = dict(screens=1, cases=1, actions=1, findings=0,
                           unavailable=0, seconds=0.01 if side == 0 else 0.25)
            if side and field == "actions":
                summary["actions"] = 2
            prefix = "a finding\n" if side and field == "finding" else ""
            output = (prefix + json.dumps(summary) + "\n").encode()
            return subprocess.CompletedProcess(
                args, 1 if side and field == "exit" else 0, output,
                b"different stderr" if side and field == "stderr" else b"")

        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            log = root / "diff.jsonl"
            output = io.StringIO()
            with patch.object(survey.subprocess, "run", run), contextlib.redirect_stdout(output):
                accepted = survey.compare(root / "cli", root / "desktop", root / "rust", log)
            return accepted, output.getvalue(), log.read_text(encoding="utf-8").splitlines()

    def test_only_elapsed_time_differs(self):
        accepted, output, differences = self.compare()
        self.assertTrue(accepted)
        self.assertIn("0/10 identical, 10/10 equal excluding elapsed seconds", output)
        self.assertEqual(differences, [])

    def test_real_differences_still_fail(self):
        for field in ("actions", "finding", "exit", "stderr"):
            with self.subTest(field=field):
                accepted, output, differences = self.compare(field)
                self.assertFalse(accepted)
                self.assertIn("0/10 equal excluding elapsed seconds", output)
                self.assertEqual(len(differences), 10)


if __name__ == "__main__":
    unittest.main()
