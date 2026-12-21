#!/usr/bin/env python3
"""Stage a verified offline ROCK Pi 4B+ raw image copy. Never use live media."""
import argparse
import hashlib
import os
from pathlib import Path
import re
import stat
import subprocess
import tarfile
import tempfile

import export_update as export


OFFSET = 32768 * 512
CONFIG = 'boot/rockpi4.txt'
RELEASE = '.alpine-release'
LICENSE_PATHS = {n.lower(): n for n in export.LICENSE_DIRS | export.LICENSE_FILES}
# Stock DTBs retired between the tested 6.18.68 and 7.3.9 images. Do not
# silently delete a source-only DTB just because its suffix looks familiar.
RETIRED = {
    'boot/dtbs-rockpi4/broadcom/bcm2712-rpi-5-b-ovl-rp1.dtb': 'e66272c78024727fd7362eabe62ba83e03f6f50cd7a017bd009e894ba8efd300',
    'boot/dtbs-rockpi4/broadcom/rp1.dtbo': '3b6e3527e00cd230e707eb16ca77f2f3bd62ed91159d7535187569eadaf1ad03',
    'boot/dtbs-rockpi4/cavium/thunder2-99xx.dtb': 'df9a98c864f0a2ae3c2ed6149b3f8f42ac6a0f1f25e7fb2b61a255b1c77b2f2e',
    'boot/dtbs-rockpi4/qcom/sa8775p-ride-r3.dtb': '61380e381b93c24d6ad00520079aa65f5620d550f6f54c8c3d21cd83c022f4a4',
    'boot/dtbs-rockpi4/qcom/sa8775p-ride.dtb': '25bbe2b2ee1cbde9b517d6f22ce721a1bfe3a3ef61a7e008de2c47be93c3be33',
}


def snapshot(path, target, expected, label):
    if not stat.S_ISREG(path.lstat().st_mode):
        raise ValueError(f'{label}: regular file required')
    with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), 'rb') as src:
        info = os.fstat(src.fileno())
        if not stat.S_ISREG(info.st_mode):
            raise ValueError(f'{label}: regular file required')
        with target.open('xb') as dst:
            os.fchmod(dst.fileno(), 0o600)
            export.check(src, {'bytes': info.st_size, 'sha256': expected}, label, dst)


def region(f, size):
    h = hashlib.sha256()
    while size:
        chunk = f.read(min(size, 1024 * 1024))
        if not chunk:
            raise ValueError('truncated input')
        size -= len(chunk)
        h.update(chunk)
    return h.hexdigest()


def boundaries(path):
    size = path.stat().st_size
    with path.open('rb') as f:
        mbr = f.read(512)
        sectors = int.from_bytes(mbr[458:462], 'little')
        end = OFFSET + sectors * 512
        f.seek(OFFSET)
        fat = f.read(512)
        if (mbr[510:] != b'\x55\xaa' or mbr[446] != 128 or mbr[450] != 12 or any(mbr[478:510])
                or int.from_bytes(mbr[454:458], 'little') * 512 != OFFSET or not sectors
                or end > size or size % 512 or fat[510:] != b'\x55\xaa' or fat[11:13] != b'\x00\x02'
                or fat[82:90] != b'FAT32   ' or int.from_bytes(fat[32:36], 'little') != sectors):
            raise ValueError('unexpected FAT32 partition layout')
        for offset in (512, size - 512):
            f.seek(offset)
            if f.read(8) == b'EFI PART':
                raise ValueError('unexpected GPT partition header')
        # A deployed backup may have a Linux partition from the FAT end to EOF.
        if any(mbr[462:478]):
            start = int.from_bytes(mbr[470:474], 'little')
            length = int.from_bytes(mbr[474:478], 'little')
            if (mbr[462] != 0 or mbr[466] != 0x83 or start * 512 != end
                    or not length or (start + length) * 512 != size):
                raise ValueError('unexpected second partition layout')
            f.seek(end + 1024 + 56)  # s_magic in the ext4 superblock
            if f.read(2) != b'\x53\xef':
                raise ValueError('missing ext4 magic in second partition')
        f.seek(0)
        prefix = region(f, OFFSET)
        f.seek(end)
        return size, prefix, fat, region(f, size - end)


