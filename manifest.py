"""Emit a build record without copying any signing credentials."""
import gzip
import hashlib
import json
from pathlib import Path
import re
import sys


BASE = {'linux-rockpi4', 'rockpi4b-plus-firmware', 'u-boot-rockpi4'}
OPTIONAL = {'rockpi4-tools', 'rockpi4b-plus-ucm'}


def board_packages(directory):
    packages = {}
    for path in sorted(directory.glob('*.apk')):
        match = re.fullmatch(r'(.+)-([0-9][A-Za-z0-9._+~]*-r[0-9]+)\.apk', path.name)
        if not match or path.is_symlink() or not path.is_file() or not path.stat().st_size:
            raise SystemExit(f'invalid board APK: {path}')
        name = match[1]
        if name in packages:
            raise SystemExit(f'duplicate board APK: {name}')
        packages[name] = path
    if packages.keys() not in (BASE, BASE | OPTIONAL):
        raise SystemExit('expected kernel, firmware and U-Boot with both tools and UCM or neither')
    return list(packages.values())


def digest(stream):
    h = hashlib.sha256()
    total = 0
    for block in iter(lambda: stream.read(1024 * 1024), b''):
        total += len(block)
        h.update(block)
    return {'bytes': total, 'sha256': h.hexdigest()}


def describe(path):
    with path.open('rb') as f:
        return digest(f)


def main(image, version, aports, source, dtb):
    raw = Path(image)
    compressed = Path(image + '.gz')
    info = describe(raw)
    with gzip.open(compressed, 'rb') as f:
        if digest(f) != info:
            raise SystemExit('compressed image does not match raw image')
    media = Path('media')
    config, = (media / 'boot').glob('config-*-rockpi4')
    packages = board_packages(Path('repo/aarch64'))
    files = [config, media / 'boot/rockpi4.scr', media / 'boot/vmlinuz-rockpi4',
             media / 'boot/initramfs-rockpi4', media / 'boot/modloop-rockpi4',
             media / dtb,
             media / 'u-boot/rock-pi-4-rk3399/u-boot-rockchip.bin',
             media / 'apks/aarch64/APKINDEX.tar.gz']
    print(json.dumps({
        'alpine_version': version, 'architecture': 'aarch64',
        'aports_commit': aports, 'image_source': source,
        'kernel_release': config.name[len('config-'):],
        'board_apks': {p.name: describe(p) for p in packages},
        'boot_files': {str(p.relative_to(media)): describe(p) for p in files},
        'image': info, 'compressed': describe(compressed),
    }, indent=2, sort_keys=True))


if __name__ == '__main__':
    if sys.argv[1:2] == ['--inputs']:
        packages = board_packages(Path(sys.argv[2]))
        print('yes' if len(packages) > len(BASE) else 'no')
    else:
        main(*sys.argv[1:])
