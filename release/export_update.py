#!/usr/bin/env python3
"""Export a verified ROCK Pi 4B+ diskless image as a setup-bootable source."""
import argparse
import gzip
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import tarfile
import tempfile
import zlib

LOADER = 'u-boot/rock-pi-4-rk3399/u-boot-rockchip.bin'
INDEX = 'apks/aarch64/APKINDEX.tar.gz'
DTB = 'boot/dtbs-rockpi4/rockchip/rk3399-rock-pi-4b-plus.dtb'
SCRIPT = 'boot/rockpi4.scr'
MARKER = 'apks/.boot_repository'
LICENSE_ROOT = 'licenses/rockpi4b-plus-firmware'
LICENSE_DIRS = {'licenses', LICENSE_ROOT}
LICENSE_FILES = {LICENSE_ROOT + '/' + n for n in ('LICENSE.rockchip', 'LICENSE.rkwifibt', 'NOTICE')}
BOOT = {INDEX, DTB, SCRIPT, 'boot/vmlinuz-rockpi4', 'boot/initramfs-rockpi4', 'boot/modloop-rockpi4'}


def inventory(listing, release):
    """Validate literal FAT paths before passing any names to mcopy or tar."""
    allowed = BOOT | LICENSE_FILES | {'boot.scr', '.alpine-release', MARKER, 'boot/rockpi4.txt',
                      'boot/config-' + release, 'boot/System.map-' + release}
    dirs, files, seen = set(), set(), set()
    for line in listing.splitlines():
        name = line.removeprefix('::/').removesuffix('/')
        if (not line.startswith('::/') or name.lower() in seen or len(name) > 99
                or not re.fullmatch(r'[a-zA-Z0-9._+,/-]+', name)
                or any(not part or part.endswith('.') for part in name.split('/'))):
            raise ValueError(f'unsafe or duplicate FAT path: {line!r}')
        seen.add(name.lower())
        if line.endswith('/'):
            if name in ('u-boot', 'u-boot/rock-pi-4-rk3399'):
                continue
            if (name not in LICENSE_DIRS and name not in ('boot', 'boot/overlays', 'apks', 'apks/aarch64', 'boot/dtbs-rockpi4')
                    and not name.startswith('boot/dtbs-rockpi4/')):
                raise ValueError(f'unexpected directory: {name}')
            dirs.add(name)
        elif name != LOADER:
            if (name not in allowed and not re.fullmatch(r'boot/dtbs-rockpi4/.+\.dtbo?', name)
                    and not re.fullmatch(r'apks/aarch64/(?!u-boot)[a-z0-9][a-z0-9A-Z+_.-]+-r[0-9]+\.apk', name)):
                raise ValueError(f'unexpected file: {name}')
            files.add(name)
    for name in dirs | files:
        if '/' in name and name.rsplit('/', 1)[0] not in dirs:
            raise ValueError(f'missing parent: {name}')
    if dirs & LICENSE_DIRS and not LICENSE_FILES <= files:
        raise ValueError('incomplete firmware licenses')
    return dirs, files


def check(stream, record, label, destination=None):
    count = 0
    digest = hashlib.sha256()
    while chunk := stream.read(1024 * 1024):
        count += len(chunk)
        if count > record['bytes']:
            raise ValueError(f'{label} exceeds expected size')
        digest.update(chunk)
        if destination is not None:
            destination.write(chunk)
    if record != {'bytes': count, 'sha256': digest.hexdigest()}:
        raise ValueError(f'{label} size or SHA-256 mismatch')


def unpack(image, raw, info):
    with image.open('rb') as source, raw.open('xb') as target:
        check(source, info['compressed'], 'compressed')
        source.seek(0)
        with gzip.GzipFile(fileobj=source) as data:
            check(data, info['image'], 'image', target)
    with raw.open('rb') as f:
        mbr = f.read(512)
    start = int.from_bytes(mbr[454:458], 'little')
    size = int.from_bytes(mbr[458:462], 'little')
    if (mbr[510:] != b'\x55\xaa' or mbr[446] != 128 or mbr[450] != 12 or any(mbr[462:510])
            or start != 32768 or not size or (start + size) * 512 != raw.stat().st_size):
        raise ValueError('unexpected boot partition layout')
    return f'{raw}@@{start * 512}'


