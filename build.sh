#!/bin/sh
#
# Build the Alpine diskless image for the Radxa ROCK Pi 4B Plus using
# Alpine's own tooling:
#
#   - official aports clone, patched (kernel config + mkimage profile)
#   - linux-lts and the board firmware package built with abuild
#   - release-style assembly through scripts/mkimage.sh, which drives
#     alpine-conf's update-kernel (initramfs via mkinitfs, modloop via
#     mksquashfs) exactly like the official Generic U-Boot releases
#   - upstream TF-A/U-Boot written at sector 64 of the final image
#
# Runs on an Alpine host, aarch64 native (see run-in-container.sh for a
# container wrapper that provides one). Only patch files are committed to
# this repository; every Alpine/vendored source is fetched at build time.
set -eu

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

# Version overrides. Everything else about the image is fixed.
APORTS_REF=${APORTS_REF:-73d5493e10884b94fa2fe468f33f9b8427193273} # 3.24-stable tip: linux-lts 6.18.44-r0
UBOOT_VERSION=${UBOOT_VERSION:-v2026.07}
TFA_VERSION=${TFA_VERSION:-v2.13.0}

top=$(cd "$(dirname "$0")" && pwd)
cache=$top/.cache
out=$top/output
patches=$top/patches
mkdir -p "$cache" "$out"

# Isolate git from host config and tolerate container uid mapping.
export GIT_CONFIG_GLOBAL="$cache/gitconfig"
[ -f "$GIT_CONFIG_GLOBAL" ] || printf '[safe]\n\tdirectory = *\n' > "$GIT_CONFIG_GLOBAL"

command -v apk >/dev/null 2>&1 \
    || die "apk(8) not found: build.sh must run on an Alpine host (try ./run-in-container.sh)"
[ "$(apk --print-arch)" = aarch64 ] || die "host arch is $(apk --print-arch), image target is aarch64"
for t in git curl wget gzip sha256sum cpio mksquashfs unsquashfs depmod modinfo \
         abuild abuild-keygen abuild-sign sfdisk truncate dd mformat mcopy mtype \
         patch aarch64-none-elf-gcc arm-none-eabi-gcc; do
    command -v "$t" >/dev/null 2>&1 || die "missing tool: $t"
done

uboot_cross=aarch64-linux-gnu-
[ "$(uname -m)" = aarch64 ] && uboot_cross=
tfa_cross=aarch64-none-elf-

SUDO=
[ "$(id -u)" = 0 ] || SUDO=sudo
$SUDO true 2>/dev/null || die "need root or passwordless sudo"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT INT TERM
# keep the work tree for post-mortem when DEBUG_KEEP_WORK is set
[ -n "${DEBUG_KEEP_WORK:-}" ] && trap 'echo ">> work preserved at $work" >&2' EXIT INT TERM

# ---------------------------------------------------------------- aports --
aports=$cache/aports
if [ ! -d "$aports/.git" ]; then
    git clone -q --filter=blob:none https://github.com/alpinelinux/aports.git "$aports"
fi
# Older checkouts may use an ssh remote the build environment cannot reach,
# and may be sparse; normalize both before expanding the worktree.
case "$(git -C "$aports" remote get-url origin)" in
    git@*) git -C "$aports" remote set-url origin https://github.com/alpinelinux/aports.git ;;
esac
git -C "$aports" sparse-checkout set main/linux-lts main/alpine-release scripts || true
git -C "$aports" cat-file -e "$APORTS_REF^{commit}" 2>/dev/null \
    || git -C "$aports" fetch -q https://github.com/alpinelinux/aports.git "$APORTS_REF"
