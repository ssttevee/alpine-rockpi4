#!/bin/sh
# Only run in the disposable Alpine container created by run-in-container.sh.
set -eo pipefail
: "${ALPINE_VERSION:?use run-in-container.sh}" "${OUTPUT_OWNER:?missing output owner}"
[ -d /input/aarch64 ] && [ -d /input/keys ] || { echo 'Missing board APKs or trust anchors' >&2; exit 1; }
branch=v${ALPINE_VERSION%.*}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
apk add -q --no-cache abuild alpine-conf mkinitfs squashfs-tools mtools u-boot-tools dtc sfdisk util-linux-misc pigz git cpio zstd kmod openssl coreutils tar python3
# Only the mounted checkout can identify the source used by a remote daemon.
IMAGE_SOURCE=unknown
project_git() { git -c safe.directory=/project -C /project "$@"; }
if [ -d /project/.git ] && revision=$(project_git rev-parse --verify HEAD) &&
    state=$(project_git status --porcelain --untracked-files=normal); then
    IMAGE_SOURCE=$revision${state:+-dirty}
fi
export IMAGE_SOURCE
# apk-tools 3 accepts stock mkimage's --no-chown only as a non-root user.
# Keep setup, the aports checkout and final packing under container root.
adduser -D builder
su builder -c 'test -r /project/boot.cmd && test -r /project/test-builder.sh' || {
    echo 'Container builder needs read access to boot.cmd and test-builder.sh; use a readable source snapshot.' >&2
    exit 1
}
chmod 755 "$work"
mkdir -p repo/aarch64 media mkwork mkout /home/builder/.mkimage
chown builder mkwork mkout repo/aarch64
install -m644 /project/mkimg.rockpi4bplus.sh /home/builder/.mkimage/
install -m644 /input/keys/*.rsa.pub /usr/share/apk/keys/aarch64/
# Only trust the input keys in the target staging root, not the host tools.
for pkg in linux-rockpi4 rockpi4b-plus-firmware u-boot-rockpi4; do
    set -- /input/aarch64/"$pkg"-[0-9]*.apk
    [ "$#" -eq 1 ] && [ -f "$1" ] || { echo "Need exactly one $pkg APK" >&2; exit 1; }
    apk --keys-dir /input/keys verify "$1"
    install -m644 "$1" repo/aarch64/
done
export PACKAGER='Rocklab <image@rocklab.invalid>'
apk --keys-dir /input/keys index --rewrite-arch aarch64 -o repo/aarch64/APKINDEX.tar.gz repo/aarch64/*.apk
# Alpine 3.25 changed abuild's default to XDG_CONFIG_HOME. Pin the
# disposable signing directory for abuild and update-kernel alike.
export ABUILD_USERDIR=/home/builder/.abuild
su builder -c 'abuild-keygen -anq && abuild-sign repo/aarch64/APKINDEX.tar.gz'
set -- /home/builder/.abuild/*.rsa.pub
[ "$#" = 1 ] && [ -f "$1" ] || exit 1
pub=$1
# Fetch the matching release scripts, not the modified kernel source checkout.
git clone -q --depth 1 --filter=blob:none --sparse --branch "v$ALPINE_VERSION" https://gitlab.alpinelinux.org/alpine/aports.git aports
git -C aports sparse-checkout set scripts
printf '%s\n' kernel/drivers/dma/pl330.ko kernel/drivers/rtc/rtc-rk808.ko >/etc/mkinitfs/features.d/rockpi4.modules
printf '%s\n' 'custom_files="lib/firmware/brcm/BCM43430A1.radxa,rockpi4b-plus.hcd lib/firmware/brcm/BCM43430A1.hcd.zst"' >/etc/mkinitfs/mkinitfs.conf
(cd /project && sh test-profile.sh "$work/aports/scripts")
sh /project/init-media.sh /usr/share/mkinitfs/initramfs-init "$work/rockpi-init"
printf 'init="%s/rockpi-init"\n' "$work" >> /etc/mkinitfs/mkinitfs.conf
export MKSQUASHFS_OPTS='-processors 6 -no-progress'
base=https://dl-cdn.alpinelinux.org/alpine/$branch
name=alpine-rock-pi-4b-plus-$ALPINE_VERSION-aarch64
export work base
su builder -c '
    set -e
    . "$HOME/.abuild/abuild.conf"
    export PACKAGER_PRIVKEY
    cd aports/scripts
    sh /project/test-builder.sh
    exec ./mkimage.sh --tag "$ALPINE_VERSION" --arch aarch64 --profile rockpi4bplus \
    --repository "$base/main" --repository "$base/community" --repository "$work/repo" \
    --workdir "$work/mkwork" --outdir "$work/mkout"'
tar xzf "mkout/$name.tar.gz" -C media
sh /project/pack.sh "$name" "$pub"
