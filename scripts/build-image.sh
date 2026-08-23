#!/bin/sh
set -eu

die() {
    printf '%s\n' "error: $*" >&2
    exit 1
}

# Version overrides. Everything else about the image is fixed.
ALPINE_ARCHIVE=${ALPINE_ARCHIVE:-}
UBOOT_VERSION=${UBOOT_VERSION:-v2026.07}
TFA_VERSION=${TFA_VERSION:-v2.13.0}
PARTITION_START=32768

archive=
if [ -n "$ALPINE_ARCHIVE" ]; then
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
name=alpine-rock-pi-4b-plus-${release}-aarch64

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT INT TERM

# Firmware for the Wi-Fi/Bluetooth module (Broadcom BCM43430 on an Ampak
# AP6212) plus the wireless regulatory database. HCD patchram files live
# outside linux-firmware; the Ampak-authored one is installed under the
# board-specific name hci_bcm tries first because the Raspberry Pi variant
# hangs this silicon after download (see DEBUGGING.md).
fetch_wifi_firmware() {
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
brcm/BCM4343A1.hcd https://raw.githubusercontent.com/radxa/rkwifibt/develop/firmware/broadcom/AP6212A1/bt/BCM4343A1.hcd
brcm/BCM43430A1.hcd https://raw.githubusercontent.com/RPi-Distro/bluez-firmware/master/broadcom/BCM43430A1.hcd
regulatory.db https://git.kernel.org/pub/scm/linux/kernel/git/sforshee/wireless-regdb.git/plain/regulatory.db
regulatory.db.p7s https://git.kernel.org/pub/scm/linux/kernel/git/sforshee/wireless-regdb.git/plain/regulatory.db.p7s
EOF2
}

install_wifi_firmware() {
    # Names follow what the drivers request: brcmfmac derives a
    # board-specific prefix from the machine compatible, hci_bcm from the
    # version the controller reports at init.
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
    cp "$fwcache/brcm/BCM4343A1.hcd" \
        "$1/brcm/BCM43430A1.radxa,rockpi4b-plus.hcd"
    cp "$fwcache/brcm/BCM43430A1.hcd" "$1/brcm/BCM43430A1.hcd"
    cp "$fwcache/regulatory.db" "$1/regulatory.db"
    cp "$fwcache/regulatory.db.p7s" "$1/regulatory.db.p7s"
}

media=$work/media
mkdir -p "$media"
tar -xzf "$archive" -C "$media"
dtb=/boot/dtbs-lts/rockchip/rk3399-rock-pi-4b-plus.dtb
[ -f "$media$dtb" ] || die "archive does not contain $dtb"

# TF-A and U-Boot for the BootROM stage written at sector 64.
tfa=/cache/trusted-firmware-a-$TFA_VERSION
uboot=/cache/u-boot-$UBOOT_VERSION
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
    make -C "$uboot" CROSS_COMPILE=aarch64-linux-gnu- \
        BL31="$tfa/build/rk3399/release/bl31/bl31.elf" -j"$(nproc)"
fi

# Rebuild Alpine's own kernel with the drivers this board needs during
# the initramfs window built in: the RK3399 display/HDMI chain, the RK808
# PMIC chain, the GPU devfreq governor and the serial Bluetooth stack
# including its Kconfig dependencies. Module signing and compression are
# disabled because the rebuilt modloop carries no Alpine signature and
# compressed modules once broke the container's depmod indexes.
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
    git clone --filter=blob:none --no-checkout \
        https://github.com/alpinelinux/aports.git "$aports"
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

# Rebuild the initramfs against the new modules and bake firmware into
# it: built-in brcmfmac and hci_bcm probe before any modloop exists.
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
fetch_wifi_firmware
install_wifi_firmware "$old_initramfs/usr/lib/firmware"
(cd "$old_initramfs" && find . -print0 | cpio --null -o -H newc --quiet | gzip -9n) \
    > "$media/boot/initramfs-lts"

# The same firmware set goes into the modloop, which OpenRC symlinks to
# /lib/firmware once the system is up.
modloop_root=$work/custom-modloop
mkdir -p "$modloop_root/modules"
cp -a "$kernel_install/lib/modules/$kernel_release" "$modloop_root/modules/"
install_wifi_firmware "$modloop_root/modules/firmware"
mksquashfs "$modloop_root" "$media/boot/modloop-lts" -comp xz -noappend -quiet

# Boot configuration: the archive default shape plus what this board
# needs - the board DTB, a serial console, and modloop_verify=no because
# the rebuilt modloop carries no Alpine release signature.
kernel_args="modules=loop,squashfs,sd-mod,usb-storage quiet console=tty1 console=ttyS2,115200n8 modloop_verify=no"

mkdir -p "$media/extlinux"
cat > "$media/extlinux/extlinux.conf" <<EOF
TIMEOUT 30
PROMPT 1
DEFAULT lts

LABEL lts
MENU LABEL Linux lts
KERNEL /boot/vmlinuz-lts
INITRD /boot/initramfs-lts
FDT $dtb
APPEND $kernel_args
EOF
cat > "$media/boot/grub/grub.cfg" <<EOF
set timeout=1

menuentry "Linux lts" {
    devicetree $dtb
    linux /boot/vmlinuz-lts $kernel_args
    initrd /boot/initramfs-lts
}
EOF

image=$work/$name.img
truncate -s 1024M "$image"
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
