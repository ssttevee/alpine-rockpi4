#!/bin/sh
set -eu
. ./distribution.sh
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
MKSQUASHFS_OPTS='-processors 1 -no-progress'
ROCKPI_FIRMWARE_PROFILE=full
prepare_distribution "$work"
[ ! -e firmware.exclude ]
ROCKPI_FIRMWARE_PROFILE=distribution
prepare_distribution "$work"
[ "$(sort -u firmware.exclude | wc -l)" -eq 11 ]
mkdir -p tree/modules/drivers tree/modules/firmware/brcm
for d in starfire io_edgeport io_ti ti_usb_3410_5052 whiteheat; do echo module > "tree/modules/drivers/$d.ko"; done
for f in $(legacy_firmware) modules/firmware/brcm/keep.zst modules/firmware/edgeport/keep.bin.zst; do
    mkdir -p "tree/${f%/*}"; echo test > "tree/$f"
done
if command -v mksquashfs >/dev/null; then
    mksquashfs "$work/tree" out $MKSQUASHFS_OPTS -comp xz -exit-on-error >/dev/null
    unsquashfs -l out > list
    grep -Fxq squashfs-root/modules/firmware/edgeport/keep.bin.zst list
    grep -Fxq squashfs-root/modules/firmware/brcm/keep.zst list
else
    for f in tree/modules/drivers/*; do echo "squashfs-root/${f#tree/}"; done > list
fi
verify_distribution
mkdir -p unpack/lib/firmware; echo bad > unpack/lib/firmware/whiteheat.fw
if verify_distribution 2>/dev/null; then exit 1; fi
rm unpack/lib/firmware/whiteheat.fw
echo squashfs-root/modules/firmware/ti_5052.fw.zst >> list
if verify_distribution 2>/dev/null; then exit 1; fi
ROCKPI_FIRMWARE_PROFILE=invalid
if prepare_distribution "$work" 2>/dev/null; then exit 1; fi
echo 'Distribution checks passed'
