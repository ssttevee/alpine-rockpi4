#!/bin/sh
# Run the rendered script with command shims. A boot attempt is observable even
# when bootefi returns failure; negative tests must not just check exit status.
set -efu
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cmd=${1:-$work/boot.cmd}
if [ $# = 0 ]; then
    . ./mkimg.rockpi4bplus.sh
    rockpi_boot_config
    render_rockpi_boot boot.cmd > "$cmd"
fi
simulate() (
    devtype=mmc devnum=$number distro_bootpart=1
    kernel_addr_r=kernel fdt_addr_r=dtb ramdisk_addr_r=ram fdtoverlay_addr_r=scratch
    overlays=stale
    setenv() {
        case $1 in
            overlays) overlays=${2-};;
            rdsize) rdsize=$2;;
            bootargs) shift; bootargs=$*;;
            *) exit 2;;
        esac
    }
    test() {
        case $1 in
            -e) [ "$*" = "-e mmc $number:1 /boot/rockpi4.txt" ] || exit 2; return 0;;
        esac
        if [ "${2-}" = '=~' ]; then
            [ "$#" = 3 ] || exit 2
            printf '%s\n' "$1" | LC_ALL=C grep -Eq "$3"
        else
            command test "$@"
        fi
    }
    itest() { [ "$((0x$1))" "$2" "$((0x$3))" ]; }
    env() {
        if [ "$*" = 'exists overlays' ]; then [ -n "$overlays" ]; return; fi
        [ "$*" = 'import -t -r scratch 80 overlays' ] || exit 2
        case $scenario in
            import) return 1;;
            comments) :;;
            invalid) overlays="first $bad";;
            *) overlays='first second-2_x';;
        esac
    }
    load() {
        [ "$1:$2" = "mmc:$number:1" ] || exit 2
        case "$3:$4:${5-}" in
            dtb:/boot/dtbs-rockpi4/rockchip/rk3399-rock-pi-4b-plus.dtb:) filesize=f961;;
            ram:/boot/initramfs-rockpi4:) filesize=bbb;;
            kernel:/boot/vmlinuz-rockpi4:) filesize=ccc;;
            scratch:/boot/rockpi4.txt:1001)
                case $scenario in
                    unreadable) return 1;;
                    empty) filesize=0;;
                    long) filesize=1001;;
                    *) filesize=80;;
                esac;;
            scratch:/boot/overlays/*.dtbo:40001)
                overlay=$4; filesize=100
                case $overlay in
                    /boot/overlays/first.dtbo) :;;
                    /boot/overlays/second-2_x.dtbo)
                        case $scenario in
                            missing) return 1;;
                            oversized) filesize=40001;;
                            truncated) filesize=ff;;
                            short) filesize=27;;
                        esac;;
                    *) exit 2;;
                esac;;
            *) exit 2;;
        esac
    }
    fdt() {
        case $* in
            'move dtb dtb 80000') [ "$scenario" != move ];;
            'addr scratch') [ "$scenario" != header ] || return 1; active=scratch;;
            'addr dtb') active=dtb;;
            'header get rockpi_size totalsize') rockpi_size=100;;
            'apply scratch')
                [ "$active" = dtb ] || exit 2
                echo "$overlay" >> "$work/log"
                if [ "$scenario" = apply ] && [ "$overlay" != /boot/overlays/first.dtbo ]; then return 1; fi;;
            *) exit 2;;
        esac
    }
    bootefi() {
        [ "$*" = 'kernel ram:bbb dtb' ] || exit 2
        [ "$bootargs" = "modules=loop,squashfs,sd-mod,usb-storage,pl330,rtc-rk808 quiet console=tty1 console=ttyS2,1500000n8 alpine_repo=/media/mmcblk${number}p1/apks" ] || exit 2
        echo boot >> "$work/log"
        exit 0
    }
    . "$cmd"
)
reject() {
    : > "$work/log"
    rc=0
    simulate > "$work/console" || rc=$?
    [ "$rc" = 1 ] && [ "$(cat "$work/log")" = "$1" ] || {
        echo "Unexpected $scenario result ($rc): $(cat "$work/log")" >&2; exit 1
    }
}
for number in 0 1; do
    scenario=valid
    : > "$work/log"
    simulate > "$work/console"
    [ "$(cat "$work/log")" = '/boot/overlays/first.dtbo
/boot/overlays/second-2_x.dtbo
boot' ] || { echo 'missing or unordered overlays' >&2; exit 1; }
    for scenario in empty comments; do
        : > "$work/log"
        simulate
        [ "$(cat "$work/log")" = boot ] || exit 1
    done
    for scenario in long unreadable import move header; do reject ''; done
    for scenario in oversized missing short truncated; do reject /boot/overlays/first.dtbo; done
    scenario=apply
    reject '/boot/overlays/first.dtbo
/boot/overlays/second-2_x.dtbo'
    scenario=invalid
    for bad in ../escape /absolute a/b '*.dtbo' 'a;reset' 'a:b' 'a=b' 'a\b' 'foo.dtbo'; do
        reject /boot/overlays/first.dtbo
    done
done
