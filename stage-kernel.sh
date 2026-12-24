#!/bin/sh
# Stage only. Never run against live boot media. Use a disposable Alpine builder.
set -eu
die() { echo "stage-kernel: $*" >&2; exit 1; }
[ "$#" = 4 ] || die 'usage: stage-kernel.sh BOOT_APKS BOARD_REPO BOARD_KEYS NEW_OUTPUT'
for path in "$@"; do
    case $path in /*) ;; *) die 'absolute paths required';; esac
    case $path in *[!a-zA-Z0-9/._+-]*) die 'unsupported path characters';; esac
done
boot=$1; repo=$2; keys=$3; dest=$4
[ ! -e "$dest" ] && [ ! -L "$dest" ] || die 'output already exists'
[ -f "$boot/.boot_repository" ] && [ -s "$boot/aarch64/APKINDEX.tar.gz" ] || die 'missing boot repository'
[ -s "$repo/aarch64/APKINDEX.tar.gz" ] && [ -d "$keys" ] || die 'missing board repository or keys'
[ "$(id -u)" != 0 ] || die 'use an unprivileged builder'
# Alpine's virtual cpio can leave BusyBox in /usr/bin and bsdcpio in /bin.
extract_initramfs() { /usr/bin/cpio -id --quiet --no-absolute-filenames; }
LC_ALL=C /usr/bin/cpio --version 2>/dev/null | grep -q '^cpio (GNU cpio) ' ||
    die "GNU cpio required at /usr/bin/cpio; install 'cpio>=2.15' from community"
# Exercise the exact extraction flags on an empty newc archive before building.
/usr/bin/cpio -o -H newc --quiet </dev/null | extract_initramfs ||
    die 'GNU cpio failed --no-absolute-filenames preflight'
[ -n "${TMPDIR:-}" ] && [ -d "$TMPDIR" ] || die 'set TMPDIR to a private Unix scratch filesystem'
case $TMPDIR in /*) ;; *) die 'absolute TMPDIR required';; esac
case $TMPDIR in *[!a-zA-Z0-9/._+-]*) die 'unsupported TMPDIR characters';; esac
case $(stat -f -c %T "$TMPDIR") in tmpfs|ramfs|msdos|vfat|exfat) die 'use disk-backed Unix scratch';; esac
[ "$(df -Pk "$TMPDIR" | awk 'END {print $4}')" -ge 8388608 ] || die '8 GiB free scratch required'
base=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d "$TMPDIR/rockpi.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir "$work/trust" "$work/config" "$work/config/features.d" "$work/cache"
cp -L /usr/share/apk/keys/aarch64/*.pub "$work/trust/"
for key in "$keys"/*.rsa.pub; do
    [ -f "$key" ] && [ ! -e "$work/trust/${key##*/}" ] || die 'invalid or conflicting board key'
    cp "$key" "$work/trust/"
done
apk --no-network --keys-dir "$work/trust" verify "$repo/aarch64/APKINDEX.tar.gz"
apk --no-network --keys-dir /etc/apk/keys verify "$boot/aarch64/APKINDEX.tar.gz"
ALPINE_VERSION=$(cat /etc/alpine-release)
branch=${ALPINE_VERSION%.*}
case $branch in 3.24|3.25) ;; *) die 'unsupported Alpine builder';; esac
printf '%s\n' "$repo" "https://dl-cdn.alpinelinux.org/alpine/v$branch/main" > "$work/repositories"
export ABUILD_USERDIR="$work/signing" ABUILD_USERCONF="$work/signing/abuild.conf" PACKAGER='ROCK Pi staging <stage@example.invalid>'
abuild-keygen -anq
. "$ABUILD_USERCONF"
export PACKAGER_PRIVKEY
pub=$PACKAGER_PRIVKEY.pub
export SYSCONFDIR="$work/config" features_dir="$work/config/features.d /etc/mkinitfs/features.d"
sh "$base/init-media.sh" /usr/share/mkinitfs/initramfs-init "$work/config/init"
printf '%s\n' kernel/drivers/dma/pl330.ko kernel/drivers/rtc/rtc-rk808.ko > "$SYSCONFDIR/features.d/rockpi4.modules"
printf 'init=%s/init\n' "$SYSCONFDIR" > "$SYSCONFDIR/mkinitfs.conf"
printf '%s\n' 'custom_files="lib/firmware/brcm/BCM43430A1.radxa,rockpi4b-plus.hcd lib/firmware/brcm/BCM43430A1.hcd.zst"' >> "$SYSCONFDIR/mkinitfs.conf"
. "$base/mkimg.rockpi4bplus.sh"
profile_base() { apks=; }
profile_rockpi4bplus
export MKSQUASHFS_OPTS='-processors 2 -mem 128M -no-progress'
set -- -a aarch64 -f rockpi4 -M -s -k "$pub" -K -C gzip -F "$initfs_features" -p "$modloop_addons" -d "$work/trust" --repositories-file "$work/repositories" -c "$work/cache"
for fw in $modloopfw; do set -- "$@" -e "$fw"; done
mkdir "$dest"
update-kernel "$@" "$dest"
cd "$dest"
sh "$base/audio-dtb.sh" "$rockpi_dtb"
set -- boot/config-*-rockpi4
[ "$#" = 1 ] && [ -s "$1" ] && [ -s boot/vmlinuz-rockpi4 ] || die 'missing kernel or config'
release=${1#boot/config-}
mkdir "$work/rd"
gzip -dc boot/initramfs-rockpi4 > "$work/init.cpio"
(cd "$work/rd" && extract_initramfs < "$work/init.cpio")
cmp "$work/config/init" "$work/rd/init"
for path in modules.dep kernel/drivers/dma/pl330.ko kernel/drivers/rtc/rtc-rk808.ko; do
    test -s "$work/rd/lib/modules/$release/$path" || die "missing $path"
done
test -s "$work/rd/lib/firmware/brcm/BCM43430A1.radxa,rockpi4b-plus.hcd" || die 'missing early Bluetooth firmware'
cmp "$pub" "$work/rd/etc/apk/keys/${pub##*/}"
openssl dgst -sha1 -verify "$pub" -signature "$work/rd/var/cache/misc/modloop-rockpi4.SIGN.RSA.${pub##*/}" boot/modloop-rockpi4
apk --no-network --keys-dir "$work/rd/etc/apk/keys" verify "$boot/aarch64/APKINDEX.tar.gz"
apk --no-network --keys-dir "$work/rd/etc/apk/keys" --arch aarch64 --repositories-file /dev/null -X "$boot" search -x alpine-release > "$work/version"
grep -F "alpine-release-$branch." "$work/version" || die 'wrong boot repository branch'
unsquashfs -l boot/modloop-rockpi4 > "$work/list"
for fw in $modloopfw; do grep -Fxq "squashfs-root/modules/firmware/$fw" "$work/list" || die "missing $fw"; done
grep -Fxq "squashfs-root/modules/$release/modules.dep" "$work/list" || die 'modloop release mismatch'
sha256sum boot/vmlinuz-rockpi4 boot/initramfs-rockpi4 boot/modloop-rockpi4 "$rockpi_dtb" > "$work/sums"
cp "$work/sums" SHA256SUMS
sha256sum -c SHA256SUMS
echo "Verified staging only: $release"
