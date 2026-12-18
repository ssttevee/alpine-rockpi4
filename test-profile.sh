#!/bin/sh
set -e
. "${1:?aports scripts directory}/mkimg.base.sh"
. ./mkimg.rockpi4bplus.sh
ARCH=aarch64
profile_rockpi4bplus
[ "$kernel_flavors" = rockpi4 ]
[ "$kernel_cmdline" = 'console=tty1 console=ttyS2,1500000n8' ] || { echo 'Serial settings differ from RK3399 U-Boot' >&2; exit 1; }
[ "$modloop_sign" = yes ]
[ -z "$grub_mod" ] && [ -z "$uboot_install" ] || exit 1
grep -Fq "setenv bootargs $initfs_cmdline $kernel_cmdline alpine_repo=" boot.cmd
sh test-media.sh
