#!/bin/sh
# Run as root on the ROCK Pi from a pristine read-only Alpine SD boot.
set -eu -o pipefail
root=
blocks=256
src=$root/dev/mmcblk1
dst=$root/dev/mmcblk0
sys=$root/sys/block
fail() { echo "Refusing: $*" >&2; exit 1; }
usage() { fail 'sh install-emmc.sh RAW_SHA256 [--write EXPECTED_EMMC_CID]'; }
[ "$#" = 1 ] || { [ "$#" = 3 ] && [ "$2" = --write ]; } || usage
expected=$1
case "$expected" in *[!0-9a-f]*) usage;; esac
[ "${#expected}" = 64 ] || usage
[ "$(id -u)" = 0 ] || fail 'root required'
exec 9>"$root/run/rockpi4-install.lock"
flock -n 9 || fail 'another installer is active'

check_media() {
    [ "$(tr -d '\000\n' < "$root/proc/device-tree/model")" = 'Radxa ROCK Pi 4B+' ] || fail 'wrong board'
    [ "$(cat "$root/etc/apk/repositories")" = /media/mmcblk1p1/apks ] || fail 'not using SD repository'
    [ "$(cat "$sys"/loop*/loop/backing_file)" = /media/mmcblk1p1/boot/modloop-rockpi4 ] || fail 'not using SD modloop'
    [ -b "$src" ] && [ -b "$dst" ] || fail 'missing MMC block devices'
    [ "$(cat "$sys/mmcblk1/device/type")" = SD ] && [ "$(cat "$sys/mmcblk0/device/type")" = MMC ] || fail 'wrong device types'
    [ "$(cat "$sys/mmcblk0/ro")" = 0 ] || fail 'eMMC is read-only'
    for disk in mmcblk0 mmcblk1; do
        [ "$(cat "$sys/$disk/size")" -ge "$((blocks * 8192))" ] || fail "$disk too small"
        numbers=$(stat -Lc '0x%t 0x%T' "$root/dev/$disk")
        [ "$(printf '%d:%d' $numbers)" = "$(cat "$sys/$disk/dev")" ] || fail "wrong node: $disk"
    done
    last=$(dd if="$src" bs=512 skip="$((blocks * 8192 - 1))" count=1 2>/dev/null | wc -c)
    [ "$last" -eq 512 ] || fail 'short source'
    [ "$(cat "$sys/mmcblk0/device/cid")" = "$target" ] && [ "$(cat "$sys/mmcblk1/device/cid")" = "$source" ] || fail 'card changed'
    mnt=$root/proc/self/mountinfo
    part=$(cat "$root/sys/class/block/mmcblk1p1/dev")
    awk -v p="$part" '$3==p && $5=="/media/mmcblk1p1" && $6 ~ /^ro(,|$)/ {ok=1} END {exit !ok}' "$mnt" || fail 'SD mount is absent or writable'
    for dev in "$root"/sys/class/block/mmcblk0*; do
        num=$(cat "$dev/dev")
        awk -v p="$num" '$3==p {exit 1}' "$mnt" || fail "mounted or unreadable: $dev"
        holders=$(ls -A "$dev/holders")
        [ -z "$holders" ] || fail "in use: $dev"
    done
    [ "$(wc -l < "$root/proc/swaps")" -eq 1 ] || fail 'swap active'
}

digest() {
    dd if="$1" bs=4M count="$blocks" iflag=direct | sha256sum | cut -d' ' -f1
}

[ -r "$sys/mmcblk1/device/cid" ] || fail 'SD missing; boot from the installer card'
target=$(cat "$sys/mmcblk0/device/cid")
source=$(cat "$sys/mmcblk1/device/cid")
[ "${#target}" = 32 ] && [ "${#source}" = 32 ] && [ "$target" != "$source" ] || fail 'invalid card identities'
check_media
echo "Target: $dst $(cat "$sys/mmcblk0/device/name") CID=$target"
verify=$(digest "$src")
[ "$verify" = "$expected" ] || fail 'source does not match trusted raw image digest'
if [ "$#" = 1 ]; then
    echo 'CHECK ONLY: no write requested'
    exit 0
fi
[ "$3" = "$target" ] || fail 'target CID does not match authorization'
check_media
echo 'Writing the first 1 GiB of the eMMC user area; do not interrupt.'
dd if="$src" of="$dst" bs=4M count="$blocks" iflag=fullblock conv=fsync,notrunc
sync
blockdev --flushbufs "$dst"
actual=$(digest "$dst")
[ "$actual" = "$expected" ] || { echo 'READBACK FAILED. Keep SD inserted; do not reboot.' >&2; exit 1; }
echo "READBACK VERIFIED: $actual"
