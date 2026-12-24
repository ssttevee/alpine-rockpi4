"""Resolve signed Alpine inputs with the pinned ROCK Pi package project."""
import argparse
import gzip
import json
import os
from pathlib import Path
import re
import runpy
import shutil
import subprocess as sp
import sys
import tarfile
import tempfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from manifest import describe, digest
URL = 'https://github.com/ssttevee/alpine-linux-packages.git'
PIN = '42bc7e35fb5c4880318d7ed3994d3f2bd23bf83d'
DEFAULT_VERSION = '3.25.1'


def git(directory, *args):
    return sp.check_output(['git', '-C', directory, *args], text=True).strip()


def checkout(dest):
    source = URL
    if 'BOARD_REPO' in os.environ:
        source = Path(os.environ['BOARD_REPO']).resolve(strict=True)
        if (git(source, 'rev-parse', 'HEAD') != PIN or
                git(source, 'status', '--porcelain', '-uall')):
            raise ValueError(f'BOARD_REPO must be clean at {PIN}')
    dest.mkdir()
    git(dest, 'init', '-q')
    git(dest, 'fetch', '-q', '--depth=1', source, PIN)
    if git(dest, 'rev-parse', 'FETCH_HEAD') != PIN:
        raise ValueError('board commit mismatch')
    git(dest, 'checkout', '-q', '--detach', PIN)
    return dest


def resolve(board, version, track):
    env = dict(os.environ, KERNEL_TRACK=track)
    env.pop('ALPINE_VERSION', None)  # --check takes a positional version, never both
    resolved = json.loads(sp.check_output(['bash', 'rockpi4/build.sh', '--check', version],
                                          cwd=board, env=env))
    tag_commit = resolved['alpine-release']['commit']
    if (resolved['version'] != version or not re.fullmatch('[a-f0-9]{40}', tag_commit)
            or (track == 'lts' and resolved['linux-lts']['commit'] != tag_commit)):
        raise ValueError('inconsistent Alpine release tag resolution')
    return dict(board_repo=URL, board_commit=PIN, kernel_track=track, resolution=resolved)


def proposal(board, version, track):
    resolver = board / 'rockpi4/resolve.py'
    api = runpy.run_path(str(resolver))
    series = api['branch'](version)
    stable = json.loads(sp.check_output(['python3', resolver, '--candidate', '--', version]))
    lock = api['STABLE'].get(series, Path(f'alpine-{series}.lock.json'))
    files = {lock.name: stable}
    if track == 'current':
        # The pinned CLI only proposes stable. Reuse its signed query and validator.
        edge = api['query'](stable['branch'], edge=True)
        records = [dict(name='alpine-release', arch=stable['arch'], **stable['alpine-release']), *edge]
        kernel = api['check'](version, records, None)['linux-lts']
        files['current.lock.json'] = {'version': version, 'linux-lts': kernel}
    return dict(board_commit=PIN, proposal=files)


def check_inputs(board, inputs, record, reference=None, *, with_tools=False):
    resolved = record['resolution']
    packages = {'linux-rockpi4': resolved['linux-lts']['version']}
    noarch = ['rockpi4b-plus-firmware']
    if with_tools:
        noarch.extend(['rockpi4-tools', 'rockpi4b-plus-ucm'])
    for name in ('u-boot-rockpi4', *noarch):
        recipe = (board / 'rockpi4' / name / 'APKBUILD').read_text()
        ver, = re.findall(r'^pkgver=([0-9.]+)$', recipe, re.M)
        rel, = re.findall(r'^pkgrel=([0-9]+)$', recipe, re.M)
        packages[name] = f'{ver}-r{rel}'
    apks = inputs / 'aarch64'
    keys = inputs / 'keys'
    if (inputs.is_symlink() or set(inputs.iterdir()) != {apks, keys} or
            any(p.is_symlink() for p in (keys, apks)) or
            set(apks.iterdir()) != {apks / f'{k}-{v}.apk' for k, v in packages.items()}):
        raise ValueError('unexpected board input or package versions')
    signers = set()
    for path in apks.iterdir():
        if path.is_symlink() or not path.is_file():
            raise ValueError('expected regular APK')
        with gzip.open(path) as stream, tarfile.open(fileobj=stream, mode='r|') as archive:
            sig, meta = archive.next(), archive.next()
            if (not sig or not re.fullmatch(r'\.SIGN\.RSA\.[\w@.+-]+\.rsa\.pub', sig.name)
                    or not meta or meta.name != '.PKGINFO' or not meta.isfile() or meta.size > 65536):
                raise ValueError('expected signed v2 APK')
            signers.add(keys / sig.name[len('.SIGN.RSA.'):])
            file = archive.extractfile(meta)
            if file is None:
                raise ValueError('missing APK metadata')
            info = dict(line.split(' = ', 1) for line in file.read().decode().splitlines()
                        if ' = ' in line)
            arch = 'noarch' if info['pkgname'] in noarch else 'aarch64'
            if (info['arch'] != arch or packages.get(info['pkgname']) != info['pkgver']
                    or path.name != "{pkgname}-{pkgver}.apk".format(**info)):
                raise ValueError('APK identity mismatch')
    if set(keys.iterdir()) != signers or len(signers) != len(packages):
        raise ValueError(f'expected exactly {len(packages)} matching signing keys')
    for key in signers:
        if (key.is_symlink() or not key.is_file() or key.stat().st_size > 8192 or
                not re.fullmatch(rb'-----BEGIN PUBLIC KEY-----\n[A-Za-z0-9+/=\n]+-----END PUBLIC KEY-----\n?',
                                 key.read_bytes())):
            raise ValueError('invalid public key')
    record['board_apks'] = {p.name: describe(p) for p in sorted(apks.iterdir())}
    record['public_keys'] = {p.name: describe(p) for p in sorted(signers)}
    record['input_origin'] = 'external' if reference else 'built'
    if reference:
        prior = json.loads(reference.read_text())
        if (prior['board_apks'] != record['board_apks'] or prior['alpine_version'] != resolved['version']
                or prior['architecture'] != resolved['arch']
                or ((with_tools or 'public_keys' in prior) and prior.get('public_keys') != record['public_keys'])):
            raise ValueError('trusted input manifest mismatch')
        record['input_manifest'] = describe(reference)
    # Use the pinned board builder's offline apk verify gate, including for cache hits.
    sp.run(['bash', '-ec', 'source rockpi4/build.sh; out=$1; branch=$2; kernel_version=$4; check_export "$3"',
            'verify', inputs, resolved['branch'], str(len(packages)), packages['linux-rockpi4']],
           cwd=board, stdout=sys.stderr, check=True)


