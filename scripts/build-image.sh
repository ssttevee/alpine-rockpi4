#!/bin/sh
set -eu

die() {
    printf '%s\n' "error: $*" >&2
    exit 1
}

IMAGE_SIZE_MB=${IMAGE_SIZE_MB:-1024}
CUSTOM_KERNEL=${CUSTOM_KERNEL:-0}
KERNEL_DEBUG=${KERNEL_DEBUG:-0}
WIFI_FIRMWARE=${WIFI_FIRMWARE:-1}
VERBOSE_LOGLEVEL=${VERBOSE_LOGLEVEL:-1}
INITCALL_DEBUG=${INITCALL_DEBUG:-1}
DRM_DEBUG_MASK=${DRM_DEBUG_MASK:-0x1ff}
DISABLE_DRM=${DISABLE_DRM:-0}
DISABLE_SIMPLEDRM=${DISABLE_SIMPLEDRM:-0}
SERIAL_BAUD=${SERIAL_BAUD:-1500000}
UBOOT_VERSION=${UBOOT_VERSION:-v2026.07}
TFA_VERSION=${TFA_VERSION:-v2.13.0}
PARTITION_START=32768

case "$IMAGE_SIZE_MB" in *[!0-9]*|'') die "IMAGE_SIZE_MB must be an integer" ;; esac
[ "$IMAGE_SIZE_MB" -ge 768 ] || die "IMAGE_SIZE_MB must be at least 768"
case "$CUSTOM_KERNEL" in 0|1) ;; *) die "CUSTOM_KERNEL must be 0 or 1" ;; esac
case "$WIFI_FIRMWARE" in 0|1) ;; *) die "WIFI_FIRMWARE must be 0 or 1" ;; esac
case "$SERIAL_BAUD" in *[!0-9]*|'') die "SERIAL_BAUD must be an integer" ;; esac
case "$KERNEL_DEBUG" in 0|1) ;; *) die "KERNEL_DEBUG must be 0 or 1" ;; esac
case "$VERBOSE_LOGLEVEL" in 0|1) ;; *) die "VERBOSE_LOGLEVEL must be 0 or 1" ;; esac
case "$INITCALL_DEBUG" in 0|1) ;; *) die "INITCALL_DEBUG must be 0 or 1" ;; esac
case "$DRM_DEBUG_MASK" in \
    0|0x[0-9a-fA-F]|0x[0-9a-fA-F][0-9a-fA-F]*) ;; \
    *) die "DRM_DEBUG_MASK must be 0 or a 0x-prefixed hex mask" ;; \
esac
case "$DISABLE_DRM" in 0|1) ;; *) die "DISABLE_DRM must be 0 or 1" ;; esac
case "$DISABLE_SIMPLEDRM" in 0|1) ;; *) die "DISABLE_SIMPLEDRM must be 0 or 1" ;; esac

output_suffix=
if [ "$KERNEL_DEBUG" -eq 1 ]; then
    SERIAL_BAUD=115200
    name_suffix=-debug
    kernel_args="console=tty1 console=ttyS2,115200n8 earlycon=uart8250,mmio32,0xff1a0000,115200"
    if [ "$VERBOSE_LOGLEVEL" -eq 1 ]; then
        kernel_args="$kernel_args ignore_loglevel log_buf_len=4M"
    fi
    if [ "$INITCALL_DEBUG" -eq 1 ]; then
        kernel_args="$kernel_args debug_init initcall_debug"
    fi
    if [ "$DRM_DEBUG_MASK" != 0 ]; then
        kernel_args="$kernel_args drm.debug=$DRM_DEBUG_MASK"
    fi
    if [ "$VERBOSE_LOGLEVEL" -eq 0 ] && [ "$INITCALL_DEBUG" -eq 0 ] &&
            [ "$DRM_DEBUG_MASK" = 0 ]; then
        output_suffix=-quiet
    fi
else
    name_suffix=
    kernel_args="console=tty1 console=ttyS2,${SERIAL_BAUD}n8"
