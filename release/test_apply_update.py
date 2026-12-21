import hashlib
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tarfile
import tempfile
import unittest

import export_update as export

OFFSET = 32768 * 512
VERSION = 'alpine-rock-pi-4b-plus-3.24.4 '
CONFIG = 'boot/rockpi4.txt'


def digest(path):
    with path.open('rb') as f:
        return hashlib.file_digest(f, 'sha256').hexdigest()


def put(fat, name, data):
    subprocess.run(['mcopy', '-o', '-i', fat, '-', '::/' + name], input=data, check=True)


def get(fat, name):
    return subprocess.check_output(['mcopy', '-i', fat, '::/' + name, '-'])


def payload(kernel):
    return {**{n: kernel.encode() for n in export.BOOT}, 'boot.scr': kernel.encode(),
            'boot/config-' + kernel: b'kernel config', 'apks/aarch64/test-1-r0.apk': b'apk',
            export.MARKER: b'', '.alpine-release': (VERSION + '261218\n').encode(), CONFIG: b'# template\n'}


def parents(files):
    return sorted({str(p) for n in files for p in Path(n).parents if str(p) != '.'})


def bundle(path, files):
    sums = ''.join(f'{hashlib.sha256(files[n]).hexdigest()}  {n}\n' for n in sorted(files))
    with tarfile.open(path, 'w:', format=tarfile.USTAR_FORMAT) as tar:
        for name in sorted(set(parents(files)) | {'boot/overlays'}):
            member = tarfile.TarInfo(name)
            member.type = tarfile.DIRTYPE
            member.mode = 0o755
            tar.addfile(member)
        for name in sorted(files) + ['SHA256SUMS']:
            data = files.get(name, sums.encode())
            member = tarfile.TarInfo(name)
            member.size = len(data)
            tar.addfile(member, io.BytesIO(data))


