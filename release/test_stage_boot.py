import hashlib
from pathlib import Path
import subprocess
import sys
import unittest

import export_update as export
import test_apply_update as fixture

KERNEL = 'boot/vmlinuz-rockpi4'
INIT = 'boot/initramfs-rockpi4'
LOOP = 'boot/modloop-rockpi4'


class Refresh(unittest.TestCase):
    def setUp(self):
        base = fixture.Stage()
        self.addCleanup(base.doCleanups)
        base.setUp()
        self.source, self.output, self.fat = base.source, base.output, base.fat
        self.staged = self.source.parent / 'set'
        self.sums = self.staged / 'SHA256SUMS'
        self.original = fixture.payload('6.18.68-0-rockpi4') | base.keep
        self.files = {KERNEL: self.original[KERNEL], INIT: b'new init', LOOP: b'new loop',
                      export.DTB: self.original[export.DTB]}
        for name, data in self.files.items():
            path = self.staged / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
        self.sums.write_bytes(b''.join(f'{hashlib.sha256(data).hexdigest()}  {name}\n'.encode()
                                        for name, data in self.files.items()))
        self.before = fixture.digest(self.source)

    def run_stage(self, source_hash=None, sums_hash=None, version='3.24.4'):
        return subprocess.run([sys.executable, '-B', Path(__file__).with_name('stage_boot.py'),
                               self.source, self.staged, self.output, '--alpine-version', version,
                               '--source-sha256', source_hash or self.before,
                               '--sums-sha256', sums_hash or fixture.digest(self.sums)],
                              text=True, capture_output=True)

    def reject(self, message, **kwargs):
        result = self.run_stage(**kwargs)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(message, result.stderr)
        self.assertFalse(self.output.exists())

    def test_wrong_release(self):
        self.reject('Alpine version mismatch', version='3.25.1')

    def test_trust(self):
        self.reject('source size or SHA-256 mismatch', source_hash='0' * 64)
        self.reject('SHA256SUMS size or SHA-256 mismatch', sums_hash='0' * 64)
        (self.staged / LOOP).write_bytes(b'tampered')
        self.reject(LOOP + ' size or SHA-256 mismatch')

    def test_exact_manifest(self):
        records = self.sums.read_bytes().splitlines(keepends=True)
        for lines in (records[:-1], records + records[:1], records[::-1], records[:3] + records[:1]):
            self.sums.write_bytes(b''.join(lines))
            self.reject('invalid SHA256SUMS')

    def test_existing_output(self):
        self.output.symlink_to(self.source)
        self.assertNotEqual(self.run_stage().returncode, 0)
        self.assertTrue(self.output.is_symlink())
        self.assertEqual(fixture.digest(self.source), self.before)

    def test_nonregular_inputs(self):
        link = self.source.with_suffix('.link')
        link.symlink_to(self.source)
        self.source = link
        self.reject('regular file required')
        self.source = link.resolve()
        staged_init = self.staged / INIT
        staged_init.unlink()
        staged_init.symlink_to(self.source)
        self.reject('regular file required')

    def test_linked_directory(self):
        boot = self.staged / 'boot'
        boot.symlink_to(boot.rename(self.staged / 'other'))
        self.reject('directory required')

    def test_wrong_kernel_or_dtb(self):
        for name in (KERNEL, export.DTB):
            fixture.put(self.fat, name, b'different')
            self.reject('kernel or DTB mismatch', source_hash=fixture.digest(self.source))
            fixture.put(self.fat, name, self.original[name])

    def test_missing_pair_member(self):
        subprocess.run(['mdel', '-i', self.fat, '::/' + LOOP], check=True)
        self.reject('incomplete release', source_hash=fixture.digest(self.source))

    def test_firmware_notices(self):
        for name in sorted(export.LICENSE_DIRS):
            subprocess.run(['mmd', '-i', self.fat, '::/' + name], check=True)
        for name in export.LICENSE_FILES:
            fixture.put(self.fat, name, name.encode())
        result = self.run_stage(source_hash=fixture.digest(self.source))
        self.assertEqual(result.returncode, 0, result.stderr)
        for name in export.LICENSE_FILES:
            self.assertEqual(fixture.get(f'{self.output}@@{fixture.OFFSET}', name), name.encode())
        self.output.unlink()
        subprocess.run(['mdel', '-i', self.fat, '::/' + export.LICENSE_ROOT + '/NOTICE'], check=True)
        self.reject('incomplete firmware licenses', source_hash=fixture.digest(self.source))

    def test_refresh_only_pair(self):
        (self.staged / fixture.CONFIG).write_bytes(b'not authenticated')
        result = self.run_stage()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip(), fixture.digest(self.output))
        self.assertEqual(self.before, fixture.digest(self.source))
        for name, data in (self.original | self.files).items():
            self.assertEqual(fixture.get(f'{self.output}@@{fixture.OFFSET}', name), data, name)
        with self.source.open('rb') as src, self.output.open('rb') as out:
            self.assertEqual(src.read(fixture.OFFSET), out.read(fixture.OFFSET))
            src.seek(-512, 2)
            out.seek(-512, 2)
            self.assertEqual(src.read(), out.read())


if __name__ == '__main__':
    unittest.main()