def finalize(out, base, record, source):
    name = record['artifact']
    suffixes = ['.img.gz', '.img.sha256', '.img.gz.sha256', '.THIRD-PARTY-NOTICES.txt', '.manifest.json']
    if (set(out.iterdir()) != {out / (base + suffix) for suffix in suffixes}
            or any(p.is_symlink() or not p.is_file() for p in out.iterdir())):
        raise ValueError('unexpected image output')
    path = out / (base + '.manifest.json')
    data = json.loads(path.read_text())
    if data.get('firmware_profile') != record['firmware_profile']:
        raise ValueError('firmware profile mismatch')
    notices = out / (base + '.THIRD-PARTY-NOTICES.txt')
    if not notices.stat().st_size or describe(notices) != data.get('notices'):
        raise ValueError('firmware notices mismatch')
    resolved = record['resolution']
    release = resolved['linux-lts']['version'].replace('-r', '-') + '-rockpi4'
    if (data['alpine_version'] != resolved['version'] or data['architecture'] != resolved['arch']
            or data['kernel_release'] != release or data['board_apks'] != record['board_apks']
            or data['image_source'] != source or not re.fullmatch('[a-f0-9]{40}', data['aports_commit'])
            or data['aports_commit'] != resolved['alpine-release']['commit']):
        raise ValueError('image provenance mismatch')
    image = out / (base + '.img.gz')
    with gzip.open(image) as stream:
        if describe(image) != data['compressed'] or digest(stream) != data['image']:
            raise ValueError('image bytes do not match manifest')
    for suffix, key in [('.img', 'image'), ('.img.gz', 'compressed')]:
        sidecar = out / (base + suffix + '.sha256')
        checksum = data[key]['sha256']
        if sidecar.read_text() != f'{checksum}  {base}{suffix}\n':
            raise ValueError('sidecar mismatch')
        sidecar.write_text(f'{checksum}  {name}{suffix}\n')
    path.write_text(json.dumps({**data, **record}, sort_keys=True, indent=2) + '\n')
    for suffix in suffixes:
        (out / (base + suffix)).rename(out / (name + suffix))


