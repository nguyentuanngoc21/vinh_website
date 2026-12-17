import gzip
import json
from pathlib import Path
import tempfile
import unittest
from prepare_release import prepare


class PrepareTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.release = self.root / 'input'
        self.build = self.release / 'builds/unified/Build'
        self.build.mkdir(parents=True)
        manifest = {'name': 'Test'}
        for key, name, raw in [('loader', 'test.loader.js.gz', b'loader'),
                               ('framework', 'test.framework.js.gz', b'framework'),
                               ('data', 'test.data.gz', b'data'),
                               ('wasm', 'test.wasm.gz', b'\x00asmtest')]:
            (self.build / name).write_bytes(gzip.compress(raw, mtime=0))
            manifest[key] = 'Build/' + name
        (self.build.parent / 'build.json').write_text(json.dumps(manifest))
        (self.build / 'obsolete.data').write_bytes(b'old')
        (self.release / 'data').mkdir()
        (self.release / 'data/hub.sqlite').write_bytes(b'private')
        (self.release / '.env').write_text('secret')
        (self.release / 'portraits').mkdir()
        (self.release / 'portraits/test.png').write_bytes(b'image')

    def test_exports_referenced_files_only_and_correct_headers(self):
        result = prepare(self.release, self.root / 'gzip', 'release-1')
        self.assertEqual(len(result['files']), 5)
        wasm = next(f for f in result['files'] if '.wasm' in f['key'])
        self.assertEqual(wasm['contentType'], 'application/wasm')
        self.assertEqual(wasm['contentEncoding'], 'gzip')
        keys = [f['key'] for f in result['files']]
        self.assertFalse(any('obsolete' in key or 'sqlite' in key or '.env' in key for key in keys))

    def test_identity_export_decompresses_and_rewrites_urls(self):
        output = self.root / 'identity'
        result = prepare(self.release, output, 'release-1', 'identity', 'https://assets.example/releases/1/')
        build = json.loads((output / 'build.cdn.json').read_text())
        self.assertEqual(build['wasm'], 'https://assets.example/releases/1/unified/Build/test.wasm')
        self.assertEqual((output / 'assets/unified/Build/test.wasm').read_bytes(), b'\x00asmtest')
        self.assertTrue(all(f['contentEncoding'] is None for f in result['files']))

    def test_refuses_existing_output(self):
        prepare(self.release, self.root / 'output', 'release-1')
        with self.assertRaises(ValueError):
            prepare(self.release, self.root / 'output', 'release-1')

    def test_refuses_escaping_manifest(self):
        p = self.build.parent / 'build.json'
        data = json.loads(p.read_text())
        data['data'] = '../../data/hub.sqlite'
        p.write_text(json.dumps(data))
        with self.assertRaises(ValueError):
            prepare(self.release, self.root / 'output', 'release-1')

    def test_invalid_gzip_never_produces_ready_manifest(self):
        (self.build / 'test.wasm.gz').write_bytes(b'broken')
        with self.assertRaises(OSError):
            prepare(self.release, self.root / 'output', 'release-1')
        self.assertFalse((self.root / 'output/release.json').exists())

    def test_refuses_output_inside_source_and_insecure_base_url(self):
        with self.assertRaises(ValueError):
            prepare(self.release, self.release / 'output', 'release-1')
        with self.assertRaises(ValueError):
            prepare(self.release, self.root / 'output', 'release-1', base_url='http://assets.example/')


if __name__ == '__main__':
    unittest.main()