git -C "$aports" checkout -q --force --detach "$APORTS_REF"
git -C "$aports" clean -qfd
[ -f "$aports/scripts/mkimage.sh" ] || die "aports worktree incomplete: sparse checkout did not expand"
for p in "$patches"/aports/*.patch; do
    git -C "$aports" apply --whitespace=nowarn "$p"
done

# Release label for the produced image; matches APORTS_REF above
# (its linux-lts 6.18.35 is what shipped in Alpine 3.24.1).
RELEASE=${RELEASE:-3.24.1}
release=$RELEASE
[ -n "$release" ] || die "cannot determine Alpine release from aports"
branch=v${release%.*}

# ------------------------------------------------------------------ keys --
source_abuild_userdir=${ABUILD_USERDIR:-}
keys=$cache/keys
mkdir -p "$keys"
privkey=$keys/packager.rsa
if [ -n "$source_abuild_userdir" ]; then
    [ -d "$source_abuild_userdir" ] || die "ABUILD_USERDIR not found: $source_abuild_userdir"
    source_privkey=${PACKAGER_PRIVKEY:-}
    if [ -z "$source_privkey" ] && [ -f "$source_abuild_userdir/abuild.conf" ]; then
        source_privkey=$(unset PACKAGER_PRIVKEY; . "$source_abuild_userdir/abuild.conf"; printf '%s' "${PACKAGER_PRIVKEY:-}")
    fi
    if [ -z "$source_privkey" ]; then
        set -- "$source_abuild_userdir"/*.rsa
        [ "$#" = 1 ] && [ -f "$1" ] \
            || die "set PACKAGER_PRIVKEY or keep exactly one private .rsa key in ABUILD_USERDIR"
        source_privkey=$1
    fi
    if [ ! -f "$source_privkey" ] && [ -f "$source_abuild_userdir/${source_privkey##*/}" ]; then
        source_privkey=$source_abuild_userdir/${source_privkey##*/}
    fi
    [ -f "$source_privkey" ] || die "abuild private key not found: $source_privkey"
    [ -f "$source_privkey.pub" ] || die "abuild public key not found: $source_privkey.pub"
    cp "$source_privkey" "$privkey"
    cp "$source_privkey.pub" "$privkey.pub"
elif [ ! -f "$privkey" ]; then
    ABUILD_USERDIR=$keys $SUDO abuild-keygen -a -n -i >/dev/null
    gen=$(find "$keys" -maxdepth 1 -name '*.rsa' ! -name 'packager.rsa' | head -n1)
    cp "$gen" "$privkey"
    cp "$gen.pub" "$privkey.pub"
fi
# abuild-sign reads the key from abuild.conf rather than the environment.
printf 'PACKAGER_PRIVKEY="%s"\n' "$privkey" > "$keys/abuild.conf"
$SUDO cp "$privkey.pub" /etc/apk/keys/
export ABUILD_USERDIR=$keys
export PACKAGER_PRIVKEY=$privkey
export PACKAGER_PUBKEY=$privkey.pub

# ---------------------------------------------------------------- packages --
repo=$cache/repo
distfiles=$cache/distfiles
mkdir -p "$repo" "$distfiles"

# abuild refuses to run as root; drive it through an unprivileged user
# in the abuild group (the same setup Alpine contributors use).
# The package directory is copied to local scratch first so compilation
# never happens on a possibly-slow shared filesystem (distfiles and the
# produced packages still land in the persistent cache).
build_pkg() {
    d=$1
    scratch=$(mktemp -d "${TMPDIR:-/tmp}/abuild.XXXXXX")
    # Stage the APKBUILD under a main/ parent so abuild files the packages
    # into $REPODEST/main, mirroring the official repository layout.
    mkdir -p "$scratch/main"
    cp -r "$d" "$scratch/main/${d##*/}"
    env="ABUILD_USERDIR=$keys PACKAGER_PRIVKEY=$privkey PACKAGER_PUBKEY=$privkey.pub SRCDEST=$distfiles REPODEST=$repo"
    if [ "$(id -u)" != 0 ]; then
        (cd "$scratch/main/${d##*/}" && export $env && abuild -r)
        return
    fi
    rc=0
    getent passwd builder >/dev/null 2>&1 || $SUDO adduser -D builder
    # abuild group membership is the sanctioned privilege boundary: the
    # setuid abuild-sudo helper then allows exactly apk/adduser/addgroup.
    $SUDO adduser builder abuild >/dev/null 2>&1 || true
    $SUDO chown -R builder "$scratch" "$repo" "$distfiles" "$keys"
    su builder -s /bin/sh -c \
        "export $env; cd '$scratch/main/${d##*/}'; exec abuild -r" || rc=$?
    $SUDO rm -rf "$scratch"
    return $rc
}

# Seed the distfiles cache from tarballs fetched by earlier iterations
# of this project; cdn.kernel.org is flaky and abuild verifies checksums.
rm -f "$distfiles"/*.part
for f in "$top"/.cache/linux-*.tar.xz; do
    [ -f "$f" ] && cp "$f" "$distfiles"/ 2>/dev/null || true
done
# Stable-patch sources are stored as patch-<ver>.patch.xz by aports.
for f in "$top"/.cache/patch-*.xz; do
    b=$(basename "$f")
    case "$b" in *patch.xz) continue ;; esac
    [ -f "$f" ] && cp "$f" "$distfiles/${b%.xz}.patch.xz" 2>/dev/null || true
done

kernver=$(awk -F= '$1=="pkgver"{gsub(/\"/,"",$2);print $2}' "$aports/main/linux-lts/APKBUILD")
kernel_pkgrel=$(awk -F= '$1=="pkgrel"{gsub(/\"/,"",$2);print $2}' "$aports/main/linux-lts/APKBUILD")
kernel_apk=$repo/main/aarch64/linux-lts-$kernver-r$kernel_pkgrel.apk
if [ ! -f "$kernel_apk" ]; then
    echo ">> building linux-lts $kernver (this is the long step)"
    build_pkg "$aports/main/linux-lts"
else
    echo ">> reusing cached linux-lts $kernver apk"
fi
[ -f "$kernel_apk" ] || die "linux-lts apk missing after build"
KERNEL_PACKAGE_VERSION=${kernel_apk##*/linux-lts-}
KERNEL_PACKAGE_VERSION=${KERNEL_PACKAGE_VERSION%.apk}
export KERNEL_PACKAGE_VERSION
build_pkg "$top/packages/rockpi4b-plus-firmware"
find "$repo" -name 'rockpi4b-plus-firmware-*.apk' | grep -q . \
    || die "firmware apk missing after build"
