import hashlib
import importlib.util
import pathlib
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('model_downloads', pathlib.Path(__file__).parents[1] / 'models/model_downloads.py')
downloads = importlib.util.module_from_spec(spec)
spec.loader.exec_module(downloads)


class ModelDownloads(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = pathlib.Path(self.directory.name)
        self.body = b'verified model'
        self.item = {'path': 'weight.bin', 'size': len(self.body), 'oid': hashlib.sha1(
            b'blob ' + str(len(self.body)).encode() + b'\0' + self.body).hexdigest()}

    def test_same_size_corruption_does_not_pass_git_or_lfs_hashes(self):
        path = self.root / 'model'
        path.write_bytes(self.body)
        self.assertTrue(downloads.valid(path, self.item))
        lfs = dict(self.item, lfs={'oid': hashlib.sha256(self.body).hexdigest()})
        self.assertTrue(downloads.valid(path, lfs))
        path.write_bytes(b'x' * len(self.body))
        self.assertFalse(downloads.valid(path, self.item))
        self.assertFalse(downloads.valid(path, lfs))

    def test_offline_install_uses_verified_cache(self):
        cached, target = self.root / 'cache', self.root / 'installed'
        cached.write_bytes(self.body)
        downloads.fetch('https://fixture.invalid/model', target, self.item, cached=cached, offline=True)
        self.assertEqual(target.read_bytes(), self.body)
        self.assertEqual(set(self.root.iterdir()), {cached, target})

    def test_failed_fetch_preserves_target_and_cleans_owned_temporary_file(self):
        target = self.root / 'installed'
        target.write_bytes(b'x' * len(self.body))
        with patch.object(downloads.urllib.request, 'urlopen', side_effect=OSError('offline')):
            with self.assertRaises(OSError):
                downloads.fetch('https://fixture.invalid/model', target, self.item)
        self.assertEqual(target.read_bytes(), b'x' * len(self.body))
        self.assertEqual(list(self.root.iterdir()), [target])

    def test_paths_cannot_escape_the_model_directory(self):
        for value in ['/outside', '../outside', 'nested/../../outside']:
            with self.assertRaises(ValueError):
                downloads.relative_path(value)
        self.assertEqual(str(downloads.relative_path('nested/weight.bin')), 'nested/weight.bin')


if __name__ == '__main__':
    unittest.main()
