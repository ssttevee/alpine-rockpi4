# Loaded by mkimage via $HOME/.mkimage after the stock profiles.
rockpi_boot_config() {
    initfs_cmdline="modules=loop,squashfs,sd-mod,usb-storage,pl330,rtc-rk808 quiet"
    kernel_cmdline="console=tty1 console=ttyS2,1500000n8"
    rockpi_dtb=boot/dtbs-rockpi4/rockchip/rk3399-rock-pi-4b-plus.dtb
}

render_rockpi_boot() {
    # Substitute only build-time tokens; U-Boot expands ${devnum} etc. at boot.
    sed -e "s|@DTB@|${rockpi_dtb:?}|" \
        -e "s|@BOOTARGS@|${initfs_cmdline:?} ${kernel_cmdline:?}|" "$1"
}

# Alpine Standard aarch64 extras lost when Bluetooth and display drivers
# are built in: update-kernel scans modules and looks for btbcm.ko.
rockpi_standard_firmware() {
    printf '%s\n' brcm/BCM-0a5c-6410.hcd.zst brcm/BCM-0bb4-0306.hcd.zst \
        brcm/BCM43430A1.hcd.zst \
        brcm/BCM43430A1.raspberrypi,3-model-b.hcd.zst \
        brcm/BCM43430A1.raspberrypi,model-zero-2-w.hcd.zst \
        brcm/BCM43430A1.raspberrypi,model-zero-w.hcd.zst \
        brcm/BCM43430B0.hcd.zst \
        brcm/BCM43430B0.raspberrypi,model-zero-2-w.hcd.zst \
        brcm/BCM4343A2.hcd.zst \
        brcm/BCM4343A2.raspberrypi,0-compute-module.hcd.zst \
        brcm/BCM4345C0.hcd.zst \
        brcm/BCM4345C0.raspberrypi,3-model-a-plus.hcd.zst \
        brcm/BCM4345C0.raspberrypi,3-model-b-plus.hcd.zst \
        brcm/BCM4345C0.raspberrypi,4-compute-module.hcd.zst \
        brcm/BCM4345C0.raspberrypi,4-model-b.hcd.zst \
        brcm/BCM4345C0.raspberrypi,5-compute-module.hcd.zst \
        brcm/BCM4345C0.raspberrypi,5-model-b.hcd.zst \
        brcm/BCM4345C0.raspberrypi,500.hcd.zst \
        brcm/BCM4345C5.hcd.zst \
        brcm/BCM4345C5.raspberrypi,4-compute-module.hcd.zst \
        brcm/BCM4345C5.raspberrypi,400.hcd.zst \
        intel/ibt-11-5.ddc.zst intel/ibt-11-5.sfi.zst \
        intel/ibt-12-16.ddc.zst intel/ibt-12-16.sfi.zst rockchip/dptx.bin.zst
    # These aliases are absent from v3.24 linux-firmware-brcm.
    case ${ALPINE_VERSION:-} in
        3.24.*) ;;
        *) printf '%s\n' brcm/BCM43430B0.raspberrypi,model-zero-3-w.hcd.zst \
            brcm/BCM4345C0.raspberrypi,4-model-a.hcd.zst;;
    esac
}