# mkinitfs 3.x routes *.files feature entries through lddtree -l, which
# silently drops non-ELF payloads like firmware blobs, and the profile's
# initfs_features can only toggle stock features — it cannot carry file
# paths. The supported escape hatch is custom_files in mkinitfs.conf,
# copied verbatim from the image rootfs. Only the features the profile
# needs are overridden on the command line (-F), so the conf itself just
# lists our two Bluetooth HCDs; everything else keeps stock defaults.
mkdir -p /etc/mkinitfs
cat > /etc/mkinitfs/mkinitfs.conf <<'CONF'
custom_files="
	lib/firmware/brcm/BCM43430A1.radxa,rockpi4b-plus.hcd
	lib/firmware/brcm/BCM43430A1.hcd"
CONF

# ------------------------------------------------------------- TF-A/U-Boot --
tfa=$cache/trusted-firmware-a-$TFA_VERSION
bl31=$tfa/build/rk3399/release/bl31/bl31.elf
if [ ! -f "$bl31" ]; then
    rm -rf "$tfa"
    git clone -q --depth 1 --branch "$TFA_VERSION" \
        https://github.com/TrustedFirmware-A/trusted-firmware-a.git "$tfa"
    make -C "$tfa" CROSS_COMPILE=$tfa_cross PLAT=rk3399 -j"$(nproc)" >/dev/null
