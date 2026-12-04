"""Verify the publication gate with synthetic data in isolated repositories."""
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

CHECKER = Path(__file__).resolve().parents[1] / 'scripts/check-publication.py'


class PublicationTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='publication-test-')
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        subprocess.run(['git', 'init', '-q', str(self.root)], check=True)

    def check(self, name, data):
        path = self.root / name
        path.write_bytes(data)
        subprocess.run(['git', '-C', str(self.root), 'add', '-f', name], check=True)
        return subprocess.run([sys.executable, str(CHECKER)], cwd=self.root,
                              capture_output=True, timeout=10)

    def test_safe_example_passes(self):
        result = self.check('README.md', b'Synthetic Contact@Example.com\n')
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_sensitive_patterns_block_without_echoing_values(self):
        samples = [b'sk-' + b'A' * 32, b'tunnel_' + b'b' * 32,
                   b'/Users' + b'/synthetic-owner/private',
                   b'private-person' + b'@private.invalid',
                   b'-----BEGIN ' + b'PRIVATE KEY-----']
        for sample in samples:
            result = self.check('README.md', sample)
            self.assertNotEqual(result.returncode, 0)
            self.assertNotIn(sample, result.stdout + result.stderr)

    def test_unexpected_runtime_file_blocks(self):
        result = self.check('config.json', b'{}')
        self.assertNotEqual(result.returncode, 0)

    def test_scans_index_instead_of_clean_working_copy(self):
        self.check('README.md', b'sk-' + b'B' * 32)
        (self.root / 'README.md').write_text('Safe working copy')
        result = subprocess.run([sys.executable, str(CHECKER)], cwd=self.root,
                                capture_output=True, timeout=10)
        self.assertNotEqual(result.returncode, 0)

    def test_symlink_blocks(self):
        (self.root / 'README.md').symlink_to('/tmp/nonexistent-publication-fixture')
        subprocess.run(['git', '-C', str(self.root), 'add', 'README.md'], check=True)
        result = subprocess.run([sys.executable, str(CHECKER)], cwd=self.root,
                                capture_output=True, timeout=10)
        self.assertNotEqual(result.returncode, 0)


if __name__ == '__main__':
    unittest.main()
