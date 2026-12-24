#!/bin/sh
set -eu
. ./mkimg.rockpi4bplus.sh
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
# Simulate the extracted tree; release assembly uses real unsquashfs.
unsquashfs() { cp -a fixture firmware-check; }
root=fixture/modules/firmware
ALPINE_VERSION=3.25.1
mkdir -p "$root/brcm" "$root/intel" "$root/rockchip"
for fw in $(rockpi_standard_firmware); do echo data > "$root/$fw"; done
for hw in hw2.0 hw2.1; do
    dir=$root/ath11k/WCN6855/$hw/nfa765
    mkdir -p "$dir"
    echo data > "$dir/target"
    for f in amss.bin m3.bin Notice.txt; do ln -s target "$dir/$f.zst"; done
done
mkdir -p "$root/ath12k/QCC2072/hw1.0"
echo text > "$root/ath12k/QCC2072/hw1.0/Notice.txt.zst"
check() {
    rm -rf firmware-check
    if verify_rockpi_firmware modloop "$1"; then actual=pass; else actual=fail; fi
    [ "$actual" = "$2" ] || { echo "$1: expected $2, got $actual" >&2; exit 1; }
}
check 6.18.60-0-rockpi4 pass
check 7.3.9-0-rockpi4 fail
dir=$root/ath12k/WCN7850/hw2.0/ncm865
mkdir -p "$dir"
check 6.18.60-0-rockpi4 fail
ln -s ../../../QCC2072/hw1.0/Notice.txt.zst "$dir/Notice.txt.zst"
check 7.3.9-0-rockpi4 pass
rm "$root/brcm/BCM4345C0.raspberrypi,4-model-a.hcd.zst"
check 7.3.9-0-rockpi4 fail
ALPINE_VERSION=3.24.4
check 7.3.9-0-rockpi4 pass
mv "$root/rockchip/dptx.bin.zst" "$root/rockchip/target"
ln -s target "$root/rockchip/dptx.bin.zst"
check 6.18.60-0-rockpi4 fail
mv -f "$root/rockchip/target" "$root/rockchip/dptx.bin.zst"
check 6.18.60-0-rockpi4 pass
rm "$root/ath12k/QCC2072/hw1.0/Notice.txt.zst"
check 6.18.60-0-rockpi4 fail
check 7.3.10-0-rockpi4 fail