fi
uboot=$cache/u-boot-$UBOOT_VERSION
firmware=$uboot/u-boot-rockchip.bin
uboot_dtb=rockchip/rk3399-rock-pi-4a
linux_dtb=rockchip/rk3399-rock-pi-4b-plus
if [ ! -f "$firmware" ] \
    || ! grep -qx "CONFIG_DEFAULT_DEVICE_TREE=\"$uboot_dtb\"" "$uboot/.config"; then
    rm -rf "$uboot"
    git clone -q --depth 1 --branch "$UBOOT_VERSION" https://github.com/u-boot/u-boot.git "$uboot"
    make -C "$uboot" rock-pi-4-rk3399_defconfig >/dev/null
    # Keep the board target's known-good 4A control DT for U-Boot and SPL.
    # extlinux and GRUB load the external 4B Plus DT for Linux.
    "$uboot"/scripts/config --file "$uboot"/.config --set-str \
        CONFIG_DEFAULT_DEVICE_TREE "$uboot_dtb"
    "$uboot"/scripts/config --file "$uboot"/.config --set-str \
        CONFIG_DEFAULT_FDT_FILE "$linux_dtb.dtb"
    "$uboot"/scripts/config --file "$uboot"/.config --set-str \
        CONFIG_OF_LIST "$uboot_dtb"
    "$uboot"/scripts/config --file "$uboot"/.config --set-str \
        CONFIG_SPL_OF_LIST "$uboot_dtb"
    make -C "$uboot" olddefconfig >/dev/null
    make -C "$uboot" CROSS_COMPILE=$uboot_cross BL31="$bl31" -j"$(nproc)" >/dev/null
fi
grep -aq 'Radxa ROCK Pi 4A' "$uboot/u-boot.dtb" \
    || die "U-Boot did not embed its supported ROCK Pi 4A control device tree"

# --------------------------------------------------------------- mkimage --
[ "$(id -u)" = 0 ] || die "image assembly requires root (re-run with sudo)"
mkdir -p "$work/mkout"
mkdir -p "$work/bin"
cp "$(command -v update-kernel)" "$work/bin/update-kernel"
patch -s "$work/bin/update-kernel" < "$patches/update-kernel-preserve-package-constraint.patch"
echo ">> running mkimage (profile rockpi4bplus)"
# The exact local kernel version is exported above so it remains selected even
# when the rolling stable repository has a newer version.
(cd "$aports/scripts" && PATH="$work/bin:$PATH" ./mkimage.sh \
    --tag "$release" \
    --outdir "$work/mkout" \
    --workdir "$work/mkwork" \
    --arch aarch64 \
    --profile rockpi4bplus \
    --repository "https://dl-cdn.alpinelinux.org/alpine/$branch/main" \
    --repository "https://dl-cdn.alpinelinux.org/alpine/$branch/community" \
    --repository "$repo/main")
tarball=$work/mkout/alpine-rock-pi-4b-plus-$release-aarch64.tar.gz
[ -f "$tarball" ] || die "mkimage produced no tarball"

# ---------------------------------------------------------------- assemble --
media=$work/media
mkdir -p "$media"
tar -xzf "$tarball" -C "$media"

dtb=/boot/dtbs-lts/rockchip/rk3399-rock-pi-4b-plus.dtb
for f in boot/vmlinuz-lts boot/initramfs-lts boot/modloop-lts "$dtb" \
         apks/aarch64/APKINDEX.tar.gz apks/.boot_repository .alpine-release; do
    [ -e "$media/$f" ] || die "missing in generated tree: $f"
done

cfgfile=$(find "$media/boot" -maxdepth 1 -name 'config-*' | sort | head -n1)
[ -n "$cfgfile" ] || die "no kernel config in boot tree"
echo ">> kernel config under test: $cfgfile"
grep -E '^CONFIG_(DRM|BT_HCIUART_BCM)=' "$cfgfile" | sed 's/^/>>   /'
for sym in DRM DRM_KMS_HELPER DRM_CLIENT_LIB DRM_CLIENT_SELECTION \
           DRM_DISPLAY_DP_AUX_BUS DRM_DISPLAY_HELPER DRM_GEM_DMA_HELPER \
           DRM_SYSFB_HELPER DRM_SIMPLEDRM DRM_ROCKCHIP DRM_DW_HDMI \
           CEC_CORE MFD_RK8XX MFD_RK8XX_I2C REGULATOR_RK808 COMMON_CLK_RK808 \
           I2C I2C_RK3X REGMAP_I2C ROCKCHIP_IODOMAIN PHY_ROCKCHIP_INNO_HDMI \
           DEVFREQ_GOV_SIMPLE_ONDEMAND RFKILL SERIAL_DEV_BUS SERIAL_DEV_CTRL_TTYPORT \
           POWER_SEQUENCING BT BT_HCIUART BT_HCIUART_BCM; do
    grep -qx "CONFIG_${sym}=y" "$cfgfile" || die "kernel config lost CONFIG_${sym}=y"
