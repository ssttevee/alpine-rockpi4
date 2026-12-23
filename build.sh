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
ROCKPI_OFFLINE=$(python3 /project/manifest.py --inputs /input/aarch64)
export ROCKPI_OFFLINE
for file in /input/aarch64/*.apk; do
    install -m644 "$file" repo/aarch64/
    staged=repo/aarch64/${file##*/}
    apk --keys-dir /input/keys verify "$staged"
    # Check each signed identity separately so even swapped files fail.
    apk --keys-dir /input/keys index -o single.tar.gz "$staged"
    identity=$(tar xOzf single.tar.gz APKINDEX | awk -F: '
        /^P:/ {name=$2} /^V:/ {version=$2} /^A:/ {arch=$2}
        END {if (arch != "aarch64" && arch != "noarch") exit 1; print name "-" version ".apk"}')
    [ "$identity" = "${file##*/}" ] || { echo "Wrong APK identity: $file" >&2; exit 1; }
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
git clone -q --no-checkout --depth 1 --filter=blob:none --sparse --branch "v$ALPINE_VERSION" https://gitlab.alpinelinux.org/alpine/aports.git aports
sh /project/run-in-container.sh --check-aports
git -C aports sparse-checkout set scripts
git -C aports checkout -q --detach "$ROCKPI_APORTS_COMMIT"
printf '%s\n' kernel/drivers/dma/pl330.ko kernel/drivers/rtc/rtc-rk808.ko >/etc/mkinitfs/features.d/rockpi4.modules
printf '%s\n' 'custom_files="lib/firmware/brcm/BCM43430A1.radxa,rockpi4b-plus.hcd lib/firmware/brcm/BCM43430A1.hcd.zst"' >/etc/mkinitfs/mkinitfs.conf
(cd /project && sh test-profile.sh "$work/aports/scripts")
sh /project/init-media.sh /usr/share/mkinitfs/initramfs-init "$work/rockpi-init"
printf 'init="%s/rockpi-init"\n' "$work" >> /etc/mkinitfs/mkinitfs.conf
export MKSQUASHFS_OPTS='-processors 6 -no-progress'
. /project/distribution.sh
prepare_distribution "$work"
base=https://dl-cdn.alpinelinux.org/alpine/$branch
name=alpine-rock-pi-4b-plus-$ALPINE_VERSION-aarch64
export work base
su builder -c '
    set -e
    . "$HOME/.abuild/abuild.conf"
    export PACKAGER_PRIVKEY
    cd aports/scripts
    sh /project/test-builder.sh
    exec env ROCKPI_OFFLINE="${ROCKPI_OFFLINE:?}" ./mkimage.sh --tag "$ALPINE_VERSION" --arch aarch64 --profile rockpi4bplus \
    --repository "$base/main" --repository "$base/community" --repository "$work/repo" \
    --workdir "$work/mkwork" --outdir "$work/mkout"'
tar xzf "mkout/$name.tar.gz" -C media
if [ "$ROCKPI_OFFLINE" = yes ]; then
    for file in repo/aarch64/rockpi4-tools-*.apk repo/aarch64/rockpi4b-plus-ucm-*.apk; do
        cmp "$file" "media/apks/aarch64/${file##*/}"
    done
    test -s media/apks/aarch64/alsa-utils-[0-9]*.apk
fi
sh /project/pack.sh "$name" "$pub"