def validate(dirs, files):
    configs = [n for n in files if re.fullmatch(r'boot/config-[0-9.]+-[0-9]+-rockpi4', n)]
    if len(configs) != 1:
        raise ValueError('expected one ROCK Pi kernel config')
    listing = ''.join(f'::/{n}/\n' for n in dirs) + ''.join(f'::/{n}\n' for n in files)
    if export.inventory(listing, configs[0].removeprefix('boot/config-')) != (dirs, set(files)):
        raise ValueError('unexpected loader in bundle')
    if (not export.BOOT | {'boot.scr', RELEASE, export.MARKER} <= files.keys()
            or not any(n.endswith('.apk') for n in files) or files['boot.scr'] != files[export.SCRIPT]):
        raise ValueError('incomplete release or inconsistent scripts')


def version(data):
    match = re.fullmatch(rb'alpine-rock-pi-4b-plus-(\d+\.\d+\.\d+) \d+\n?', data)
    if not match:
        raise ValueError('invalid Alpine release marker')
    return match[1]


def read_bundle(path, work):
    # Compare every header with the exporter encoding. Never interpret archive
    # names as host paths, follow links or process extended tar headers.
    dirs, files, sources = [], {}, {}
    with path.open('rb') as f:
        while True:
            block = f.read(512)
            if len(block) != 512 or not any(block):
                raise ValueError('missing SHA256SUMS')
            item = tarfile.TarInfo.frombuf(block, 'ascii', 'strict')
            name = item.name
            canonical = tarfile.TarInfo(name)
            if item.isdir():
                canonical.type, canonical.mode = tarfile.DIRTYPE, 0o755
            else:
                canonical.size = item.size
            if (canonical.tobuf(tarfile.USTAR_FORMAT) != block or not re.fullmatch(r'[a-zA-Z0-9._+,/-]+', name)
                    or len(name) > 99 or any(not p or p.endswith('.') for p in name.split('/'))):
                raise ValueError(f'unsafe or noncanonical member: {name!r}')
            if item.isdir():
                if files or (dirs and name <= dirs[-1]):
                    raise ValueError('unexpected directory order')
                dirs.append(name)
                continue
            if name == 'SHA256SUMS':
                expected = ''.join(f'{h}  {n}\n' for n, h in files.items()).encode('ascii')
                if item.size != len(expected) or f.read(item.size) != expected:
                    raise ValueError('SHA256SUMS mismatch')
                padding = (-f.tell() - 1024) % tarfile.RECORDSIZE + 1024
                if f.read(padding + 1) != bytes(padding):
                    raise ValueError('invalid tar trailer')
                break
            if (files and name <= next(reversed(files))) or (not item.size and name != export.MARKER):
                raise ValueError('unordered, duplicate or empty file')
            sources[name] = work / f'payload-{len(files)}'
            with sources[name].open('xb') as dst:
                h = hashlib.sha256()
                remaining = item.size
                while remaining:
                    chunk = f.read(min(remaining, 1024 * 1024))
                    if not chunk:
                        raise ValueError('truncated member')
                    dst.write(chunk)
                    h.update(chunk)
                    remaining -= len(chunk)
                files[name] = h.hexdigest()
            if any(f.read(-item.size % 512)):
                raise ValueError('invalid tar padding')
    validate(set(dirs), files)
    if CONFIG in files:
        with sources[CONFIG].open('rb') as config:
            if any(line.strip() and not line.startswith(b'#') for line in config):
                raise ValueError('active overlay configuration in bundle')
    return set(dirs), files, sources


def mtools(work, cmd, *args, stdout=subprocess.PIPE):
    # A fixed relative filename prevents mtools interpreting @@ in host paths.
    return subprocess.run([cmd, '-i', f'disk.img@@{OFFSET}', *args], cwd=work, check=True,
                          stdin=subprocess.DEVNULL, stdout=stdout).stdout