profile_rockpi4bplus() {
    profile_base
    title="Radxa ROCK Pi 4B Plus"
    desc="Diskless Alpine for the RK3399 ROCK Pi 4B+"
    image_name=alpine-rock-pi-4b-plus
    image_ext=tar.gz
    arch=aarch64
    kernel_flavors=rockpi4
    initfs_features="base mmc phy scsi squashfs usb rockpi4"
    rockpi_boot_config
    modloop_addons=rockpi4b-plus-firmware
    # WCN6855/nfa765 and WCN7850/ncm865 symlinks cross device directories.
    # Request their real targets before update-kernel packs and signs modloop.
    modloopfw="ath11k/QCA2066/hw2.1/Notice.txt.zst
        ath11k/QCA6698AQ/hw2.1/amss.bin.zst
        ath11k/QCA6698AQ/hw2.1/m3.bin.zst
        ath12k/QCC2072/hw1.0/Notice.txt.zst
        brcm/brcmfmac43430-sdio.radxa,rockpi4b-plus.bin.zst
        brcm/brcmfmac43430-sdio.radxa,rockpi4b-plus.txt.zst
        brcm/brcmfmac43430-sdio.clm_blob.zst
        brcm/BCM43430A1.radxa,rockpi4b-plus.hcd
        $(rockpi_standard_firmware)"
    # Use a U-Boot script and the kernel's own EFI stub instead of GRUB.
    uboot_install=
    grub_mod=
    apks="$apks iw wpa_supplicant"
    # Populate the offline repository only; leave the boot package list alone.
    if [ "${ROCKPI_OFFLINE:-no}" = yes ]; then
        apks="$apks rockpi4-tools rockpi4b-plus-ucm alsa-utils"
    fi
}

# update-kernel only warns on a missing extra. Check the signed result read-only.
verify_rockpi_firmware() (
    unsquashfs -no-progress -d firmware-check "$1" modules/firmware/ath11k modules/firmware/ath12k \
        'modules/firmware/brcm/BCM*.hcd.zst' 'modules/firmware/intel/ibt-*' modules/firmware/rockchip/dptx.bin.zst || exit 1
    cd firmware-check/modules/firmware || exit 1
    for fw in $(rockpi_standard_firmware); do
        [ -f "$fw" ] && [ ! -L "$fw" ] && [ -s "$fw" ] || { echo "Missing or invalid $fw" >&2; exit 1; }
    done
    # Linux 6.18 lacks ath12k MODULE_FIRMWARE declarations. Alpine may
    # omit WCN7850 entirely. Never excuse a partial tree or dangling link.
    [ -s ath12k/QCC2072/hw1.0/Notice.txt.zst ] || exit 1
    for alias in ath11k/WCN6855/hw2.0/nfa765/Notice.txt.zst \
        ath11k/WCN6855/hw2.0/nfa765/amss.bin.zst ath11k/WCN6855/hw2.0/nfa765/m3.bin.zst \
        ath11k/WCN6855/hw2.1/nfa765/amss.bin.zst ath11k/WCN6855/hw2.1/nfa765/m3.bin.zst \
        ath12k/WCN7850/hw2.0/ncm865/Notice.txt.zst; do
        case ${2:?kernel release required}:$alias in
            6.18.*:ath12k/*)
                if [ ! -e ath12k/WCN7850 ] && [ ! -L ath12k/WCN7850 ]; then continue; fi;;
        esac
        [ -L "$alias" ] && [ -s "$alias" ] || { echo "Missing or broken $alias" >&2; exit 1; }
    done
)

section_rockpi_loader() {
    [ "$PROFILE" = rockpi4bplus ] || return 0
    build_section rockpi_loader "$ARCH"
}

install_rockpi_config() {
    mkdir -p "${DESTDIR:?}/boot/overlays"
    cat > "$DESTDIR/boot/rockpi4.txt" <<'EOF'
# Optional: put trusted .dtbo files in /boot/overlays/ on this partition.
# List stems only, in application order. Leave commented to disable.
# overlays=first second
# Missing or invalid requested overlays stop boot. No overlays are supplied.
EOF
}

build_rockpi_loader() {
    apk fetch --root "$APKROOT" --stdout u-boot-rockpi4 | tar -C "$DESTDIR" -xz usr/share/u-boot
    mv "$DESTDIR/usr/share/u-boot" "$DESTDIR/u-boot"
    rmdir "$DESTDIR/usr/share" "$DESTDIR/usr"
    install_rockpi_config
    render_rockpi_boot /project/boot.cmd > "$WORKDIR/boot.cmd"
    mkimage -A arm64 -O linux -T script -C none -n rockpi4 -d "$WORKDIR/boot.cmd" "$DESTDIR/boot/rockpi4.scr"
    cp "$DESTDIR/boot/rockpi4.scr" "$DESTDIR/boot.scr"
}
