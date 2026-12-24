"""Integration tests: BOARD_REPO must point to a clean pinned checkout."""
import io
import json
import os
from pathlib import Path
import subprocess
import shutil
import tarfile
import tempfile
import unittest
from unittest.mock import patch
import workflow

ROOT = Path(__file__).resolve().parents[1]
BOARD = Path(os.environ.get('BOARD_REPO', ROOT.parent / 'alpine-linux-packages')).resolve()
PIN = '42bc7e35fb5c4880318d7ed3994d3f2bd23bf83d'


def invoke(*args, script='build-release.sh', **env):
    command = ['bash', ROOT / script, *args]
    clean = os.environ.copy()
    for key in ('ALPINE_VERSION', 'KERNEL_TRACK', 'IMAGE_REVISION'):
        clean.pop(key, None)
    return subprocess.run(command, text=True, capture_output=True,
                          env={**clean, 'BOARD_REPO': str(BOARD), **env})


class OfflineRelease(unittest.TestCase):
    packages = [('linux-rockpi4', '7.3.10-r0', 'aarch64'), ('u-boot-rockpi4', '2026.07-r2', 'aarch64'),
                ('rockpi4b-plus-firmware', '1.0.0-r2', 'noarch'), ('rockpi4-tools', '0.5.0-r2', 'noarch'),
                ('rockpi4b-plus-ucm', '1.0.0-r0', 'noarch')]

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.board = self.root / 'board'
        (self.board / 'rockpi4').mkdir(parents=True)
        self.resolution = dict(version='3.25.1', arch='aarch64', branch='3.25',
                               **{'alpine-release': {'commit': 'a'*40},
                                  'linux-lts': {'version': '7.3.10-r0', 'commit': 'a'*40}})
        for name, version, _ in self.packages[1:]:
            recipe = self.board / 'rockpi4' / name / 'APKBUILD'
            recipe.parent.mkdir()
            ver, rel = version.split('-r')
            recipe.write_text(f'pkgver={ver}\npkgrel={rel}\n')
        # Exercise Bash dispatch, not Docker/apk cryptography.
        (self.board / 'rockpi4/build.sh').write_text('check_export() { test "$kernel_version" = 7.3.10-r0 || return 19; echo "$1" > count; }\n')

    def inputs(self, count):
        folder = self.root / f'inputs{count}'
        for sub in ('aarch64', 'keys'):
            (folder / sub).mkdir(parents=True)
        for name, version, arch in self.packages[:count]:
            key = name + '.rsa.pub'
            (folder / 'keys' / key).write_text('-----BEGIN PUBLIC KEY-----\nYQ==\n-----END PUBLIC KEY-----\n')
            info = f'pkgname = {name}\npkgver = {version}\narch = {arch}\n'.encode()
            with tarfile.open(folder / 'aarch64' / f'{name}-{version}.apk', 'w:gz') as apk:
                apk.addfile(tarfile.TarInfo('.SIGN.RSA.' + key))
                meta = tarfile.TarInfo('.PKGINFO')
                meta.size = len(info)
                apk.addfile(meta, io.BytesIO(info))
        manifest = self.root / f'{count}.json'
        manifest.write_text(json.dumps(dict(alpine_version='3.25.1', architecture='aarch64',
            board_apks={p.name: workflow.describe(p) for p in (folder / 'aarch64').iterdir()},
            public_keys={p.name: workflow.describe(p) for p in (folder / 'keys').iterdir()})))
        return ['--board-input', folder, '--input-manifest', manifest]

    def test_exact_input_sets(self):
        for count, flags, wrong in [(3, [], ['--with-tools']), (5, ['--with-tools'], [])]:
            inputs = self.inputs(count)
            record = json.loads(self.run_build('--check', *flags, *inputs))
            expected = json.loads(inputs[-1].read_text())
            for field in ('public_keys', 'board_apks'):
                self.assertEqual(record[field], expected[field])
            self.assertEqual((self.board / 'count').read_text().strip(), str(count))
            with self.assertRaisesRegex(ValueError, 'unexpected board input'):
                self.run_build('--check', *wrong, *inputs)

    def test_tools_reject_changed_key(self):
        inputs = self.inputs(5)
        key = inputs[1] / 'keys/rockpi4-tools.rsa.pub'
        key.write_text(key.read_text().replace('YQ==', 'Yg=='))
        with self.assertRaisesRegex(ValueError, 'trusted input manifest mismatch'):
            self.run_build('--check', '--with-tools', *inputs)

    def test_tools_require_successful_verification(self):
        inputs = self.inputs(5)
        (self.board / 'rockpi4/build.sh').write_text('check_export() { return 17; }\n')
        with self.assertRaises(subprocess.CalledProcessError) as failure:
            self.run_build('--check', '--with-tools', *inputs)
        self.assertEqual(failure.exception.returncode, 17)

    def test_wrong_release_commit(self):
        out = self.root / 'out'
        out.mkdir()
        for suffix in ('.img.gz', '.img.sha256', '.img.gz.sha256'):
            (out / ('test'+suffix)).touch()
        notice = out / 'test.THIRD-PARTY-NOTICES.txt'
        notice.write_bytes(b'notice')
        record = dict(artifact='result', resolution=self.resolution, board_apks={},
                      firmware_profile='distribution')
        data = dict(architecture='aarch64', alpine_version='3.25.1', kernel_release='7.3.10-0-rockpi4',
                    board_apks={}, image_source='c'*40, aports_commit='b'*40,
                    firmware_profile='distribution', notices=workflow.describe(notice), compressed={})
        (out / 'test.manifest.json').write_text(json.dumps(data))
        with self.assertRaisesRegex(ValueError, 'image provenance mismatch'):
            workflow.finalize(out, 'test', record, 'c'*40)

    def test_source_build_and_archive(self):
        for count in (3, 5):
            self.inputs(count)
        with (self.board / 'rockpi4/build.sh').open('a') as script:
            script.write('''if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    case ${ROCKPI4_WITH_TOOLS:-0} in
        0) cp -R ../inputs3 "$1" ;;
        1) cp -R ../inputs5 "$1" ;;
        *) exit 2 ;;
    esac
fi
''')
        run = subprocess.run

        def dispatch(command, **opts):
            if command == ['sh', './run-in-container.sh']:
                self.assertEqual(opts['env'].get('ROCKPI_APORTS_COMMIT'), 'a'*40)
                return  # No image assembly in the offline suite.
            return run(command, **opts)

        # CI unpacks a source tar without .git; clone a real disposable commit.
        project = self.root / 'source'
        subprocess.run(['git', 'init', '-q', project], check=True)
        subprocess.run(['git', '-C', project, '-c', 'user.name=Fixture', '-c',
                        'user.email=fixture@example.invalid', 'commit', '-q', '--allow-empty',
                        '-m', 'Offline release fixture'], check=True)
        with patch.object(workflow, 'ROOT', project), patch.object(subprocess, 'run', dispatch), \
                patch.object(workflow, 'finalize'):
            for count, flags in [(3, []), (5, ['--with-tools'])]:
                cache = self.root / f'cache{count}'
                with patch.dict(os.environ, ROCKPI4_WITH_TOOLS='0' if flags else '1'):
                    self.run_build('--output', self.root, '--save-input', cache, *flags)
                self.assertEqual((self.board / 'count').read_text().strip(), str(count))
                for folder in ('aarch64', 'keys'):
                    expected = self.root / f'inputs{count}' / folder
                    self.assertEqual({p.name: p.read_bytes() for p in (cache / folder).iterdir()},
                                     {p.name: p.read_bytes() for p in expected.iterdir()})

    def run_build(self, *args):
        with patch('sys.argv', ['workflow.py', 'build', *map(str, args)]), \
                patch.object(workflow, 'checkout', return_value=self.board), \
                patch.object(workflow, 'resolve', return_value=dict(resolution=self.resolution)), \
                patch('builtins.print') as output:
            workflow.main()
            return output.call_args.args[0]

    def test_explicit_tools_suffix(self):
        stem = 'alpine-rock-pi-4b-plus-3.25.1-aarch64-lts-7.3.10-r0-img2'
        with patch.dict(os.environ, ROCKPI4_WITH_TOOLS='1'):
            for flags, suffix in [([], ''), (['--with-tools'], '-tools')]:
                data = json.loads(self.run_build('--check', '--revision', '2', '--kernel', 'lts', *flags))
                self.assertEqual(data['artifact'], stem + suffix)
                self.assertEqual(data['firmware_profile'], 'distribution')
                full = json.loads(self.run_build('--check', '--revision', '2', '--kernel', 'lts', '--full-firmware', *flags))
                self.assertEqual(full['artifact'], stem + suffix + '-full-fw')
                self.assertEqual(full['firmware_profile'], 'full')


