# U-Boot bootmeth_script sets devtype, devnum and distro_bootpart.
# The upstream 4B+ DT fixes mmc0=eMMC and mmc1=microSD.
if test "${devtype}" = mmc && test "${distro_bootpart}" = 1 && test "${devnum}" = 0 -o "${devnum}" = 1; then
    if load mmc ${devnum}:1 ${fdt_addr_r} /@DTB@ && load mmc ${devnum}:1 ${ramdisk_addr_r} /boot/initramfs-rockpi4; then
        setenv rdsize ${filesize} || exit 1
        if test -e mmc ${devnum}:1 /boot/rockpi4.txt; then
            # Read one byte past each limit so load cannot silently truncate.
            load mmc ${devnum}:1 ${fdtoverlay_addr_r} /boot/rockpi4.txt 1001 || exit 1
            itest ${filesize} -le 1000 || exit 1
            setenv overlays || exit 1
            if itest ${filesize} -gt 0; then
                env import -t -r ${fdtoverlay_addr_r} ${filesize} overlays || exit 1
            fi
            if env exists overlays; then
                # Unlike resize, move propagates fdt_open_into errors.
                fdt move ${fdt_addr_r} ${fdt_addr_r} 80000 || exit 1
                for rockpi_name in ${overlays}; do
                    # Old hush reparses substitutions. Validate the literal stem.
                    HUSH_NO_EVAL=1
                    if test x${rockpi_name} =~ '^x[a-zA-Z0-9_-]+$'; then
                        HUSH_NO_EVAL=0
                    else
                        HUSH_NO_EVAL=0
                        echo Invalid overlay name in /boot/rockpi4.txt
                        exit 1
                    fi
                    echo Applying ${rockpi_name}.dtbo
                    load mmc ${devnum}:1 ${fdtoverlay_addr_r} /boot/overlays/${rockpi_name}.dtbo 40001 || exit 1
                    itest ${filesize} -ge 28 || exit 1
                    itest ${filesize} -le 40000 || exit 1
                    fdt addr ${fdtoverlay_addr_r} || exit 1
                    fdt header get rockpi_size totalsize || exit 1
                    itest ${rockpi_size} -eq ${filesize} || exit 1
                    fdt addr ${fdt_addr_r} || exit 1
                    fdt apply ${fdtoverlay_addr_r} || exit 1
                done || exit 1
            fi
        fi
        if load mmc ${devnum}:1 ${kernel_addr_r} /boot/vmlinuz-rockpi4; then
            setenv bootargs @BOOTARGS@ alpine_repo=/media/mmcblk${devnum}p1/apks || exit 1
            bootefi ${kernel_addr_r} ${ramdisk_addr_r}:${rdsize} ${fdt_addr_r}
        fi
    fi
fi
false