def archive(fat, info, target):
    release = info['kernel_release']
    records = info['boot_files']
    expected = BOOT | {'boot/config-' + release}
    if set(records) != expected | {LOADER}:
        raise ValueError('unexpected manifest boot paths')
    listing = subprocess.check_output(['mdir', '-i', fat, '-a', '-b', '-s', '::/']).decode('ascii')
    dirs, files = inventory(listing, release)
    if 'license_files' in info or files & LICENSE_FILES:
        licenses = info.get('license_files')
        if not isinstance(licenses, dict) or set(licenses) != LICENSE_FILES or not LICENSE_FILES <= files:
            raise ValueError('manifest license_files must match firmware licenses')
        records = records | licenses
        expected |= LICENSE_FILES
    missing = (expected | {'.alpine-release', 'boot.scr', MARKER}) - files
    if missing or not any(n.endswith('.apk') for n in files):
        raise ValueError(f'incomplete boot source or APK repository: {sorted(missing)}')
    sums = []
    with tarfile.open(target, 'x:', format=tarfile.USTAR_FORMAT) as tar, tempfile.TemporaryFile() as data:
        for name in sorted(dirs):
            member = tarfile.TarInfo(name)
            member.type = tarfile.DIRTYPE
            member.mode = 0o755
            tar.addfile(member)
        for name in sorted(files):
            # Never let mtools choose host filenames, even for recursive trees.
            data.seek(0)
            data.truncate()
            subprocess.run(['mcopy', '-i', fat, '::/' + name, '-'], stdout=data, check=True)
            size = data.tell()
            data.seek(0)
            digest = hashlib.file_digest(data, 'sha256').hexdigest()
            if not size and name != MARKER:
                raise ValueError(f'empty file: {name}')
            if name in expected or name == 'boot.scr':
                record = records[SCRIPT if name == 'boot.scr' else name]
                if record != {'bytes': size, 'sha256': digest}:
                    raise ValueError(f'boot file mismatch: {name}')
            data.seek(0)
            if name == '.alpine-release':
                prefix = 'alpine-rock-pi-4b-plus-' + info['alpine_version'] + ' '
                if not data.read(256).startswith(prefix.encode()):
                    raise ValueError('wrong Alpine release')
            if name == 'boot/rockpi4.txt' and any(line.strip() and not line.startswith(b'#') for line in data):
                raise ValueError('non-stock overlay configuration')
            data.seek(0)
            member = tarfile.TarInfo(name)
            member.size = size
            tar.addfile(member, data)
            sums.append(f'{digest}  {name}\n')
        data.seek(0)
        data.write(''.join(sums).encode('ascii'))
        member = tarfile.TarInfo('SHA256SUMS')
        member.size = data.tell()
        data.seek(0)
        tar.addfile(member, data)


def unique_object(pairs):
    result = dict(pairs)
    if len(result) != len(pairs):
        raise ValueError('duplicate manifest key')
    return result


def export(image, output):
    if os.path.lexists(output):
        raise FileExistsError(output)
    if not image.name.endswith('.img.gz'):
        raise ValueError('expected .img.gz')
    stem = image.name.removesuffix('.img.gz')
    manifest = image.with_name(stem + '.manifest.json')
    if any(p.is_symlink() or not p.is_file() for p in (image, manifest)):
        raise ValueError('expected regular image and adjacent manifest')
    info = json.loads(manifest.read_bytes(), object_pairs_hook=unique_object)
    if (not isinstance(info, dict) or info['architecture'] != 'aarch64' or info.get('artifact', stem) != stem
            or not re.fullmatch(r'[0-9.]+-[0-9]+-rockpi4', info['kernel_release'])):
        raise ValueError('wrong architecture, artifact or kernel')
    with tempfile.TemporaryDirectory() as work, tempfile.TemporaryDirectory(dir=output.parent) as staging:
        fat = unpack(image, Path(work) / 'disk.img', info)
        target = Path(staging) / 'bundle.tar'
        archive(fat, info, target)
        with target.open('rb') as f:
            digest = hashlib.file_digest(f, 'sha256').hexdigest()
        os.link(target, output)  # atomic publication without replacing an existing file
        return digest


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('image', type=Path)
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    try:
        print(export(args.image, args.output))
    except (OSError, EOFError, ValueError, TypeError, KeyError, zlib.error, subprocess.CalledProcessError) as exc:
        parser.error(str(exc))
