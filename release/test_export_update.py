import gzip
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tarfile
import tempfile
import unittest

import export_update as update


class Inventory(unittest.TestCase):
    def test_reject_unsafe_or_unexpected(self):
        for name in ('../boot.scr', '/boot.scr', 'boot/../a.dtb', 'boot//x',
                     'boot/dtbs-rockpi4/../../x.dtb', 'boot/secret.key', 'boot/rockpi4.txt.bak',
                     'apks/aarch64/user.apkovl.tar.gz', 'boot/overlays/local.dtbo',
                     'apks/aarch64/u-boot-rockpi4-1-r0.apk', 'boot\\etc', 'boot.scr\n'):
            with self.subTest(name=name), self.assertRaises(ValueError):
                update.inventory('::/' + name + '\n', '1-0-rockpi4')


    def test_licenses(self):
        root = 'licenses/rockpi4b-plus-firmware'
        files = {root + '/' + n for n in ('LICENSE.rockchip', 'LICENSE.rkwifibt', 'NOTICE')}
        dirs = {'licenses', root}
        prefix = ''.join(f'::/{n}/\n' for n in dirs)

        def inventory(names):
            return update.inventory(prefix + ''.join(f'::/{n}\n' for n in names), '1-0-rockpi4')

        self.assertEqual(inventory(files), (dirs, files))
        for invalid in [set(), files | {root + '/extra'}, *(files - {n} for n in files)]:
            with self.subTest(names=invalid), self.assertRaises(ValueError):
                inventory(invalid)

    def test_layout(self):
        listing = '::/boot/\n::/boot/rockpi4.scr\n::/u-boot/\n::/' + update.LOADER + '\n'
        self.assertEqual(update.inventory(listing, '1-0-rockpi4'), ({'boot'}, {'boot/rockpi4.scr'}))
        for extra in ('::/boot/rockpi4.scr', '::/BOOT/', '::/apks/.boot_repository'):
            with self.assertRaises(ValueError):
                update.inventory(listing + extra, '1-0-rockpi4')

    def test_bad_images(self):
        with tempfile.TemporaryDirectory() as td:
            stem = Path(td) / 'alpine-rock-pi-4b-plus-3.24.4-aarch64'
            image = Path(str(stem) + '.img.gz')
            output = Path(td) / 'update.tar'
            manifest = Path(str(stem) + '.manifest.json')
            raw = b'not a disk'
            image.write_bytes(gzip.compress(raw))
            info: dict = dict(architecture='aarch64', alpine_version='3.24.4', kernel_release='1-0-rockpi4')
            for key, data in [('compressed', image.read_bytes()), ('image', raw)]:
                info[key] = {'bytes': len(data), 'sha256': hashlib.sha256(data).hexdigest()}
            for key in ('compressed', 'image'):
                for field, wrong in [('sha256', '0' * 64), ('bytes', 1)]:
                    bad = dict(info, **{key: dict(info[key], **{field: wrong})})
                    manifest.write_text(json.dumps(bad))
                    with self.assertRaisesRegex(ValueError, key):
                        update.export(image, output)
                    self.assertFalse(output.exists())
            manifest.write_text('{"image": {},' + json.dumps(info)[1:])
            with self.assertRaisesRegex(ValueError, 'duplicate'):
                update.export(image, output)
            manifest.write_text(json.dumps(info))
            with self.assertRaisesRegex(ValueError, 'partition'):
                update.export(image, output)
            output.write_bytes(b'keep')
            with self.assertRaises(FileExistsError):
                update.export(image, output)
            self.assertEqual(output.read_bytes(), b'keep')

    @unittest.skipUnless(os.getenv('TEST_IMAGE'), 'set TEST_IMAGE to a trusted .img.gz')
    def test_real_image(self):
        image = Path(os.environ['TEST_IMAGE'])
        with tempfile.TemporaryDirectory() as td:
            output = Path(td) / 'update.tar'
            digest = update.export(image, output)
            with output.open('rb') as f:
                self.assertEqual(hashlib.file_digest(f, 'sha256').hexdigest(), digest)
            with tarfile.open(output, 'r:') as tar:
                members = tar.getmembers()
                names = {m.name for m in members}
                self.assertEqual(len(names), len(members))
                self.assertTrue(all(m.isdir() or m.isfile() for m in members))
                self.assertTrue(all(n in ('.alpine-release', 'boot.scr', 'SHA256SUMS', 'boot', 'apks')
                                    or n in update.LICENSE_DIRS | update.LICENSE_FILES
                                    or n.startswith(('boot/', 'apks/')) for n in names))
                if names & update.LICENSE_DIRS:
                    self.assertTrue(update.LICENSE_DIRS | update.LICENSE_FILES <= names)
                self.assertTrue({'boot.scr', '.alpine-release', 'apks/.boot_repository',
                                 'boot/rockpi4.scr', 'boot/modloop-rockpi4', 'apks/aarch64/APKINDEX.tar.gz'} <= names)
                self.assertTrue(any(n.endswith('.apk') for n in names))
                self.assertFalse(any('..' in n.split('/') or 'u-boot' in n for n in names))
            root = Path(td) / 'source'
            root.mkdir()
            subprocess.run(['busybox', 'tar', '-xf', output], cwd=root, check=True)
            sums = (root / 'SHA256SUMS').read_text().splitlines()
            self.assertEqual(sorted(s[66:] for s in sums), sorted(m.name for m in members
                                                                   if m.isfile() and m.name != 'SHA256SUMS'))
            subprocess.run(['busybox', 'sha256sum', '-cs', 'SHA256SUMS'], cwd=root, check=True)
            (root / 'boot.scr').write_bytes(b'changed')
            self.assertNotEqual(subprocess.run(['busybox', 'sha256sum', '-cs', 'SHA256SUMS'], cwd=root,
                                                stderr=subprocess.PIPE).returncode, 0)
            print(image.name, digest, len(sums), 'payload files')


if __name__ == '__main__':
    unittest.main()
