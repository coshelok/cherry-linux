"""Cross build preflight tests, independent of the host's source cache."""
from pathlib import Path
import os
import subprocess
import tempfile
import unittest

PROJECT = Path(__file__).resolve().parents[1]
SCRIPT = PROJECT / 'scripts/toolchain.sh'


class ToolchainTests(unittest.TestCase):
    def invoke(self, out, action):
        return subprocess.run(['bash', str(SCRIPT), action], capture_output=True,
                              env=dict(os.environ, BUILD_DIR=str(out), OFFLINE='1',
                                       SOURCES_DIR=str(out/'sources')), text=True, timeout=15)

    def test_pins_match_recipes(self):
        names = set()
        for line in (PROJECT/'scripts/toolchain.inputs').read_text().splitlines():
            if line.startswith('#') or not line:
                continue
            algorithm, digest, url = line.split()
            self.assertTrue(url.startswith('https://'))
            self.assertRegex(digest, '^[0-9a-f]+$')
            self.assertEqual(len(digest), {'sha256': 64, 'sha512': 128, 'md5': 32}[algorithm])
            if algorithm == 'md5':
                self.assertTrue(url.startswith('https://www.linuxfromscratch.org/patches/lfs/13.1/glibc-'))
            name = url.rsplit('/', 1)[1]
            self.assertNotIn(name, names)
            names.add(name)
            self.assertIn(name.removesuffix('.tar.xz'), SCRIPT.read_text())
        self.assertEqual(len(names), 9)

    def test_offline_lists_all_missing_inputs(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp)
            result = self.invoke(out, 'check')
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(result.stderr.count('Missing:'), 9)
            self.assertFalse((out/'toolchain').exists())
            self.assertFalse(list(out.glob('.bootstrap.*')))

    def test_rejects_bad_source_preserving_existing_outputs(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp)
            (out/'sources').mkdir()
            (out/'sources/linux-7.0.10.tar.xz').write_bytes(b'truncated')
            (out/'kernel-api').mkdir()
            previous = out/'kernel-api/previous'
            previous.write_text('old')
            result = self.invoke(out, 'headers')
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('Checksum mismatch', result.stderr)
            self.assertEqual(previous.read_text(), 'old')
            self.assertFalse(list(out.glob('.bootstrap.*')))

    def test_explicit_missing_toolchain_never_falls_back_to_host(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp)
            result = subprocess.run(['bash', str(PROJECT/'build.sh')], cwd=PROJECT,
                                    env=dict(os.environ, BUILD_DIR=str(out/'out'),
                                             CHERRY_TOOLCHAIN_DIR=str(out)), timeout=10,
                                    capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('Incomplete or relocated cross toolchain', result.stderr)
            self.assertFalse((out/'out').exists())
