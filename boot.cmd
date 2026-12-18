# U-Boot bootmeth_script sets devtype, devnum and distro_bootpart.
# The upstream 4B+ DT fixes mmc0=eMMC and mmc1=microSD.
if test "${devtype}" = mmc && test "${distro_bootpart}" = 1 && test "${devnum}" = 0 -o "${devnum}" = 1; then
    if load mmc ${devnum}:1 ${fdt_addr_r} /boot/dtbs-rockpi4/rockchip/rk3399-rock-pi-4b-plus.dtb && load mmc ${devnum}:1 ${ramdisk_addr_r} /boot/initramfs-rockpi4; then
        setenv rdsize ${filesize}
        if load mmc ${devnum}:1 ${kernel_addr_r} /boot/vmlinuz-rockpi4; then
            setenv bootargs modules=loop,squashfs,sd-mod,usb-storage,pl330 quiet console=tty1 console=ttyS2,1500000n8 alpine_repo=/media/mmcblk${devnum}p1/apks
            bootefi ${kernel_addr_r} ${ramdisk_addr_r}:${rdsize} ${fdt_addr_r}
        fi
    fi
fi
false
