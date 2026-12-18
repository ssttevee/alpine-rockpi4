#!/bin/sh
# Run as root on the ROCK Pi from a pristine read-only Alpine SD boot.
set -eu -o pipefail
root=
blocks=256
src=$root/dev/mmcblk1
dst=$root/dev/mmcblk0
sys=$root/sys/block
fail() { echo "Refusing: $*" >&2; exit 1; }
usage() { fail 'sh install-emmc.sh RAW_SHA256 [--write EXPECTED_EMMC_CID [--clear-backup-gpt]]'; }
case $# in
    1) ;;
    3) [ "$2" = --write ] || usage;;
    4) [ "$2" = --write ] && [ "$4" = --clear-backup-gpt ] || usage;;
    *) usage;;
esac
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

# sysfs size counts 512-byte sectors, not logical blocks. Never round to MiB.
read_sectors() {
    dd if="$dst" of="$tmp/$1" bs=512 skip="$2" count="$3" status=none
    bytes=$(wc -c < "$tmp/$1")
    [ "$bytes" -eq "$((512 * $3))" ] || fail "short read: $1"
}

probe_gpt() {
    logical=$(cat "$sys/mmcblk0/queue/logical_block_size")
    [ "$logical" = 512 ] || fail 'expected 512-byte logical sectors'
    sectors=$(cat "$sys/mmcblk0/size")
    case $sectors in ''|0*|*[!0-9]*) fail 'invalid sector count';; esac
    [ "${#sectors}" -le 10 ] && [ "$sectors" -le 4294967295 ] || fail 'unsupported eMMC size'
    end=$((sectors - 1))
    start=$((end - 32))
    read_sectors mbr 0 1
    read_sectors primary 1 1
    read_sectors backup "$end" 1
    pmbr=$(od -An -v -tu1 -j446 -N64 -w16 "$tmp/mbr" | awk '$5==238 {n++} END {print n+0}')
    primary=$(od -An -tx1 -N8 "$tmp/primary")
    backup=$(od -An -tx1 -N8 "$tmp/backup")
    magic=$(printf 'EFI PART' | od -An -tx1)
    gpt=no
    if [ "$pmbr" != 0 ] || [ "$primary" = "$magic" ] || [ "$backup" = "$magic" ]; then
        gpt=yes
        echo "GPT detected: inspecting LBA 1 and $end"
    fi
}

# gzip's trailer contains the same little-endian CRC32 as GPT.
crc32() {
    gzip -c < "$1" | tail -c 8 | od -An -tu4 -N4 | tr -d ' '
}

header_crc() {
    dd if="$tmp/$1" of="$tmp/header" bs=92 count=1 status=none
    dd if=/dev/zero of="$tmp/header" bs=4 seek=4 count=1 conv=notrunc status=none
    crc32 "$tmp/header"
}

validate_gpt() {
    [ "$primary" = "$magic" ] && [ "$backup" = "$magic" ] &&
        [ "$start" -ge "$((blocks * 8192))" ] || fail 'missing or overlapping GPT headers'
    # A single protective partition; reject hybrids and stale disk sizes.
    od -An -v -tu1 -j446 -N66 -w66 "$tmp/mbr" | awk -v end="$end" '
        NF==66 && $1==0 && $5==238 && $9==1 && !$10 && !$11 && !$12 &&
        $13+256*($14+256*($15+256*$16))==end && $65==85 && $66==170 {
            for(i=17;i<=64;i++) if($i) exit 1
            ok=1
        } END {exit !ok}' || fail 'invalid protective MBR'
    read_sectors entries 2 32
    read_sectors mirror "$start" 32
    cmp "$tmp/entries" "$tmp/mirror" || fail 'GPT arrays differ'
    pcrc=$(header_crc primary)
    bcrc=$(header_crc backup)
    ecrc=$(crc32 "$tmp/entries")
    # Little-endian ROCK Pi: parse each LBA as two words, high word zero.
    # Never derive write offsets or lengths from untrusted disk contents.
    bounds=$(od -An -v -tu4 -w512 "$tmp/primary" "$tmp/backup" |
        awk -v end="$end" -v start="$start" -v p="$pcrc" -v b="$bcrc" -v e="$ecrc" '
        NF==128 && $3==65536 && $4==92 && $5==(NR==1?p:b) && !$6 &&
        $7==(NR==1?1:end) && !$8 && $9==(NR==1?end:1) && !$10 &&
        $11>=34 && !$12 && $13>=$11 && $13<start && !$14 &&
        ($15 || $16 || $17 || $18) && $19==(NR==1?2:start) && !$20 &&
        $21==128 && $22==128 && $23==e {
            for(i=11;i<=18;i++) {
                if(NR==1) shared[i]=$i
                else if($i!=shared[i]) exit 1
            }
            for(i=24;i<=128;i++) if($i) exit 1
            ok++
        } END {if(ok!=2) exit 1; print shared[11], shared[13]}') || fail 'invalid GPT geometry or CRC'
    # Reject even CRC-valid entries claiming metadata sectors or overlapping.
    od -An -v -tu4 -w128 "$tmp/entries" |
        awk -v first="${bounds% *}" -v last="${bounds#* }" '
        NF!=32 {bad=1; exit}
        !$1 && !$2 && !$3 && !$4 {next}
        {
            if($10 || $12 || $9<first || $11>last || $9>$11) {bad=1; exit}
            for(i in lo) if($9<=hi[i] && $11>=lo[i]) {bad=1; exit}
            lo[NR]=$9; hi[NR]=$11
        } END {exit bad || NR!=128}' || fail 'invalid GPT partition range'
    echo "Backup GPT: LBA $start..$end (33 sectors)"
}

[ -r "$sys/mmcblk1/device/cid" ] || fail 'SD missing; boot from the installer card'
target=$(cat "$sys/mmcblk0/device/cid")
source=$(cat "$sys/mmcblk1/device/cid")
[ "${#target}" = 32 ] && [ "${#source}" = 32 ] && [ "$target" != "$source" ] || fail 'invalid card identities'
check_media
echo "Target: $dst $(cat "$sys/mmcblk0/device/name") CID=$target"
verify=$(digest "$src")
[ "$verify" = "$expected" ] || fail 'source does not match trusted raw image digest'
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
probe_gpt
if [ "$gpt" = yes ]; then
    validate_gpt
    [ "$#" != 3 ] || fail 'GPT present; separate --clear-backup-gpt authorization required'
elif [ "$#" = 4 ]; then
    fail 'no GPT to clear'
fi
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
if [ "$#" = 4 ]; then
    check_media
    [ "$(cat "$sys/mmcblk0/size")" = "$sectors" ] || fail 'eMMC size changed'
    cat "$tmp/mirror" "$tmp/backup" > "$tmp/before"
    read_sectors current "$start" 33
    cmp "$tmp/before" "$tmp/current" || fail 'backup GPT changed'
    dd if=/dev/zero of="$tmp/zeros" bs=512 count=33 status=none
    dd if="$tmp/zeros" of="$dst" bs=512 seek="$start" count=33 conv=fsync,notrunc
    blockdev --flushbufs "$dst"
    read_sectors cleared "$start" 33
    cmp "$tmp/zeros" "$tmp/cleared" || fail 'backup GPT readback failed'
    echo 'BACKUP GPT CLEARED and verified'
fi
echo "READBACK VERIFIED: $actual"