class Stage(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        root = Path(tmp.name)
        self.source, self.bundle, self.output = (root / n for n in ('old.img', 'update.tar', 'new.img'))
        self.fat = f'{self.source}@@{OFFSET}'
        sectors = 131072
        self.boot_end = OFFSET + sectors * 512
        mbr = bytearray(512)
        mbr[446], mbr[450], mbr[510:] = 128, 12, b'\x55\xaa'
        mbr[454:458] = (32768).to_bytes(4, 'little')
        mbr[458:462] = sectors.to_bytes(4, 'little')
        with self.source.open('wb') as f:
            f.write(mbr)
            f.seek(32768)
            f.write(b'loader')
            f.truncate(OFFSET + sectors * 512)
        subprocess.run(['mformat', '-i', self.fat, '-F', '-v', 'ALPINE', '::'], check=True)
        with self.source.open('ab') as f:
            f.write(b'private'.ljust(512, b'!'))
        self.keep = {export.LOADER: b'loader', 'cache/a.apk': b'cache', '.secret': b'private',
                     'host.apkovl.tar.gz': b'backup', CONFIG: b'overlays=test\n',
                     'boot/rockpi4.txt.bak.lMGenG': b'# before enable\n',
                     'boot/rockpi4.txt.bak.HlCHmd': b'overlays=i2c7\n',
                     'boot/overlays/test.dtbo': b'overlay', 'local/file': b'local'}
        old = payload('6.18.68-0-rockpi4') | self.keep
        for name in parents(old):
            subprocess.run(['mmd', '-i', self.fat, '::/' + name], check=True)
        for n, data in old.items():
            put(self.fat, n, data)
        self.new = payload('7.3.9-0-rockpi4')
        bundle(self.bundle, self.new)

    def stage(self, source_hash=None, bundle_hash=None):
        return subprocess.run([sys.executable, '-B', Path(__file__).with_name('apply_update.py'),
                               self.source, self.bundle, self.output, '--source-sha256', source_hash or digest(self.source),
                               '--bundle-sha256', bundle_hash or digest(self.bundle)], capture_output=True, text=True)

    def add_p2(self):
        with self.source.open('r+b') as f:
            f.seek(466)
            f.write(b'\x83')
            f.seek(470)
            f.write((self.boot_end // 512).to_bytes(4, 'little'))
            f.write((8192).to_bytes(4, 'little'))
            f.seek(self.boot_end + 1024 + 56)
            f.write(b'\x53\xef')
            f.seek(self.boot_end + 8192 * 512 - 4)
            f.write(b'tail')

    def test_export_license_manifest(self):
        kernel = '7.3.9-0-rockpi4'
        fat = f'{self.output}@@{OFFSET}'
        with self.output.open('wb') as out:
            out.truncate(self.boot_end)
        subprocess.run(['mformat', '-i', fat, '-F', '::'], check=True)
        files = self.new | {export.LOADER: b'loader'}
        for name in parents(files):
            subprocess.run(['mmd', '-i', fat, '::/' + name], check=True)
        for name, data in files.items():
            put(fat, name, data)

        def record(data):
            return {'bytes': len(data), 'sha256': hashlib.sha256(data).hexdigest()}

        boot = export.BOOT | {export.LOADER, 'boot/config-' + kernel}
        info = dict(kernel_release=kernel, alpine_version='3.24.4',
                    boot_files={n: record(files[n]) for n in boot})
        notices = {n: n.encode() for n in export.LICENSE_FILES}
        records = {n: record(data) for n, data in notices.items()}
        target = self.bundle.with_suffix('.export')
        export.archive(fat, info, target)
        target.unlink()
        with self.assertRaisesRegex(ValueError, 'license'):
            export.archive(fat, dict(info, license_files=records), target)
        for name in parents(notices):
            subprocess.run(['mmd', '-i', fat, '::/' + name], check=True)
        for name, data in notices.items():
            put(fat, name, data)
        name = export.LICENSE_ROOT + '/NOTICE'
        for extra in ({}, {'license_files': {}}, {'license_files': records | {name: record(b'bad')}},
                      {'license_files': records | {'extra': record(b'bad')}}):
            with self.subTest(extra=extra), self.assertRaisesRegex(ValueError, 'license'):
                export.archive(fat, info | extra, target)
            target.unlink(missing_ok=True)
        export.archive(fat, dict(info, license_files=records), target)
        with tarfile.open(target) as tar:
            sums = tar.extractfile('SHA256SUMS').read()
            for name, data in notices.items():
                self.assertEqual(tar.extractfile(name).read(), data)
                self.assertIn(f'{hashlib.sha256(data).hexdigest()}  {name}\n'.encode(), sums)

    def test_add_licenses(self):
        self.new.update({n: n.encode() for n in export.LICENSE_FILES})
        bundle(self.bundle, self.new)
        self.check_stage()

    def add_notices(self):
        self.keep.update({'licenses/local': b'local', export.LICENSE_ROOT + '/custom': b'custom'})
        self.keep.update({n: b'old ' + n.encode() for n in export.LICENSE_FILES})
        for name in sorted(export.LICENSE_DIRS):
            subprocess.run(['mmd', '-i', self.fat, '::/' + name], check=True)
        for name, data in self.keep.items():
            if name.startswith('licenses/'):
                put(self.fat, name, data)

    def test_refresh_licenses(self):
        self.add_notices()
        for name in export.LICENSE_FILES:
            self.keep.pop(name)
            self.new[name] = b'new ' + name.encode()
        bundle(self.bundle, self.new)
        self.check_stage()

    def test_legacy_bundle_preserves_licenses(self):
        self.add_notices()
        self.check_stage()

    def test_bad_licenses(self):
        notice = export.LICENSE_ROOT + '/NOTICE'
        bundle(self.bundle, self.new | {notice: b'partial'})
        self.reject('incomplete firmware licenses')
        bundle(self.bundle, self.new)
        self.add_notices()
        put(self.fat, notice, b'')
        self.reject('empty firmware license')
        subprocess.run(['mdel', '-i', self.fat, '::/' + notice], check=True)
        self.reject('incomplete firmware licenses')

    def test_stage_two_partitions(self):
        self.add_p2()
        self.check_stage()

    def test_invalid_partitions(self):
        import apply_update
        self.add_p2()
        start = self.boot_end // 512
        for label, offset, data in [
                ('active', 462, b'\x80'), ('wrong type', 466, b'\x82'),
                ('protective MBR', 450, b'\xee'), ('hybrid', 466, b'\xee'),
                ('third', 482, b'\x83'), ('fourth', 498, b'\x83'),
                ('overlap', 470, (start - 1).to_bytes(4, 'little') + (8193).to_bytes(4, 'little')),
                ('gap', 470, (start + 1).to_bytes(4, 'little') + (8191).to_bytes(4, 'little')),
                ('short', 474, (8191).to_bytes(4, 'little')),
                ('overrun', 474, (8193).to_bytes(4, 'little')),
                ('bad magic', self.boot_end + 1024 + 56, b'\x00\x00'),
                ('primary GPT', 512, b'EFI PART'), ('backup GPT', -512, b'EFI PART')]:
            with self.subTest(label=label), self.source.open('r+b') as f:
                pos = f.seek(offset, 2 if offset < 0 else 0)
                original = f.read(len(data))
                f.seek(pos)
                f.write(data)
                f.flush()
                try:
                    with self.assertRaisesRegex(ValueError, 'partition'):
                        apply_update.boundaries(self.source)
                finally:
                    f.seek(pos)
                    f.write(original)

    def test_stage(self):
        self.check_stage()

    def check_stage(self):
        before = digest(self.source)
        result = self.stage(before)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip(), digest(self.output))
        self.assertEqual(before, digest(self.source))
        with self.output.open('rb') as out, self.source.open('rb') as old:
            self.assertEqual(out.read(OFFSET), old.read(OFFSET))
            out.seek(self.boot_end)
            old.seek(self.boot_end)
            self.assertEqual(out.read(), old.read())
        fat = f'{self.output}@@{OFFSET}'
        for n, data in (self.new | self.keep).items():
            self.assertEqual(get(fat, n), data, n)
        listing = subprocess.check_output(['mdir', '-abs', '-i', fat, '::/'])
        self.assertNotIn(b'config-6.', listing)
        self.assertNotIn(b'SHA256SUMS', listing)


    def reject(self, message, **kwargs):
        result = self.stage(**kwargs)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(message, result.stderr)
        self.assertFalse(os.path.lexists(self.output))

    def test_source_only_dtb(self):
        put(self.fat, 'boot/dtbs-rockpi4/rockchip/local.dtb', b'local')
        self.reject('unrecognized')

    def test_custom_boot(self):
        put(self.fat, 'boot/rockpi4.txt.bak.a12345.scr', b'local')
        self.reject('unexpected file')

    def test_backup_directory(self):
        subprocess.run(['mmd', '-i', self.fat, '::/boot/rockpi4.txt.bak.a12345'], check=True)
        self.reject('unexpected directory')

    def test_custom_script(self):
        put(self.fat, 'boot/custom.scr', b'local')
        self.reject('unexpected file')

    def test_recovery(self):
        subprocess.run(['mmd', '-i', self.fat, '::/.OLD'], check=True)
        self.reject('recovery')

    def test_corruption(self):
        self.reject('source size or SHA-256', source_hash='0' * 64)
        self.reject('bundle size or SHA-256', bundle_hash='0' * 64)
        valid = self.bundle.read_bytes()
        self.bundle.write_bytes(valid.replace(b'kernel config', b'kernel broken'))
        self.reject('SHA256SUMS mismatch')
        self.bundle.write_bytes(valid + b'junk')
        self.reject('tar trailer')
        self.bundle.write_bytes(valid)
        with self.source.open('r+b') as f:
            f.seek(450)
            f.write(b'\x00')
        self.reject('partition')

    def test_bundle_policy(self):
        for extra, reason in [({'boot/../bad': b'x'}, 'unsafe'), ({'boot.scr': b'x'}, 'scripts'),
                              ({CONFIG: b'overlays=test'}, 'active overlay'),
                              ({'boot/overlays/bad.dtbo': b'x'}, 'unexpected file'),
                              ({'.alpine-release': b'alpine-rock-pi-4b-plus-3.23.1 123456\n'}, 'version mismatch')]:
            with self.subTest(extra=extra):
                bundle(self.bundle, self.new | extra)
                self.reject(reason)
        with tarfile.open(self.bundle, 'w:', format=tarfile.USTAR_FORMAT) as tar:
            link = tarfile.TarInfo('boot')
            link.type = tarfile.SYMTYPE
            link.linkname = 'bad'
            tar.addfile(link)
        self.reject('unsafe')

    def test_no_overwrite(self):
        self.output.write_bytes(b'keep')
        self.assertNotEqual(self.stage().returncode, 0)
        self.assertEqual(self.output.read_bytes(), b'keep')
        self.output.unlink()
        self.output.symlink_to('missing')
        self.assertNotEqual(self.stage().returncode, 0)
        self.assertTrue(self.output.is_symlink())
        self.output.unlink()
        self.source.unlink()
        self.source.symlink_to(self.bundle)
        self.reject('regular file')
        self.source.unlink()
        os.mkfifo(self.source)
        self.reject('regular file', source_hash='0' * 64)

    def test_private_output(self):
        result = self.stage()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.output.stat().st_mode & 0o077, 0)

    def test_corrupt_p2_readback(self):
        import apply_update
        from unittest.mock import patch
        self.add_p2()
        real = apply_update.inspect

        def corrupt(work):
            with (work / 'disk.img').open('r+b') as f:
                f.seek(self.boot_end + 4096)
                f.write(b'damaged')
            return real(work)

        with patch.object(apply_update, 'inspect', corrupt), self.assertRaisesRegex(ValueError, 'verification'):
            apply_update.apply(self.source, self.bundle, self.output, digest(self.source), digest(self.bundle))
        self.assertFalse(self.output.exists())

    def test_corrupt_readback(self):
        import apply_update
        from unittest.mock import patch
        real = apply_update.inspect

        seen = False

        def corrupt(work):
            nonlocal seen
            if seen:
                put(f'{work}/disk.img@@{OFFSET}', 'cache/a.apk', b'damaged')
            seen = True
            return real(work)

        with patch.object(apply_update, 'inspect', corrupt), self.assertRaisesRegex(ValueError, 'verification'):
            apply_update.apply(self.source, self.bundle, self.output, digest(self.source), digest(self.bundle))
        self.assertFalse(self.output.exists())

    @unittest.skipUnless(os.getenv('TEST_OLD_IMAGE') and os.getenv('TEST_IMAGE'), 'set both trusted .img.gz paths')
    def test_real_images(self):
        old = Path(os.environ['TEST_OLD_IMAGE'])
        new = Path(os.environ['TEST_IMAGE'])
        self.source.unlink()
        self.bundle.unlink()
        info = json.loads(old.with_name(old.name.removesuffix('.img.gz') + '.manifest.json').read_bytes())
        export.unpack(old, self.source, info)
        target_hash = export.export(new, self.bundle)
        result = self.stage(info['image']['sha256'], target_hash)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(digest(self.source), info['image']['sha256'])
        self.assertEqual(result.stdout.strip(), digest(self.output))
        fat = f'{self.output}@@{OFFSET}'
        self.assertEqual(get(fat, export.LOADER), get(self.fat, export.LOADER))
        with tarfile.open(self.bundle, 'r:') as tar:
            for name in ('boot/vmlinuz-rockpi4', 'boot.scr', export.SCRIPT, export.INDEX):
                member = tar.extractfile(name)
                if member is None:
                    self.fail(name)
                self.assertEqual(get(fat, name), member.read())
        print(old.name, new.name, result.stdout.strip())


if __name__ == '__main__':
    unittest.main()
