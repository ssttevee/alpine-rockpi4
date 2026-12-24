import gzip
import os
import hashlib
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest


PINS = {'3.25.1': '23591324c1a3658d08c79dbf8ddda4dec89627a4',
        '3.24.4': '105b835acd9971b9770fb61f5a1ddcc133c180dc'}


class Manifest(unittest.TestCase):
    def test_launcher_pins(self):
        with TemporaryDirectory() as tmp:
            launcher = Path(tmp)/'run-in-container.sh'
            launcher.write_bytes(Path(__file__).with_name(launcher.name).read_bytes())
            for version, pin in PINS.items():
                for supplied in (None, pin, '', 'a'*40, pin[:12], PINS['3.24.4']):
                    env = dict(PATH=os.environ['PATH'], ENGINE='echo', ALPINE_VERSION=version)
                    if supplied is not None:
                        env['ROCKPI_APORTS_COMMIT'] = supplied
                    result = subprocess.run(['sh', launcher], env=env, capture_output=True, text=True)
                    if supplied in (None, pin):
                        self.assertEqual(result.returncode, 0, result.stderr)
                        self.assertIn('ROCKPI_APORTS_COMMIT='+pin, result.stdout.split())
                    else:
                        self.assertNotEqual(result.returncode, 0)
                        self.assertFalse(result.stdout)
            for version in ('3.25.2', '', '3.25.1\n3.24.4'):
                result = subprocess.run(['sh', launcher], env=dict(env, ALPINE_VERSION=version),
                                        capture_output=True)
                self.assertNotEqual(result.returncode, 0)
                self.assertFalse(result.stdout)

    def test_aports_drift(self):
        project = Path(__file__).resolve().parent
        build = (project/'build.sh').read_text()
        fetch = build[build.index('# Fetch the matching'):build.index("printf '%s\\n' kernel/")]
        pack = (project/'pack.sh').read_text()
        record = pack[pack.index('pigz -n'):pack.index('python3 /project/manifest.py')]
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            git = root/'git'
            git.write_text('''#!/bin/sh
case "$*" in
    clone*|*-C\\ aports\\ sparse-checkout*|*-C\\ aports\\ checkout*) exit 0 ;;
    *rev-parse*refs/tags/v"$ALPINE_VERSION"*) echo "$TAG" ;;
    *rev-parse*HEAD*) echo "$CHECKOUT" ;;
    *) exit 99 ;;
esac
''')
            git.chmod(0o755)
            for version, pin in PINS.items():
                for phase in (fetch, record):
                    script = 'set -eu\npigz() { :; }\nname=test image=test.img\n' + phase.replace('/project/', '"$PROJECT"/')
                    for tag, head in ((pin, pin), ('a'*40, pin), (pin, 'a'*40)):
                        env = dict(PATH=tmp+':'+os.environ['PATH'], PROJECT=str(project),
                                   ALPINE_VERSION=version, ROCKPI_APORTS_COMMIT=pin,
                                   TAG=tag, CHECKOUT=head)
                        result = subprocess.run(['sh', '-c', script], cwd=root, env=env,
                                                capture_output=True, text=True)
                        if tag == head == pin:
                            self.assertEqual(result.returncode, 0, result.stderr)
                        else:
                            self.assertNotEqual(result.returncode, 0)
                            self.assertIn('aports', result.stderr)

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
                                    env={'PATH': os.environ['PATH'], 'ENGINE': 'echo', 'HOST_PROJECT': '/other/checkout', 'ROCKPI_FIRMWARE_PROFILE': ''},
                                    capture_output=True, text=True, check=True)
            self.assertIn('/other/checkout:/project:ro', result.stdout)
            self.assertNotIn('IMAGE_SOURCE=', result.stdout)
            self.assertIn('ROCKPI_FIRMWARE_PROFILE=full', result.stdout)
            rejected = subprocess.run(['sh', './run-in-container.sh'],
                env={'PATH': os.environ['PATH'], 'ENGINE': 'echo', 'ROCKPI_FIRMWARE_PROFILE': 'distribution'},
                capture_output=True, text=True)
            self.assertEqual(rejected.returncode, 2)
            self.assertNotIn('run --rm', rejected.stdout)

    def test_userspace_release(self):
        pack = Path(__file__).with_name('pack.sh').read_text()
        check = pack[pack.index('apk --no-network'):pack.index('sh /project/audio-dtb.sh')]
        with TemporaryDirectory() as tmp:
            for version in PINS:
                good = f'alpine-release-{version}-r10'
                for actual in (good, '', 'alpine-release-3.25.2-r0', 'not-'+good,
                               good+'extra', good+'\nalpine-release-3.24.3-r0'):
                    result = subprocess.run(['sh', '-ec', 'apk() { echo "$ACTUAL"; }\n'+check],
                                            cwd=tmp, capture_output=True, text=True,
                                            env=dict(PATH=os.environ['PATH'], ALPINE_VERSION=version,
                                                     ACTUAL=actual))
                    self.assertEqual(result.returncode == 0, actual == good, actual)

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
            self.assertEqual(data['firmware_profile'], 'full')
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
