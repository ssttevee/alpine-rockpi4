import gzip
import os
import hashlib
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest


class Manifest(unittest.TestCase):
    def test_launcher_does_not_claim_remote_source(self):
        wrapper = Path(__file__).with_name('run-in-container.sh').resolve()
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root/'run-in-container.sh').write_bytes(wrapper.read_bytes())
            for args in (['init', '-q'], ['add', 'run-in-container.sh'],
                         ['-c', 'user.name=test', '-c', 'user.email=test@example.invalid',
                          'commit', '-qm', 'launcher']):
                subprocess.run(['git', *args], cwd=root, check=True)
            result = subprocess.run(['sh', 'run-in-container.sh'], cwd=root,
                                    env={**os.environ, 'ENGINE': 'echo', 'HOST_PROJECT': '/other/checkout', 'ROCKPI_FIRMWARE_PROFILE': ''},
                                    capture_output=True, text=True, check=True)
            self.assertIn('/other/checkout:/project:ro', result.stdout)
            self.assertNotIn('IMAGE_SOURCE=', result.stdout)
            self.assertIn('ROCKPI_FIRMWARE_PROFILE=distribution', result.stdout)

    def test_inputs_and_hashes(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            for file in ('repo/aarch64/linux-rockpi4-1-r0.apk',
                         'repo/aarch64/rockpi4b-plus-firmware-1-r1.apk',
                         'repo/aarch64/u-boot-rockpi4-1-r1.apk',
                         'media/boot/config-1-0-rockpi4', 'media/boot/modloop-rockpi4',
                         'media/boot/vmlinuz-rockpi4', 'media/boot/initramfs-rockpi4',
                         'media/apks/aarch64/APKINDEX.tar.gz', 'media/boot/rockpi4.scr',
                         'media/u-boot/rock-pi-4-rk3399/u-boot-rockchip.bin'):
                p = root / file
                p.parent.mkdir(parents=True, exist_ok=True)
                p.write_text(file)
            (root/'test.img').write_bytes(b'raw image')
            (root/'test.img.gz').write_bytes(gzip.compress(b'raw image'))
            command = [sys.executable, str(Path(__file__).with_name('manifest.py').resolve()),
                       'test.img', '3.24.4', 'a'*40, 'b'*40, 'boot/probe.dtb']
            (root/'media/boot/probe.dtb').write_bytes(b'profile DTB')
            notices = root/'media/licenses/rockpi4b-plus-firmware'
            notices.mkdir(parents=True)
            for leaf in ('NOTICE', 'LICENSE.rockchip', 'LICENSE.rkwifibt'):
                self.assertNotEqual(subprocess.run(command, cwd=root, capture_output=True).returncode, 0)
                (notices/leaf).write_text(leaf + '\n')
            side = root/'test.THIRD-PARTY-NOTICES.txt'
            side.write_bytes(b'incomplete')
            self.assertNotEqual(subprocess.run(command, cwd=root, capture_output=True).returncode, 0)
            side.write_text('NOTICE\nLICENSE.rockchip\nLICENSE.rkwifibt\n')
            r = subprocess.run(command, cwd=root, check=True, capture_output=True, env={**os.environ, 'ROCKPI_FIRMWARE_PROFILE': ''})
            data = json.loads(r.stdout)
            self.assertEqual(data['firmware_profile'], 'distribution')
            full = subprocess.run(command, cwd=root, check=True, capture_output=True, env={**os.environ, 'ROCKPI_FIRMWARE_PROFILE': 'full'})
            self.assertEqual(json.loads(full.stdout)['firmware_profile'], 'full')
            self.assertEqual(set(data['license_files']), {str(p.relative_to(root/'media')) for p in notices.iterdir()})
            self.assertEqual(data['notices']['sha256'], hashlib.sha256(side.read_bytes()).hexdigest())
            self.assertEqual(data['kernel_release'], '1-0-rockpi4')
            self.assertEqual(data['boot_files']['boot/probe.dtb']['sha256'],
                             hashlib.sha256(b'profile DTB').hexdigest())
            self.assertEqual(len(data['board_apks']), 3)
            self.assertEqual(data['image']['sha256'], hashlib.sha256(b'raw image').hexdigest())
            self.assertEqual(data['compressed']['bytes'], (root/'test.img.gz').stat().st_size)
            self.assertEqual(data['aports_commit'], 'a'*40)
            self.assertEqual(data['image_source'], 'b'*40)
            repo = root/'repo/aarch64'
            tools = repo/'rockpi4-tools-0.3.0-r0.apk'
            ucm = repo/'rockpi4b-plus-ucm-1-r0.apk'
            for extra in (tools, ucm, repo/'linux-rockpi4-2-r0.apk', repo/'other-1-r0.apk'):
                extra.write_bytes(b'extra')
                self.assertNotEqual(subprocess.run(command, cwd=root, capture_output=True).returncode, 0)
                extra.unlink()
            tools.write_bytes(b'tools')
            ucm.write_bytes(b'ucm')
            result = subprocess.run(command, cwd=root, capture_output=True, check=True)
            self.assertEqual(set(json.loads(result.stdout)['board_apks']),
                             set(data['board_apks']) | {tools.name, ucm.name})
            for wrong in ('other-1-r0.apk', 'rockpi4-tools-2-r0.apk', 'rockpi4b-plus-ucm-bad.apk'):
                moved = ucm.rename(repo/wrong)
                self.assertNotEqual(subprocess.run(command, cwd=root, capture_output=True).returncode, 0)
                moved.rename(ucm)
            ucm.unlink()
            ucm.symlink_to(tools)
            self.assertNotEqual(subprocess.run(command, cwd=root, capture_output=True).returncode, 0)
            ucm.unlink()
            tools.unlink()
            (root/'test.img.gz').write_bytes(gzip.compress(b'different'))
            self.assertNotEqual(subprocess.run(command, cwd=root, capture_output=True).returncode, 0)

if __name__ == '__main__':
    unittest.main()
