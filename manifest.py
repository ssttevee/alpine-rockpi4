"""Emit a build record without copying any signing credentials."""
import gzip
import hashlib
import json
from pathlib import Path
import sys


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


def main(image, version, aports, source):
    raw = Path(image)
    compressed = Path(image + '.gz')
    info = describe(raw)
    with gzip.open(compressed, 'rb') as f:
        if digest(f) != info:
            raise SystemExit('compressed image does not match raw image')
    media = Path('media')
    config, = (media / 'boot').glob('config-*-rockpi4')
    packages = sorted(Path('repo/aarch64').glob('*.apk'))
    if len(packages) != 3:
        raise SystemExit('expected three board APKs')
    files = [config, media / 'boot/rockpi4.scr', media / 'boot/vmlinuz-rockpi4',
             media / 'boot/initramfs-rockpi4', media / 'boot/modloop-rockpi4',
             media / 'boot/dtbs-rockpi4/rockchip/rk3399-rock-pi-4b-plus.dtb',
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
    main(*sys.argv[1:])
