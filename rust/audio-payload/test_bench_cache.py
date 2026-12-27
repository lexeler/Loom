import contextlib
import io
from pathlib import Path
import runpy
import subprocess
import tempfile
import unittest
from unittest.mock import patch
import wave


class BenchmarkCacheTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.out = Path(temporary.name)
        self.codec_calls = []
        self.measured = []

    def run_bench(self, seconds, fail_encoding=False):
        self.measured = []

        def run(command, **kwargs):
            if command[0] == "ffmpeg":
                source, target = Path(command[5]), Path(command[-1])
                self.codec_calls.append((source, target))
                if fail_encoding:
                    target.write_bytes(b"partial conversion")
                    raise subprocess.CalledProcessError(1, command)
                target.write_bytes(source.read_bytes())
            elif command[0] == "taskset":
                path = Path(command[-2])
                with wave.open(str(path)) as sound:
                    self.measured.append((path, sound.getnframes()))
                return subprocess.CompletedProcess(command, 0, stdout="median 1 best 1 worst 1 peak 1")
            return subprocess.CompletedProcess(command, 0)

        script = Path(__file__).with_name("bench.py")
        arguments = [str(script), str(self.out), "--seconds", str(seconds), "--runs", "1", "--repeats", "1", "--only", " tones$"]
        with patch("sys.argv", arguments), patch("subprocess.run", side_effect=run), \
             patch("os.sched_getaffinity", return_value={0}, create=True), contextlib.redirect_stdout(io.StringIO()):
            runpy.run_path(str(script), run_name="__main__")
        self.assertEqual(len(self.measured), 18)
        self.assertTrue(all(frames == seconds * 44100 for _, frames in self.measured))
        return [path for path, _ in self.measured]

    def test_duration_changes_source_and_every_variant_but_reuses_matching_cache(self):
        one = self.run_bench(1)
        one_sources = {source for source, _ in self.codec_calls}
        self.assertEqual(len(self.codec_calls), 9)
        two = self.run_bench(2)
        two_sources = {source for source, _ in self.codec_calls[9:]}
        self.assertEqual(len(self.codec_calls), 18)
        self.assertTrue(one_sources.isdisjoint(two_sources))
        self.assertTrue(set(one).isdisjoint(two))
        self.assertEqual(self.run_bench(1), one)
        self.assertEqual(self.run_bench(2), two)
        self.assertEqual(len(self.codec_calls), 18)

    def test_failed_conversion_is_not_cached(self):
        with self.assertRaises(subprocess.CalledProcessError):
            self.run_bench(1, fail_encoding=True)
        self.run_bench(1)
        self.assertEqual(len(self.codec_calls), 10)

    def test_failed_wave_write_is_not_cached(self):
        write = Path.write_bytes

        def fail_wave(path, data):
            if path.name == "tones.wav":
                write(path, b"partial wave")
                raise OSError("write interrupted")
            return write(path, data)

        with patch.object(Path, "write_bytes", autospec=True, side_effect=fail_wave):
            with self.assertRaises(OSError):
                self.run_bench(1)
        self.run_bench(1)
        self.assertEqual(len(self.codec_calls), 9)


if __name__ == "__main__":
    unittest.main()
