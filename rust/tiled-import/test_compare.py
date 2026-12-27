import base64
import gzip
from pathlib import Path
import runpy
import struct
import sys
import tempfile
import unittest
from unittest.mock import patch


class ReplayTests(unittest.TestCase):
    def test_empty_map_and_external_tileset_fields_survive_replay(self):
        script = Path(__file__).with_name('compare.py')
        tilemap = base64.b64encode(b'{"width":1,"height":1,"tilewidth":1,"tileheight":1,'
                                   b'"tilesets":[{"firstgid":1,"source":"../tiles/a.tsj"}]}')
        asset = base64.b64encode(b'{"tilewidth":1,"tileheight":1}')
        rows = [tilemap, tilemap + b' ', b' ' + asset, tilemap + b' ' + asset]
        expected = b'\n'.join(rows) + b'\n'
        with tempfile.TemporaryDirectory() as out:
            replay = Path(out) / 'maps.gz'
            replay.write_bytes(gzip.compress(b'\r\n'.join(rows)))
            swift = b'AQ==\n' * len(rows)
            rust = (struct.pack('<Q', 1) + b'\x01') * len(rows)
            with patch.object(sys, 'argv', [str(script), out, '--replay', str(replay)]), \
                    patch('subprocess.check_output', side_effect=[swift, rust, swift]) as drivers:
                runpy.run_path(str(script), run_name='__main__')
            self.assertEqual([call.kwargs['input'] for call in drivers.call_args_list], [expected] * 3)


if __name__ == '__main__':
    unittest.main()