fi
if [ "$DISABLE_DRM" -eq 1 ]; then
    name_suffix=${name_suffix}-nodrm
    kernel_args="$kernel_args module_blacklist=rockchipdrm"
fi
if [ "$DISABLE_SIMPLEDRM" -eq 1 ]; then
    name_suffix=${name_suffix}-nosimpledrm
    kernel_args="$kernel_args module_blacklist=simpledrm"
fi
if [ "$CUSTOM_KERNEL" -eq 1 ]; then
    name_suffix=${name_suffix}-builtin-drm
    # The builder replaces Alpine's signed modloop with its own unsigned one,
    # which OpenRC's modloop service refuses by default, leaving the running
    # system without /lib/modules entirely.
    kernel_args="$kernel_args modloop_verify=no"
fi

if [ -n "${ALPINE_ARCHIVE:-}" ]; then
    archive=/workspace/$ALPINE_ARCHIVE
else
    set -- /workspace/alpine-uboot-*-aarch64.tar.gz
    [ "$#" -eq 1 ] || die "set ALPINE_ARCHIVE when more than one archive is present"
    archive=$1
fi
[ -f "$archive" ] || die "Alpine archive not found: $archive"
gzip -t "$archive"

release_record=$(tar -xOzf "$archive" ./.alpine-release 2>/dev/null | tr -d '\r')
set -- $release_record
release=${1#alpine-uboot-}
[ -n "$release" ] || die "archive has no usable .alpine-release"
name=alpine-rock-pi-4b-plus-${release}-aarch64${name_suffix}${output_suffix}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT INT TERM

build_firmware() {
    tfa=/cache/trusted-firmware-a-$TFA_VERSION
    uboot=/cache/u-boot-$UBOOT_VERSION$name_suffix
    if [ ! -f "$tfa/build/rk3399/release/bl31/bl31.elf" ]; then
        rm -rf "$tfa"
        git clone --depth 1 --branch "$TFA_VERSION" \
            https://github.com/TrustedFirmware-A/trusted-firmware-a.git "$tfa"
        make -C "$tfa" CROSS_COMPILE=aarch64-linux-gnu- PLAT=rk3399 -j"$(nproc)"
    fi
    firmware=$uboot/u-boot-rockchip.bin
    if [ ! -f "$firmware" ]; then
        rm -rf "$uboot"
        git clone --depth 1 --branch "$UBOOT_VERSION" \
            https://github.com/u-boot/u-boot.git "$uboot"
        make -C "$uboot" rock-pi-4-rk3399_defconfig
        if [ "$KERNEL_DEBUG" -eq 1 ]; then
            "$uboot/scripts/config" --file "$uboot/.config" --set-val CONFIG_BAUDRATE 115200
            make -C "$uboot" olddefconfig
        fi
        make -C "$uboot" CROSS_COMPILE=aarch64-linux-gnu- \
            BL31="$tfa/build/rk3399/release/bl31/bl31.elf" -j"$(nproc)"
    fi
}

build_firmware
media=$work/media
mkdir -p "$media"
tar -xzf "$archive" -C "$media"
dtb=/boot/dtbs-lts/rockchip/rk3399-rock-pi-4b-plus.dtb
[ -f "$media$dtb" ] || die "archive does not contain $dtb"

build_custom_kernel() {
    kernel_version=$(sed -n 's/^# Linux\/arm64 \([0-9.]*\) Kernel Configuration$/\1/p' \
        "$media/boot/config-"*-lts)
    [ -n "$kernel_version" ] || die "could not determine Alpine kernel version"
    kernel_base=${kernel_version%.*}
    kernel_src=$work/linux-$kernel_version
    kernel_build=$work/linux-build
    kernel_install=$work/kernel-install
    aports_commit=954487c7d11ef901fdf7350f9fa8638e7a45df4e
    aports=/cache/aports-$aports_commit

    if [ ! -d "$aports/.git" ]; then
        git clone --filter=blob:none --no-checkout https://github.com/alpinelinux/aports.git "$aports"
        git -C "$aports" checkout "$aports_commit" -- main/linux-lts
    fi
    tarball=/cache/linux-$kernel_base.tar.xz
    stable_patch=/cache/patch-$kernel_version.xz
    [ -f "$tarball" ] || wget -O "$tarball" \
        "https://cdn.kernel.org/pub/linux/kernel/v${kernel_version%%.*}.x/linux-$kernel_base.tar.xz"
    [ -f "$stable_patch" ] || wget -O "$stable_patch" \
        "https://cdn.kernel.org/pub/linux/kernel/v${kernel_version%%.*}.x/patch-$kernel_version.xz"
    tar -xJf "$tarball" -C "$work"
    xz -dc "$stable_patch" | patch -d "$work/linux-$kernel_base" -p1
    mv "$work/linux-$kernel_base" "$kernel_src"
    for alpine_patch in \
            0001-powerpc-boot-wrapper-Add-z-notext-flag-for-ppc64le.patch \
            0002-x86-Compress-vmlinux-with-zstd-19-instead-of-22.patch \
            0003-kexec-add-kexec_load_disabled-boot-option.patch \
            0004-objtool-respect-AWK-setting.patch \
            0005-powerpc-config-defang-gcc-check-for-stack-protector-.patch \
            0001-x86-CPU-AMD-avoid-printing-reset-reasons-on-Xen-domU.patch \
            sophgo-fixes.patch
        do
        patch -d "$kernel_src" -p1 < "$aports/main/linux-lts/$alpine_patch"
    done

    mkdir -p "$kernel_build" "$kernel_install"
    cp "$media/boot/config-"*-lts "$kernel_build/.config"
    printf '%s\n' '-0-lts' > "$kernel_build/localversion-alpine"
    config="$kernel_src/scripts/config --file $kernel_build/.config"
    for option in \
        DRM DRM_KMS_HELPER DRM_CLIENT_LIB DRM_CLIENT_SELECTION \
        DRM_DISPLAY_DP_AUX_BUS DRM_DISPLAY_HELPER DRM_GEM_DMA_HELPER \
        DRM_SYSFB_HELPER DRM_SIMPLEDRM DRM_ROCKCHIP DRM_DW_HDMI \
        CEC_CORE MFD_RK8XX MFD_RK8XX_I2C REGULATOR_RK808 COMMON_CLK_RK808 \
        I2C I2C_RK3X REGMAP_I2C ROCKCHIP_IODOMAIN PHY_ROCKCHIP_INNO_HDMI \
        DEVFREQ_GOV_SIMPLE_ONDEMAND \
        RFKILL SERIAL_DEV_BUS SERIAL_DEV_CTRL_TTYPORT POWER_SEQUENCING \
        PL330_DMA \
        BT BT_HCIUART BT_HCIUART_BCM
    do
        $config --enable "$option"
    done
    $config --disable MODULE_SIG
    $config --disable MODULE_SIG_ALL
    $config --set-str MODULE_SIG_KEY certs/signing_key.pem
    $config --disable MODULE_COMPRESS
    $config --disable MODULE_COMPRESS_ALL
    make -C "$kernel_src" O="$kernel_build" ARCH=arm64 \
        CROSS_COMPILE=aarch64-linux-gnu- olddefconfig
    make -C "$kernel_src" O="$kernel_build" ARCH=arm64 \
        CROSS_COMPILE=aarch64-linux-gnu- -j"$(nproc)" Image modules dtbs
    make -C "$kernel_src" O="$kernel_build" ARCH=arm64 \
        CROSS_COMPILE=aarch64-linux-gnu- INSTALL_MOD_PATH="$kernel_install" \
        INSTALL_MOD_STRIP=1 modules_install

    kernel_release=$(make -s -C "$kernel_src" O="$kernel_build" ARCH=arm64 kernelrelease)
    [ "$kernel_release" = "$kernel_version-0-lts" ] || \
        die "unexpected custom kernel release: $kernel_release"
    cp "$kernel_build/arch/arm64/boot/Image" "$media/boot/vmlinuz-lts"
    cp "$kernel_build/arch/arm64/boot/dts/rockchip/rk3399-rock-pi-4b-plus.dtb" \
        "$media$dtb"
    cp "$kernel_build/.config" "$media/boot/config-$kernel_release"

    old_initramfs=$work/original-initramfs
    mkdir -p "$old_initramfs"
    (cd "$old_initramfs" && gzip -dc "$media/boot/initramfs-lts" | cpio -id --quiet)
    old_modules=$(find "$old_initramfs/usr/lib/modules/$kernel_release/kernel" -type f -name '*.ko*' \
        | sed "s|$old_initramfs/usr/lib/modules/$kernel_release/||")
    rm -rf "$old_initramfs/usr/lib/modules/$kernel_release"
    mkdir -p "$old_initramfs/usr/lib/modules/$kernel_release"
    for module in $old_modules; do
        source_module="$kernel_install/lib/modules/$kernel_release/$module"
        [ -f "$source_module" ] || continue
        mkdir -p "$old_initramfs/usr/lib/modules/$kernel_release/$(dirname "$module")"
        cp "$source_module" "$old_initramfs/usr/lib/modules/$kernel_release/$module"
    done
    cp "$kernel_install/lib/modules/$kernel_release"/modules.* \
        "$old_initramfs/usr/lib/modules/$kernel_release/"
    depmod -b "$old_initramfs" "$kernel_release"
    if [ "$WIFI_FIRMWARE" -eq 1 ]; then
        # Built-in brcmfmac/hci_bcm probe during the initramfs window,
        # before modloop exists: hci0 setup at ~4s needs the HCD there.
        fetch_wifi_firmware
        install_wifi_firmware "$old_initramfs/usr/lib/firmware"
    fi
    (cd "$old_initramfs" && find . -print0 | cpio --null -o -H newc --quiet | gzip -9n) \
        > "$media/boot/initramfs-lts"

    modloop_root=$work/custom-modloop
    mkdir -p "$modloop_root/modules"
    cp -a "$kernel_install/lib/modules/$kernel_release" "$modloop_root/modules/"
    if [ "$WIFI_FIRMWARE" -eq 1 ]; then
        # OpenRC's modloop service symlinks /lib/firmware to
        # /lib/modules/firmware when that directory exists in the image.
        fetch_wifi_firmware
        install_wifi_firmware "$modloop_root/modules/firmware"
    fi
    mksquashfs "$modloop_root" "$media/boot/modloop-lts" -comp xz -noappend -quiet
}

fetch_wifi_firmware() {
    # The ROCK Pi 4B Plus module enumerates as Broadcom BCM43430 (Ampak
    # AP6212). Upstream linux-firmware keeps its binary and CLM blob under
    # cypress/ and the NVRAM under the generic AP6212 name. Bluetooth HCD
    # patchram files live outside linux-firmware entirely; ship both
    # candidates because hci_bcm requests the name the controller reports
    # at init (BCM43430A1 for AP6212-class, BCM4345C5 per the DT
    # compatible for AP6256-class).
    fwcache=/cache/linux-firmware-brcm
    mkdir -p "$fwcache/cypress" "$fwcache/brcm"
    while read -r dest url; do
        [ -f "$fwcache/$dest" ] && continue
        wget -q -O "$fwcache/$dest.tmp" "$url"
        mv "$fwcache/$dest.tmp" "$fwcache/$dest"
    done <<EOF2
cypress/cyfmac43430-sdio.bin https://git.kernel.org/pub/scm/linux/kernel/git/firmware/linux-firmware.git/plain/cypress/cyfmac43430-sdio.bin
cypress/cyfmac43430-sdio.clm_blob https://git.kernel.org/pub/scm/linux/kernel/git/firmware/linux-firmware.git/plain/cypress/cyfmac43430-sdio.clm_blob
brcm/brcmfmac43430-sdio.AP6212.txt https://git.kernel.org/pub/scm/linux/kernel/git/firmware/linux-firmware.git/plain/brcm/brcmfmac43430-sdio.AP6212.txt
brcm/BCM43430A1.hcd https://raw.githubusercontent.com/RPi-Distro/bluez-firmware/master/broadcom/BCM43430A1.hcd
brcm/BCM4343A1.hcd https://raw.githubusercontent.com/radxa/rkwifibt/develop/firmware/broadcom/AP6212A1/bt/BCM4343A1.hcd
brcm/BCM4345C5.hcd https://raw.githubusercontent.com/radxa/rkwifibt/develop/firmware/broadcom/AP6256/bt/BCM4345C5.hcd
regulatory.db https://git.kernel.org/pub/scm/linux/kernel/git/sforshee/wireless-regdb.git/plain/regulatory.db
regulatory.db.p7s https://git.kernel.org/pub/scm/linux/kernel/git/sforshee/wireless-regdb.git/plain/regulatory.db.p7s
EOF2
}

install_wifi_firmware() {
    # dest-dir receives the files under the names brcmfmac requests: the
    # board-specific suffix comes from the machine compatible
    # (radxa,rockpi4b-plus); keep the plain fallback alongside. HCD names
    # follow what hci_bcm requests from the controller-reported version.
    mkdir -p "$1/brcm"
    cp "$fwcache/cypress/cyfmac43430-sdio.bin" "$1/brcm/brcmfmac43430-sdio.bin"
    cp "$fwcache/cypress/cyfmac43430-sdio.bin" \
        "$1/brcm/brcmfmac43430-sdio.radxa,rockpi4b-plus.bin"
    cp "$fwcache/cypress/cyfmac43430-sdio.clm_blob" \
        "$1/brcm/brcmfmac43430-sdio.clm_blob"
    cp "$fwcache/brcm/brcmfmac43430-sdio.AP6212.txt" \
        "$1/brcm/brcmfmac43430-sdio.radxa,rockpi4b-plus.txt"
    cp "$fwcache/brcm/brcmfmac43430-sdio.AP6212.txt" \
        "$1/brcm/brcmfmac43430-sdio.txt"
    cp "$fwcache/brcm/BCM43430A1.hcd" "$1/brcm/BCM43430A1.hcd"
    cp "$fwcache/brcm/BCM4345C5.hcd" "$1/brcm/BCM4345C5.hcd"
    # Ampak-authored patchram for AP6212-class modules; installed under the
    # board-specific name hci_bcm tries before the generic one. Removing
    # this single file at runtime and rebinding serial0-0 falls back to
    # the Raspberry Pi variant above for A/B testing.
    cp "$fwcache/brcm/BCM4343A1.hcd" \
        "$1/brcm/BCM43430A1.radxa,rockpi4b-plus.hcd"
    cp "$fwcache/regulatory.db" "$1/regulatory.db"
    cp "$fwcache/regulatory.db.p7s" "$1/regulatory.db.p7s"
}

# Stock-kernel builds cannot bake firmware into their untouched signed
# modloop, so deliver through an apkovl overlay applied by the initramfs.
build_wifi_apkovl() {
    fetch_wifi_firmware
    ovlroot=$work/apkovl
    rm -rf "$ovlroot"
    install_wifi_firmware "$ovlroot/lib/firmware"
    tar -C "$ovlroot" --owner=0 --group=0 \
        -czf "$work/wifi-firmware.apkovl.tar.gz" .
}

if [ "$WIFI_FIRMWARE" -eq 1 ] && [ "$CUSTOM_KERNEL" -eq 0 ]; then
    build_wifi_apkovl
fi

if [ "$CUSTOM_KERNEL" -eq 1 ]; then
    build_custom_kernel
fi

# The stock Alpine kernel includes DRM and the RK808 regulator in the initramfs but leaves the
# regulator's RK808 MFD providers in modloop. Supply the missing dependencies.
if [ "$CUSTOM_KERNEL" -eq 0 ]; then
  initramfs=$work/initramfs
  modloop=$work/modloop
  mkdir -p "$initramfs"
  (
    cd "$initramfs"
    gzip -dc "$media/boot/initramfs-lts" | cpio -id --quiet
    set -- usr/lib/modules/*
    module_version=$(basename "$1")
    unsquashfs -f -d "$modloop" "$media/boot/modloop-lts" \
        "modules/$module_version/kernel/drivers/mfd/rk8xx-core.ko" \
        "modules/$module_version/kernel/drivers/mfd/rk8xx-i2c.ko" >/dev/null
    mkdir -p "usr/lib/modules/$module_version/kernel/drivers/mfd"
    cp "$modloop/modules/$module_version/kernel/drivers/mfd/rk8xx-core.ko" \
        "$modloop/modules/$module_version/kernel/drivers/mfd/rk8xx-i2c.ko" \
        "usr/lib/modules/$module_version/kernel/drivers/mfd/"
    depmod -b . "$module_version"
    find . -print0 | cpio --null -o -H newc --quiet | gzip -9n > "$media/boot/initramfs-lts.new"
  )
  mv "$media/boot/initramfs-lts.new" "$media/boot/initramfs-lts"
fi

cat > "$media/extlinux/extlinux.conf" <<EOF
TIMEOUT 30
PROMPT 1
DEFAULT alpine

LABEL alpine
MENU LABEL Alpine Linux $release diskless
KERNEL /boot/vmlinuz-lts
INITRD /boot/initramfs-lts
FDT $dtb
APPEND modules=loop,squashfs,sd-mod,usb-storage,rk8xx-i2c $kernel_args
EOF
cat > "$media/boot/grub/grub.cfg" <<EOF
set timeout=3
set default=0

menuentry "Alpine Linux $release diskless" {
    devicetree $dtb
    linux /boot/vmlinuz-lts modules=loop,squashfs,sd-mod,usb-storage,rk8xx-i2c $kernel_args
    initrd /boot/initramfs-lts
}
EOF

image=$work/$name.img
truncate -s "${IMAGE_SIZE_MB}M" "$image"
printf 'label: dos\nunit: sectors\n\nstart=%s, type=c, bootable\n' "$PARTITION_START" | sfdisk "$image"

firmware_size=$(stat -c %s "$firmware")
firmware_limit=$(( (PARTITION_START - 64) * 512 ))
[ "$firmware_size" -le "$firmware_limit" ] || die "U-Boot overlaps the boot partition"
dd if="$firmware" of="$image" bs=512 seek=64 conv=notrunc status=none

offset=$((PARTITION_START * 512))
mformat -i "$image@@$offset" -F -v ALPINE ::
mcopy -i "$image@@$offset" -s "$media"/* ::
mcopy -o -i "$image@@$offset" "$media/.alpine-release" ::
mcopy -o -i "$image@@$offset" "$media/apks/.boot_repository" ::/apks/
if [ "$WIFI_FIRMWARE" -eq 1 ] && [ "$CUSTOM_KERNEL" -eq 0 ]; then
    mcopy -o -i "$image@@$offset" "$work/wifi-firmware.apkovl.tar.gz" \
        ::/wifi-firmware.apkovl.tar.gz
fi

for path in \
    ::/.alpine-release \
    ::/apks/.boot_repository \
    ::/boot/vmlinuz-lts \
    ::/boot/initramfs-lts \
    ::/boot/modloop-lts \
    ::$dtb \
    ::/extlinux/extlinux.conf
do
    mtype -i "$image@@$offset" "$path" >/dev/null || die "missing image path: $path"
done

gzip -n -9 -c "$image" > "/output/$name.img.gz"
cd /output
sha256sum "$name.img.gz" > "$name.img.gz.sha256"
printf '%s\n' "created /output/$name.img.gz"
