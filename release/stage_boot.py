#!/usr/bin/env python3
"""Refresh a trusted raw image copy from a verified stage-kernel.sh set."""
import argparse
import hashlib
import os
from pathlib import Path
import stat
import subprocess
import tempfile

import apply_update as media
from export_update import DTB

KERNEL = 'boot/vmlinuz-rockpi4'
PAIR = ('boot/initramfs-rockpi4', 'boot/modloop-rockpi4')
PATHS = (KERNEL, *PAIR, DTB)


def snapshot_set(staged, work, sums_sha256):
    for parent in reversed(Path(DTB).parents):
        if not stat.S_ISDIR((staged / parent).lstat().st_mode):
            raise ValueError(f'{parent}: directory required')
    sums = work / 'sums'
    media.snapshot(staged / 'SHA256SUMS', sums, sums_sha256, 'SHA256SUMS')
    records = sums.read_bytes().split(b'\n')
    if len(records) != len(PATHS) + 1 or records.pop():
        raise ValueError('invalid SHA256SUMS')
    hashes = {}
    for name, line in zip(PATHS, records):
        if line[64:] != b'  ' + name.encode():
            raise ValueError('invalid SHA256SUMS')
        hashes[name] = line[:64].decode('ascii')
        media.snapshot(staged / name, work / Path(name).name, hashes[name], name)
    return hashes


def stage(source, staged, output, source_sha256, sums_sha256, alpine_version):
    if os.path.lexists(output):
        raise FileExistsError(output)
    with tempfile.TemporaryDirectory(dir=output.parent) as tmp:
        work = Path(tmp)
        disk = work / 'disk.img'
        hashes = snapshot_set(staged, work, sums_sha256)
        media.snapshot(source, disk, source_sha256, 'source')
        outside = media.boundaries(disk)
        dirs, old = media.inspect(work)
        media.validate({n for n in dirs if media.managed(n)},
                       {n: h for n, h in old.items() if media.managed_file(n)})
        marker = media.mtools(work, 'mcopy', '::/' + media.RELEASE, '-')
        if media.version(marker) != alpine_version.encode('ascii'):
            raise ValueError('Alpine version mismatch')
        if any(old[n] != hashes[n] for n in (KERNEL, DTB)):
            raise ValueError('kernel or DTB mismatch')
        for name in PAIR:
            media.mtools(work, 'mcopy', '-o', Path(name).name, '::/' + name)
        if media.boundaries(disk) != outside or media.inspect(work) != (dirs, old | hashes):
            raise ValueError('staged image verification failed')
        with disk.open('rb') as f:
            os.fsync(f.fileno())
            digest = hashlib.file_digest(f, 'sha256').hexdigest()
        os.link(disk, output)
        return digest


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ('source', 'staged', 'output'):
        parser.add_argument(arg, type=Path)
    parser.add_argument('--source-sha256', required=True)
    parser.add_argument('--sums-sha256', required=True)
    parser.add_argument('--alpine-version', required=True)
    try:
        print(stage(**vars(parser.parse_args())))
    except (OSError, ValueError, subprocess.CalledProcessError) as exc:
        parser.error(str(exc))
