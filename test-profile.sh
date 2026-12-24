#!/bin/sh
set -e
. "${1:?aports scripts directory}/mkimg.base.sh"
. ./mkimg.rockpi4bplus.sh
ARCH=aarch64
unset ROCKPI_OFFLINE
profile_rockpi4bplus
for pkg in rockpi4-tools rockpi4b-plus-ucm alsa-utils; do
    case " $apks " in *" $pkg "*) exit 1;; esac
done
(
    ROCKPI_OFFLINE=yes
    profile_rockpi4bplus
    for pkg in rockpi4-tools rockpi4b-plus-ucm alsa-utils; do
        case " $apks " in *" $pkg "*) ;; *) echo "Missing offline $pkg" >&2; exit 1;; esac
    done
)
[ "$kernel_flavors" = rockpi4 ]
[ "$kernel_cmdline" = 'console=tty1 console=ttyS2,1500000n8' ] || { echo 'Serial settings differ from RK3399 U-Boot' >&2; exit 1; }
[ "$modloop_sign" = yes ]
for fw in ath11k/QCA2066/hw2.1/Notice.txt.zst ath11k/QCA6698AQ/hw2.1/amss.bin.zst \
          ath11k/QCA6698AQ/hw2.1/m3.bin.zst ath12k/QCC2072/hw1.0/Notice.txt.zst; do
    printf '%s\n' $modloopfw | grep -Fxq "$fw" || { echo "Missing modloop target: $fw" >&2; exit 1; }
done
# Built-in drivers are invisible to update-kernel's module scan.
for version in 3.24.4 3.25.1; do (
    ALPINE_VERSION=$version
    profile_rockpi4bplus
    for fw in brcm/BCM43430A1.hcd.zst brcm/BCM43430A1.radxa,rockpi4b-plus.hcd \
              intel/ibt-11-5.ddc.zst intel/ibt-11-5.sfi.zst \
              intel/ibt-12-16.ddc.zst intel/ibt-12-16.sfi.zst rockchip/dptx.bin.zst; do
        printf '%s\n' $modloopfw | grep -Fxq "$fw" || { echo "Missing $ALPINE_VERSION: $fw" >&2; exit 1; }
    done
    case $ALPINE_VERSION in 3.24.*) count=21;; *) count=23;; esac
    [ "$(printf '%s\n' $modloopfw | sort -u | grep -c '^brcm/BCM.*\.hcd\.zst$')" = "$count" ]
    for fw in BCM43430B0.raspberrypi,model-zero-3-w BCM4345C0.raspberrypi,4-model-a; do
        if printf '%s\n' $modloopfw | grep -Fxq "brcm/$fw.hcd.zst"; then
            [ "$ALPINE_VERSION" = 3.25.1 ]
        else
            [ "$ALPINE_VERSION" = 3.24.4 ]
        fi
    done
); done
[ -z "$grub_mod" ] && [ -z "$uboot_install" ] || exit 1
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
render_rockpi_boot boot.cmd > "$tmp/boot.cmd"
sh test-media.sh "$tmp/boot.cmd"
sh test-overlays.sh "$tmp/boot.cmd"
DESTDIR=$tmp/media
install_rockpi_config
[ -d "$DESTDIR/boot/overlays" ]
[ -s "$DESTDIR/boot/rockpi4.txt" ]
if grep -v '^#' "$DESTDIR/boot/rockpi4.txt"; then exit 1; fi

# A changed profile must reach the script without expanding U-Boot variables.
initfs_cmdline='modules=probe'
kernel_cmdline='console=probe'
rockpi_dtb=boot/probe.dtb
render_rockpi_boot boot.cmd > "$tmp/probe.cmd"
grep -Fq 'setenv bootargs modules=probe console=probe alpine_repo=/media/mmcblk${devnum}p1/apks' "$tmp/probe.cmd"
grep -Fq 'load mmc ${devnum}:1 ${fdt_addr_r} /boot/probe.dtb &&' "$tmp/probe.cmd"