class Release(unittest.TestCase):
    def test_no_implicit_firmware_options(self):
        for flag in ('--full', '--distribution'):
            self.assertEqual(invoke('--check', flag).returncode, 2)

    def test_default(self):
        result = invoke('--check')
        self.assertEqual(result.returncode, 0, result.stderr)
        data = json.loads(result.stdout)
        self.assertEqual(data['artifact'], 'alpine-rock-pi-4b-plus-3.25.1-aarch64-lts-7.3.9-r0-img0')
        self.assertEqual(data['resolution']['linux-lts']['commit'], '23591324c1a3658d08c79dbf8ddda4dec89627a4')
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
            self.assertEqual(len(list(target.iterdir())), 5)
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
            notices = out / (base + '.THIRD-PARTY-NOTICES.txt')
            saved = notices.read_bytes()
            notices.write_bytes(saved[:-1])
            with self.assertRaisesRegex(ValueError, 'firmware notices mismatch'):
                workflow.finalize(out, base, record, original['image_source'])
            notices.write_bytes(saved)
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
                         'alpine-rock-pi-4b-plus-3.24.4-aarch64-lts-6.18.60-r0-img2')
        for rev in ('../1', '02', '-1', '1\n'):
            self.assertNotEqual(invoke('--check', '--revision', rev).returncode, 0)

    def test_existing_destination(self):
        with tempfile.TemporaryDirectory() as directory:
            out = Path(directory)
            (out / 'alpine-rock-pi-4b-plus-3.24.4-aarch64-lts-6.18.60-r0-img0').mkdir()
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
        self.assertEqual(data['resolution']['linux-lts']['version'], '7.3.10-r0')
        self.assertEqual(data['kernel_track'], 'current')


if __name__ == '__main__':
    unittest.main()
