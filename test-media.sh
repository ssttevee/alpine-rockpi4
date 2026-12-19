#!/bin/sh
set -eu
ROOT=$(mktemp -d)
trap 'rm -rf "$ROOT"' EXIT
cmd=${1:-$ROOT/boot.cmd}
if [ $# -eq 0 ]; then
    . ./mkimg.rockpi4bplus.sh
    rockpi_boot_config
    render_rockpi_boot boot.cmd > "$cmd"
fi
# Exercise both controller mappings without accessing any actual devices.
for number in 0 1; do
    (
        devtype=mmc devnum=$number distro_bootpart=1
        kernel_addr_r=kernel fdt_addr_r=dtb ramdisk_addr_r=ram
        test() {
            if [ "$1" = -e ]; then
                [ "$*" = "-e mmc $number:1 /boot/rockpi4.txt" ] || exit 1
                return 1
            fi
            command test "$@"
        }
        setenv() { case $1 in rdsize) rdsize=$2;; bootargs) shift; bootargs=$*;; *) exit 1;; esac; }
        load() {
            [ "$1:$2" = "mmc:$number:1" ] || exit 1
            case "$3:$4" in
                dtb:/boot/dtbs-rockpi4/rockchip/rk3399-rock-pi-4b-plus.dtb) filesize=aaa;;
                ram:/boot/initramfs-rockpi4) filesize=bbb;;
                kernel:/boot/vmlinuz-rockpi4) filesize=ccc;;
                *) exit 1;;
            esac
        }
        bootefi() {
            [ "$*" = 'kernel ram:bbb dtb' ] || exit 1
            [ "$bootargs" = "modules=loop,squashfs,sd-mod,usb-storage,pl330,rtc-rk808 quiet console=tty1 console=ttyS2,1500000n8 alpine_repo=/media/mmcblk${number}p1/apks" ] || exit 1
            exit 0
        }
        . "$cmd"
        exit 1
    )
done
for problem in device partition controller missing; do
    (
        devtype=mmc devnum=1 distro_bootpart=1
        kernel_addr_r=kernel fdt_addr_r=dtb ramdisk_addr_r=ram
        case $problem in device) devtype=usb;; partition) distro_bootpart=2;; controller) devnum=2;; esac
        load() { [ "$problem" = missing ] && return 1; exit 0; }
        bootefi() { exit 0; }
        setenv() { :; }
        . "$cmd"
    ) && { echo "Unexpected boot: $problem"; exit 1; } || :
done
. ./select-media.sh
mkdir -p "$ROOT/tmp" "$ROOT/proc"
repofile=$ROOT/tmp/repositories
umount() { echo "$1" >> "$ROOT/unmounted"; }
for n in 0 1; do
    dir=/media/mmcblk${n}p1
    mkdir -p "$ROOT$dir/apks/aarch64" "$ROOT$dir/boot"
    touch "$ROOT$dir/apks/.boot_repository"
    echo index > "$ROOT$dir/apks/aarch64/APKINDEX.tar.gz"
    echo modules > "$ROOT$dir/boot/modloop-rockpi4"
    echo "/dev/mmcblk${n}p1 $dir vfat ro 0 0" >> "$ROOT/proc/mounts"
done
for n in 0 1; do
    ALPINE_REPO=/media/mmcblk${n}p1/apks
    : > "$ROOT/unmounted"
    printf '/media/mmcblk%sp1/host.apkovl.tar.gz\n' 0 1 > "$ROOT/tmp/apkovls"
    rockpi_select_media
    [ "$(cat "$ROOT/unmounted")" = "/media/mmcblk$((1-n))p1" ]
    [ "$(cat "$repofile")" = "$ALPINE_REPO" ]
    [ "$(cat "$ROOT/tmp/apkovls")" = "${ALPINE_REPO%/apks}/host.apkovl.tar.gz" ]
done
umount() { return 1; }
if rockpi_select_media; then exit 1; fi
rm "$ROOT$ALPINE_REPO/.boot_repository"
if rockpi_select_media; then exit 1; fi
ALPINE_REPO=http://example.invalid/apks
rockpi_select_media
