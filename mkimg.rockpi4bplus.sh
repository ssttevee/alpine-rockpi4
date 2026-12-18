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
    kernel_cmdline="console=tty1 console=ttyS2,1500000n8"
    modloop_addons=rockpi4b-plus-firmware
    modloopfw="brcm/brcmfmac43430-sdio.radxa,rockpi4b-plus.bin.zst
        brcm/brcmfmac43430-sdio.radxa,rockpi4b-plus.txt.zst
        brcm/brcmfmac43430-sdio.clm_blob.zst
        brcm/BCM43430A1.radxa,rockpi4b-plus.hcd"
    # Use a U-Boot script and the kernel's own EFI stub instead of GRUB.
    uboot_install=
    grub_mod=
    apks="$apks iw wpa_supplicant"
}

section_rockpi_loader() {
    [ "$PROFILE" = rockpi4bplus ] || return 0
    build_section rockpi_loader "$ARCH"
}

build_rockpi_loader() {
    apk fetch --root "$APKROOT" --stdout u-boot-rockpi4 | tar -C "$DESTDIR" -xz usr/share/u-boot
    mv "$DESTDIR/usr/share/u-boot" "$DESTDIR/u-boot"
    rmdir "$DESTDIR/usr/share" "$DESTDIR/usr"
    mkdir -p "$DESTDIR/boot"
    mkimage -A arm64 -O linux -T script -C none -n rockpi4 -d /project/boot.cmd "$DESTDIR/boot/rockpi4.scr"
    cp "$DESTDIR/boot/rockpi4.scr" "$DESTDIR/boot.scr"
}