def inspect(work):
    dirs, files, seen = set(), {}, set()
    listing = mtools(work, 'mdir', '-abs', '::/').decode('ascii')
    for line in listing.split('\n')[:-1]:
        name = line.removeprefix('::/').removesuffix('/')
        if (not line.startswith('::/') or name.lower() in seen or not re.fullmatch(r'[a-zA-Z0-9._+,/-]+', name)
                or any(not p or p.endswith('.') for p in name.split('/'))):
            raise ValueError(f'unsafe FAT path: {line!r}')
        seen.add(name.lower())
        if LICENSE_PATHS.get(name.lower(), name) != name:
            raise ValueError(f'noncanonical firmware license path: {name}')
        if name.lower() in ('.old', '.new'):
            raise ValueError('existing recovery data')
        if line.endswith('/'):
            dirs.add(name)
        else:
            with tempfile.TemporaryFile(dir=work) as data:
                mtools(work, 'mcopy', '::/' + name, '-', stdout=data)
                if name in export.LICENSE_FILES and not data.tell():
                    raise ValueError(f'empty firmware license: {name}')
                data.seek(0)
                files[name] = hashlib.file_digest(data, 'sha256').hexdigest()
    if not listing.endswith('\n') or any('/' in n and n.rsplit('/', 1)[0] not in dirs for n in dirs | files.keys()):
        raise ValueError('incomplete FAT listing')
    if (dirs & export.LICENSE_FILES or files.keys() & export.LICENSE_DIRS
            or (export.LICENSE_ROOT in dirs and not export.LICENSE_FILES <= files.keys())):
        raise ValueError('incomplete firmware licenses')
    return dirs, files


def managed_file(name):
    # Only regular files created by the menu; directories still need validation.
    return managed(name) and not re.fullmatch(r'boot/rockpi4\.txt\.bak\.[A-Za-z0-9]{6}', name)


def managed(name):
    root = name.split('/')[0]
    return root in ('boot', 'apks', 'boot.scr', RELEASE) and not name.startswith('boot/overlays/')


def apply(source, bundle, output, source_sha256, bundle_sha256):
    if os.path.lexists(output):
        raise FileExistsError(output)
    with tempfile.TemporaryDirectory(dir=output.parent) as tmp:
        work = Path(tmp)
        disk, archive = work / 'disk.img', work / 'update.tar'
        snapshot(bundle, archive, bundle_sha256, 'bundle')
        dirs, files, sources = read_bundle(archive, work)
        snapshot(source, disk, source_sha256, 'source')
        outside = boundaries(disk)
        old_dirs, old = inspect(work)
        managed_dirs = {n for n in old_dirs if managed(n)}
        replace = {n: h for n, h in old.items() if managed_file(n)}
        validate(managed_dirs, replace)
        # Shared license directories are never removed, even on downgrade.
        for name in export.LICENSE_FILES & files.keys() & old.keys():
            replace[name] = old[name]
        for n in replace.keys() - files.keys():
            if n.startswith('boot/dtbs-rockpi4/') and RETIRED.get(n) != replace[n]:
                raise ValueError(f'unrecognized source-only DTB: {n}')
        if version(mtools(work, 'mcopy', '::/' + RELEASE, '-')) != version(sources[RELEASE].read_bytes()):
            raise ValueError('Alpine version mismatch')
        if CONFIG in old:
            replace.pop(CONFIG)
            files.pop(CONFIG, None)
        if 'boot/overlays' in old_dirs:
            dirs.add('boot/overlays')
        expected = {n: h for n, h in old.items() if n not in replace} | files
        for n in sorted(replace):
            mtools(work, 'mdel', '::/' + n)
        for n in sorted(managed_dirs - dirs, reverse=True):
            mtools(work, 'mrd', '::/' + n)
        for n in sorted(dirs - old_dirs):
            mtools(work, 'mmd', '::/' + n)
        for n in files:
            mtools(work, 'mcopy', sources[n].name, '::/' + n)
        if boundaries(disk) != outside or inspect(work) != (old_dirs - managed_dirs | dirs, expected):
            raise ValueError('staged image verification failed')
        with disk.open('rb') as f:
            os.fsync(f.fileno())
            digest = hashlib.file_digest(f, 'sha256').hexdigest()
        os.link(disk, output)
        return digest


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ('source', 'bundle', 'output'):
        parser.add_argument(arg, type=Path)
    parser.add_argument('--source-sha256', required=True)
    parser.add_argument('--bundle-sha256', required=True)
    try:
        print(apply(**vars(parser.parse_args())))
    except (OSError, ValueError, tarfile.TarError, subprocess.CalledProcessError) as exc:
        parser.error(str(exc))
