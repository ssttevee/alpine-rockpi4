# Loaded by mkimage via $HOME/.mkimage after the stock profiles.
profile_rockpi4bplus() {
    profile_base
    title="Radxa ROCK Pi 4B Plus"
    desc="Diskless Alpine for the RK3399 ROCK Pi 4B+"
    image_name=alpine-rock-pi-4b-plus
    image_ext=tar.gz
    arch=aarch64
    kernel_flavors=rockpi4
    initfs_features="base mmc phy scsi squashfs usb rockpi4"
    initfs_cmdline="modules=loop,squashfs,sd-mod,usb-storage,pl330 quiet"
    kernel_cmdline="console=tty1 console=ttyS2,115200n8"
    modloop_addons=rockpi4b-plus-firmware
    modloopfw="brcm/brcmfmac43430-sdio.radxa,rockpi4b-plus.bin.zst
        brcm/brcmfmac43430-sdio.radxa,rockpi4b-plus.txt.zst
        brcm/brcmfmac43430-sdio.clm_blob.zst
        brcm/BCM43430A1.radxa,rockpi4b-plus.hcd"
    uboot_install=yes
    grub_mod="$grub_mod search_fs_file fdt"
    apks="$apks iw wpa_supplicant"
}

# Keep Alpine's extlinux section, but don't ship bootloaders for unrelated SBCs.
build_uboot() {
    apk fetch --root "$APKROOT" --stdout u-boot-rockpi4 | tar -C "$DESTDIR" -xz usr/share/u-boot
    mv "$DESTDIR/usr/share/u-boot" "$DESTDIR/u-boot"
    rmdir "$DESTDIR/usr/share" "$DESTDIR/usr"
}

# FAT media do not have Alpine's ISO volume label. Prefer the EFI boot device.
grub_gen_earlyconf() {
    echo 'if [ ! -f /boot/grub/grub.cfg ]; then search --no-floppy --set=root --file /boot/grub/grub.cfg; fi'
    echo 'set prefix=($root)/boot/grub'
}

grub_gen_config() {
    cat <<EOF
set timeout=1
menuentry "Alpine Linux $kernel_flavors" {
    linux /boot/vmlinuz-$kernel_flavors $initfs_cmdline $kernel_cmdline
    initrd /boot/initramfs-$kernel_flavors
    devicetree /boot/dtbs-$kernel_flavors/rockchip/rk3399-rock-pi-4b-plus.dtb
}
EOF
}
