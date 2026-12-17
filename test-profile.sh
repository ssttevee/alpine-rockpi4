#!/bin/sh
set -e
. "${1:?aports scripts directory}/mkimg.base.sh"
. ./mkimg.rockpi4bplus.sh
ARCH=aarch64
profile_rockpi4bplus
[ "$kernel_flavors" = rockpi4 ]
[ "$modloop_sign" = yes ]
case " $grub_mod " in *' fdt '*) ;; *) exit 1 ;; esac
syslinux_gen_config | grep -F 'KERNEL /boot/vmlinuz-rockpi4'
syslinux_gen_config | grep -F 'usb-storage,pl330 quiet'
grub_gen_config | grep -F 'devicetree /boot/dtbs-rockpi4/rockchip/rk3399-rock-pi-4b-plus.dtb'
grub_gen_earlyconf | grep -F 'search --no-floppy --set=root --file /boot/grub/grub.cfg'