done

# mkinitfs may emit gzip- or zstd-compressed initramfs depending on its
# version; dispatch on the magic bytes before listing the cpio archive.
magic=$(head -c4 "$media/boot/initramfs-lts" | od -An -tx1 | tr -d " \n")
case $magic in
*28b52ffd*) dec="zstd -dc" ;;
*) dec="gzip -dc" ;;
esac
$dec "$media/boot/initramfs-lts" | cpio -it 2>/dev/null | grep -q 'BCM43430A1.radxa,rockpi4b-plus.hcd' \
    || die "board Bluetooth HCD missing from initramfs"
$dec "$media/boot/initramfs-lts" | cpio -it 2>/dev/null | grep -q 'modules.dep' \
    || die "module dependency map missing from initramfs"
keyname=${privkey##*/}.pub
$dec "$media/boot/initramfs-lts" | cpio -it 2>/dev/null | grep -q "etc/apk/keys/$keyname" \
    || die "local APK signing key missing from initramfs"
unsquashfs -l "$media/boot/modloop-lts" 2>/dev/null | grep -q 'brcmfmac43430-sdio.radxa,rockpi4b-plus.txt' \
    || die "board Wi-Fi firmware missing from modloop"
unsquashfs -l "$media/boot/modloop-lts" 2>/dev/null | grep -q 'regulatory.db' \
    || die "regulatory database missing from modloop"

extlinux_conf=$media/extlinux/extlinux.conf
[ -f "$extlinux_conf" ] \
    || die "mkimage produced no extlinux.conf (uboot_install set?)"
grep -q 'console=ttyS2,115200n8' "$extlinux_conf" \
    || die "extlinux.conf lost the serial console argument"
if grep -q 'modloop_verify' "$extlinux_conf"; then
    die "stale modloop_verify argument in extlinux.conf"
fi
grep -Fq "devicetree /boot/dtbs-lts/$linux_dtb.dtb" "$media/boot/grub/grub.cfg" \
    || die "GRUB config does not load the ROCK Pi 4B Plus device tree"

# Pack the flashable image: U-Boot at sector 64, FAT32 labeled ALPINE.
PARTITION_START=32768
name=alpine-rock-pi-4b-plus-$release-aarch64
image=$work/$name.img
truncate -s 1024M "$image"
printf 'label: dos\nunit: sectors\n\nstart=%s, type=c, bootable\n' "$PARTITION_START" | sfdisk "$image" >/dev/null
firmware_size=$(stat -c %s "$firmware")
firmware_limit=$(( (PARTITION_START - 64) * 512 ))
[ "$firmware_size" -le "$firmware_limit" ] || die "U-Boot overlaps the boot partition"
dd if="$firmware" of="$image" bs=512 seek=64 conv=notrunc status=none
offset=$((PARTITION_START * 512))
mformat -i "$image@@$offset" -F -v ALPINE ::
mcopy -s -i "$image@@$offset" "$media"/* ::
mcopy -o -i "$image@@$offset" "$media/.alpine-release" ::
mcopy -o -i "$image@@$offset" "$media/apks/.boot_repository" ::/apks/

for p in ::/.alpine-release ::/apks/.boot_repository ::/boot/vmlinuz-lts \
         ::/boot/initramfs-lts ::/boot/modloop-lts ::$dtb \
         ::/extlinux/extlinux.conf ::/u-boot; do
    mtype -i "$image@@$offset" "$p" >/dev/null || die "missing image path: $p"
done

echo '>> compressing image'
# pigz is a drop-in parallel gzip; use it when present for faster builds.
if command -v pigz >/dev/null 2>&1; then
    pigz -n -9 -c "$image" > "$out/$name.img.gz"
else
    gzip -n -9 -c "$image" > "$out/$name.img.gz"
fi
(cd "$out" && sha256sum "$name.img.gz" > "$name.img.gz.sha256")
echo ">> created $out/$name.img.gz"
cat "$out/$name.img.gz.sha256"
