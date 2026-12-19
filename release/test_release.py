"""Integration tests: BOARD_REPO must point to a clean pinned checkout."""
import json
import os
from pathlib import Path
import subprocess
import shutil
import tempfile
import unittest
from unittest.mock import patch
import workflow

ROOT = Path(__file__).resolve().parents[1]
BOARD = Path(os.environ.get('BOARD_REPO', ROOT.parent / 'alpine-linux-packages')).resolve()
PIN = '9a8c1aef17489c8efb9d4770ac53f971dc324143'


def invoke(*args, script='build-release.sh', **env):
    command = ['bash', ROOT / script, *args]
    clean = os.environ.copy()
    for key in ('ALPINE_VERSION', 'KERNEL_TRACK', 'IMAGE_REVISION'):
        clean.pop(key, None)
    return subprocess.run(command, text=True, capture_output=True,
                          env={**clean, 'BOARD_REPO': str(BOARD), **env})


class Release(unittest.TestCase):
    def test_default(self):
        result = invoke('--check')
        self.assertEqual(result.returncode, 0, result.stderr)
        data = json.loads(result.stdout)
        self.assertEqual(data['artifact'], 'alpine-rock-pi-4b-plus-3.25.1-aarch64-lts-7.3.9-r0-img0')
        self.assertEqual(data['resolution'], json.loads((BOARD / 'rockpi4/alpine-3.25.lock.json').read_text()))
        rejected = invoke('--check', '--kernel', 'current')
        self.assertNotEqual(rejected.returncode, 0)
        self.assertIn('current is only available for Alpine 3.24', rejected.stderr)

    def test_container_default(self):
        with tempfile.TemporaryDirectory() as tmp:
            shutil.copy(ROOT / 'run-in-container.sh', tmp)
            result = invoke(script=Path(tmp) / 'run-in-container.sh', ENGINE='echo')
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('ALPINE_VERSION=3.25.1', result.stdout.split())
            self.assertIn('alpine:3.25', result.stdout.split())

    def test_intermixed_version(self):
        for action in ('build', 'propose'):
            with self.subTest(action=action), patch('sys.argv', ['workflow.py', action, '--kernel', 'current', '3.24.4']), patch.object(workflow, 'checkout', side_effect=RuntimeError('parsed')):
                with self.assertRaisesRegex(RuntimeError, 'parsed'):
                    workflow.main()

    @unittest.skipUnless(os.getenv('TEST_REPLAY'), 'requires real inputs, matching checkout and assembled image')
    def test_replay(self):
        # Replay compiler and assembler outputs. Resolution, verification and I/O are real.
        manifest = Path(os.environ['TEST_MANIFEST'])
        source = Path(os.environ['TEST_REPLAY']).resolve()
        run = subprocess.run
        def replay(command, **opts):
            if command[:2] == ['bash', 'rockpi4/build.sh'] and command[2] != '--check':
                self.assertEqual(opts['env']['KERNEL_TRACK'], 'current')
                self.assertEqual(opts['env']['ALPINE_VERSION'], '3.24.4')
                shutil.copytree(os.environ['TEST_INPUT'], command[2])
                return
            if command != ['sh', './run-in-container.sh']:
                return run(command, **opts)
            project = opts['cwd']
            self.assertEqual(Path(opts['env']['HOST_PROJECT']), project)
            self.assertEqual(workflow.git(project, 'status', '--porcelain'), '')
            self.assertEqual(len(list((Path(opts['env']['BOARD_INPUT']) / 'keys').iterdir())), 3)
            for p in manifest.parent.glob('alpine-rock-pi-4b-plus-*'):
                shutil.copyfile(p, project / 'output' / p.name)
        with tempfile.TemporaryDirectory() as tmp, patch.object(workflow, 'ROOT', source), \
                patch.object(subprocess, 'run', replay), patch.dict(os.environ, BOARD_REPO=str(BOARD)), \
                patch('sys.argv', ['workflow.py', 'build', '3.24.4', '--output', tmp, '--kernel', 'current',
                                   '--board-input', os.environ['TEST_INPUT'], '--input-manifest', str(manifest)]):
            workflow.main()
            target, = Path(tmp).iterdir()
            self.assertEqual(len(list(target.iterdir())), 4)
            self.assertEqual(json.loads(next(target.glob('*.json')).read_text())['input_origin'], 'external')
            with patch('sys.argv', ['workflow.py', 'build', '3.24.4', '--output', tmp, '--kernel', 'current',
                                    '--revision', '3', '--save-input', tmp + '/cache']):
                workflow.main()
            self.assertEqual(len(list((Path(tmp) / 'cache/aarch64').glob('*.apk'))), 3)

    @unittest.skipUnless(os.getenv('TEST_MANIFEST'), 'set TEST_MANIFEST to test full image readback')
    def test_finalize(self):
        manifest = Path(os.environ['TEST_MANIFEST'])
        original = json.loads(manifest.read_text())
        base = manifest.name.removesuffix('.manifest.json')
        result = invoke('--check', original['alpine_version'], '--kernel', os.getenv('KERNEL_TRACK', 'lts'))
        self.assertEqual(result.returncode, 0, result.stderr)
        record = json.loads(result.stdout)
        record['board_apks'] = original['board_apks']
        name = record['artifact']
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / 'output'
            out.mkdir()
            for p in manifest.parent.glob(base + '.*'):
                shutil.copyfile(p, out / p.name)
            workflow.finalize(out, base, record, original['image_source'])
            self.assertTrue((out / (name + '.img.gz')).exists())
            info = json.loads((out / (name + '.manifest.json')).read_text())
            self.assertEqual(info['board_commit'], PIN)
            self.assertEqual(info['compressed'], original['compressed'])
            subprocess.run(['sha256sum', '-c', name + '.img.gz.sha256'], cwd=out, check=True)

    def test_325(self):
        lock = 'alpine-3.25.lock.json'
        expected = json.loads((BOARD / 'rockpi4' / lock).read_text())
        for script, args in [('update-version.sh', []), ('build-release.sh', ['--check'])]:
            result = invoke(*args, '3.25.1', script=script, KERNEL_TRACK='lts', ALPINE_VERSION='3.24.4')
            self.assertEqual(result.returncode, 0, result.stderr)
            data = json.loads(result.stdout)
            if args:
                self.assertEqual(data['resolution'], expected)
            else:
                self.assertEqual(data['proposal'], {lock: expected})
            self.assertNotEqual(invoke(*args, '3.25.1', script=script, KERNEL_TRACK='current').returncode, 0)

    def test_propose(self):
        lock = BOARD / 'rockpi4/alpine.lock.json'
        before = lock.read_bytes()
        result = invoke('3.24.4', script='update-version.sh')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout)['proposal']['alpine.lock.json'], json.loads(before))
        self.assertEqual(lock.read_bytes(), before)

    @unittest.skipUnless(os.getenv('TEST_INPUT'), 'set TEST_INPUT and TEST_MANIFEST for real APK check')
    def test_reuse(self):
        original = json.loads(Path(os.environ['TEST_MANIFEST']).read_text())
        result = invoke('--check', original['alpine_version'], '--kernel', os.getenv('KERNEL_TRACK', 'lts'),
                        '--board-input', os.environ['TEST_INPUT'],
                        '--input-manifest', os.environ['TEST_MANIFEST'])
        self.assertEqual(result.returncode, 0, result.stderr)
        data = json.loads(result.stdout)
        self.assertEqual(data['input_origin'], 'external')
        self.assertEqual(len(data['public_keys']), 3)
        self.assertEqual(data['board_apks'], original['board_apks'])

    def test_revision(self):
        result = invoke('--check', '--kernel', 'lts', '--revision', '2', ALPINE_VERSION='3.24.4')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout)['artifact'],
                         'alpine-rock-pi-4b-plus-3.24.4-aarch64-lts-6.18.68-r0-img2')
        for rev in ('../1', '02', '-1', '1\n'):
            self.assertNotEqual(invoke('--check', '--revision', rev).returncode, 0)

    def test_existing_destination(self):
        with tempfile.TemporaryDirectory() as directory:
            out = Path(directory)
            (out / 'alpine-rock-pi-4b-plus-3.24.4-aarch64-lts-6.18.68-r0-img0').mkdir()
            # An occupied cache destination also prevents accidental compilation if naming changes.
            result = invoke('--output', directory, '--kernel', 'lts', '--revision', '0',
                            '--save-input', directory, '3.24.4')
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('already exists: ' + str(next(out.iterdir())), result.stderr)

    def test_current(self):
        result = invoke('--check', '3.24.4', KERNEL_TRACK='current')
        self.assertEqual(result.returncode, 0, result.stderr)
        data = json.loads(result.stdout)
        self.assertEqual(data.get('board_commit'), PIN)
        self.assertEqual(data['resolution']['linux-lts']['version'], '7.3.9-r0')
        self.assertEqual(data['kernel_track'], 'current')


if __name__ == '__main__':
    unittest.main()