def assemble(board, args, base, record):
    parent = args.output.resolve()
    parent.mkdir(parents=True, exist_ok=True)
    target = parent / record['artifact']
    if os.path.lexists(target):
        raise ValueError(f'already exists: {target}')
    if args.save_input and os.path.lexists(args.save_input):
        raise ValueError(f'already exists: {args.save_input}')
    with tempfile.TemporaryDirectory(dir=parent, prefix='.build-') as tmp:
        work = Path(tmp)
        project = work / 'project'
        source = git(ROOT, 'rev-parse', 'HEAD')
        git(ROOT, 'clone', '-q', '--no-local', '--no-checkout', ROOT, project)
        git(project, 'checkout', '-q', '--detach', source)
        project.chmod(0o755)
        for path in project.rglob('*'):
            if '.git' not in path.relative_to(project).parts and not path.is_symlink():
                path.chmod(0o755 if path.is_dir() or path.stat().st_mode & 0o100 else 0o644)
        # Use the committed image assembly scripts, never ignored files or developer output.
        out = project / 'output'
        out.mkdir()
        inputs = work / 'inputs'
        env = dict(os.environ, KERNEL_TRACK=args.kernel, ALPINE_VERSION=record['resolution']['version'])
        env['ROCKPI_APORTS_COMMIT'] = record['resolution']['alpine-release']['commit']
        env['ROCKPI_FIRMWARE_PROFILE'] = record['firmware_profile']
        env.pop('ROCKPI4_WITH_TOOLS', None)
        if args.with_tools:
            env['ROCKPI4_WITH_TOOLS'] = '1'
        if args.board_input:
            for folder, field in [('keys', 'public_keys'), ('aarch64', 'board_apks')]:
                (inputs / folder).mkdir(parents=True)
                for name, expected in record[field].items():
                    copy = inputs / folder / name
                    shutil.copyfile(args.board_input / folder / name, copy)
                    if describe(copy) != expected:
                        raise ValueError('input changed during copy')
        else:
            sp.run(['bash', 'rockpi4/build.sh', inputs], cwd=board, env=env, check=True)
            check_inputs(board, inputs, record, with_tools=args.with_tools)
        host = Path(os.getenv('HOST_RELEASE_OUTPUT', str(parent))) / work.name
        if not host.is_absolute() or ':' in str(host):
            raise ValueError('need an absolute daemon output path without colons')
        env.update(HOST_PROJECT=str(host / 'project'), BOARD_INPUT=str(host / 'inputs'), ENGINE='docker')
        sp.run(['sh', './run-in-container.sh'], cwd=project, env=env, check=True)
        finalize(out, base, record, source)
        if args.save_input:
            shutil.copytree(inputs, args.save_input)
        # Exclusive mkdir also protects against a concurrent successful build.
        target.mkdir()
        for path in sorted(out.iterdir(), key=lambda p: p.suffix == '.json'):
            path.rename(target / path.name)
        print(target)


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument('action', choices=['build', 'propose'], help=argparse.SUPPRESS)
    parser.add_argument('version', nargs='?', default=os.environ.get('ALPINE_VERSION'),
                        help=f'Alpine version (build default: {DEFAULT_VERSION})')
    parser.add_argument('--kernel', choices=['lts', 'current'], default=os.getenv('KERNEL_TRACK', 'lts'))
    parser.add_argument('--check', action='store_true')
    parser.add_argument('--with-tools', action='store_true', help='include optional tools and UCM APKs')
    parser.add_argument('--full-firmware', action='store_true', help='include omitted legacy firmware and Wi-Fi configuration for local use')
    parser.add_argument('--revision', default=os.getenv('IMAGE_REVISION', '0'))
    parser.add_argument('--output', type=Path, default=ROOT / 'output/releases')
    parser.add_argument('--board-input', type=Path)
    parser.add_argument('--input-manifest', type=Path)
    parser.add_argument('--save-input', type=Path)
    args = parser.parse_intermixed_args()
    if args.with_tools and args.action != 'build':
        parser.error('--with-tools is for builds only')
    if args.full_firmware and args.action != 'build':
        parser.error('--full-firmware is for builds only')
    if args.save_input and (args.check or args.board_input or args.action != 'build'):
        parser.error('--save-input requires a fresh build')
    if not re.fullmatch('0|[1-9][0-9]{0,8}', args.revision):
        parser.error('expected a non-negative integer image revision')
    if bool(args.board_input) != bool(args.input_manifest) or (args.board_input and args.action == 'propose'):
        parser.error('use --board-input with --input-manifest on builds only')
    if args.kernel not in ('lts', 'current'):
        parser.error('expected lts or current')
    if args.action == 'propose' and (not args.version or args.check):
        parser.error('specify a candidate version without --check')
    version = args.version if args.version is not None else DEFAULT_VERSION
    if args.kernel == 'current' and not version.startswith('3.24.'):
        parser.error('current is only available for Alpine 3.24; use the native lts track')
    with tempfile.TemporaryDirectory() as tmp:
        board = checkout(Path(tmp) / 'board')
        if args.action == 'propose':
            print(json.dumps(proposal(board, version, args.kernel), indent=2))
            return
        record = resolve(board, version, args.kernel)
        base = f'alpine-rock-pi-4b-plus-{version}-aarch64'
        kernel = record['resolution']['linux-lts']['version']
        suffix = '-tools' if args.with_tools else ''
        record['firmware_profile'] = 'full' if args.full_firmware else 'distribution'
        if args.full_firmware:
            suffix += '-full-fw'
        record.update(image_revision=int(args.revision),
                      artifact=f'{base}-{args.kernel}-{kernel}-img{args.revision}{suffix}')
        if args.board_input:
            check_inputs(board, args.board_input.absolute(), record, args.input_manifest,
                         with_tools=args.with_tools)
        if args.check:
            print(json.dumps(record, indent=2))
        else:
            assemble(board, args, base, record)


if __name__ == '__main__':
    try:
        main()
    except (ValueError, KeyError, OSError, tarfile.TarError, EOFError, sp.CalledProcessError) as error:
        raise SystemExit(f'release: {error}')
