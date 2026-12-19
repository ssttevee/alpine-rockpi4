#!/bin/sh
# Run inside the disposable Alpine container in .github/workflows/offline.yml.
set -eu

for file in *.sh ci/*.sh; do sh -n "$file"; done
python3 -m py_compile *.py
python3 test-manifest.py -v
python3 test-install.py -v
echo 'Simulated USB recovery (command shim only)'
sh test-flash.sh

echo 'Clock policy and installed mkinitfs integration'
sh test-clock.sh
sh test-stage.sh
sh init-media.sh /usr/share/mkinitfs/initramfs-init init

echo 'Default boot script, media selection and overlay policy'
. ./mkimg.rockpi4bplus.sh
rockpi_boot_config
render_rockpi_boot boot.cmd > rendered.cmd
sh -n rendered.cmd
sh test-media.sh "$PWD/rendered.cmd"
sh test-overlays.sh "$PWD/rendered.cmd"
mkimage -A arm64 -O linux -T script -C none -n rockpi4 -d rendered.cmd boot.scr
# Legacy script payloads start with a big-endian size and a zero terminator.
dumpimage -T script -p 0 -o payload boot.scr
python3 - <<'PY'
from pathlib import Path
import struct
script = Path('rendered.cmd').read_bytes()
if Path('payload').read_bytes() != struct.pack('>II', len(script), 0) + script:
    raise SystemExit('unexpected boot script payload')
PY

DESTDIR=$PWD/media
install_rockpi_config
test -d "$DESTDIR/boot/overlays"
test -s "$DESTDIR/boot/rockpi4.txt"
if grep -v '^#' "$DESTDIR/boot/rockpi4.txt"; then exit 1; fi

# Exercise the sample overlay dependency on an empty tree. Testing the
# board's aliases and audio routing separately requires a real kernel DTB.
printf '/dts-v1/; / { };\n' | dtc -I dts -O dtb -o empty.dtb
for name in marker replace; do
    dtc -@ -I dts -O dtb -o "$name.dtbo" "overlays/$name.dts"
done
fdtoverlay -i empty.dtb -o result.dtb marker.dtbo replace.dtbo
test "$(fdtget -t s result.dtb /rockpi4-overlay-test marker)" = second
